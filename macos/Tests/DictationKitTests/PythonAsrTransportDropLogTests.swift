// What the ASR transport writes about a decode the worker emptied on
// purpose: the rule that fired, never the words one rule quotes
// (`whisper_mac.py`'s hallucination backstop sends
// `hallucination-phrase:'<the decoded text>'`).
//
// A scripted wire client stands in for the Python process, so no
// interpreter or model is needed.

#if canImport(Testing)
import Foundation
import Testing
import DictationIPC
@testable import DictationKit

/// Stands in for decoded words inside a `dropped_reason`. It must never
/// reach the log.
private let dropSentinel = "SENTINEL-decoded-words-41c9"

/// Answers `init`, then every `transcribe` with an emptied decode and the
/// given `dropped_reason`.
private final class DroppingWire: AsrWireClient, @unchecked Sendable {
    private let reason: String

    init(reason: String) { self.reason = reason }

    func start() async throws {}

    func sendFlat(op: String, fields: [String: JSONValue]) async throws -> IpcResponse {
        let reply: [String: Any] = op == "transcribe"
            ? ["ok": true, "text": "", "dropped_reason": reason, "dropped": "other"]
            : ["ok": true]
        return try JSONDecoder().decode(IpcResponse.self, from: JSONSerialization.data(withJSONObject: reply))
    }

    func stop() async {}
}

/// The transport's diagnostic lines, in order.
private final class LineRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }

    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

@Suite("The ASR transport logs why a decode was emptied, never the words")
struct PythonAsrTransportDropLogTests {

    @Test("a dropped utterance is logged by its rule, and a reason that quotes the words keeps only the rule",
          arguments: [
              ("hallucination-phrase:'Thank you. \(dropSentinel)'", "hallucination-phrase"),
              ("junk-filter", "junk-filter"),
              ("silence-precheck", "silence-precheck"),
              ("language-prob-gate", "language-prob-gate"),
              ("language-prob-gate+avg-logprob", "language-prob-gate+avg-logprob"),
              ("a-rule-not-yet-known:\(dropSentinel)", "other"),
              (dropSentinel, "other"),
          ])
    func droppedUtteranceLogsTheRule(reason: String, logged: String) async {
        let lines = LineRecorder()
        let asr = PythonAsrTransport(pythonPath: "/nonexistent", workingDirectory: "/nonexistent",
                                     hfId: "test-model", wireClient: DroppingWire(reason: reason),
                                     standardError: { lines.append($0) })
        #expect(await asr.start())
        let outcome = await asr.transcribeDetailed(samples: [Float](repeating: 0.1, count: 1_600),
                                                   sampleRate: 16_000)
        guard case .result(let detail) = outcome else {
            Issue.record("the scripted reply is an emptied decode, not a failure: \(outcome)")
            return
        }
        #expect(detail.text.isEmpty)
        #expect(lines.all == ["PythonAsrTransport: DROPPED utterance reason=\(logged)\n"])
        #expect(!lines.all.joined().contains(dropSentinel))
    }

    @Test("a reply with no dropped_reason writes no drop line")
    func noReasonIsSilent() async {
        let lines = LineRecorder()
        let asr = PythonAsrTransport(pythonPath: "/nonexistent", workingDirectory: "/nonexistent",
                                     hfId: "test-model", wireClient: DroppingWire(reason: ""),
                                     standardError: { lines.append($0) })
        #expect(await asr.start())
        _ = await asr.transcribeDetailed(samples: [Float](repeating: 0.1, count: 1_600), sampleRate: 16_000)
        #expect(lines.all.isEmpty)
    }
}
#endif
