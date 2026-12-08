// Failure descriptions are the diagnostic wording the command-line checks
// print. Every supported failure must remain available with it. Dictation's
// log never takes a description, since an ASR failure's carries the worker's
// or the pipe's own text: it takes `logCode`, a fixed name per case.

#if canImport(Testing)
import Testing
@testable import DictationKit

@Suite("Failure descriptions remain user-facing")
struct DictationFailureDescriptionTests {

    static let insertFailures: [DictationInsertFailure] = [
        .accessibilityPermissionMissing, .focusedElementNotEditable, .noFocusedElement,
        .secureInputActive(heldByOtherProcess: true), .secureInputActive(heldByOtherProcess: false),
        .secureFieldFocused, .pasteNeverRequested, .keyEventPostFailed,
    ]

    static let sessionFailures: [DictationSession.SessionFailure] =
        [.micPermissionDenied, .emptyCapture, .emptyTranscript, .invalidSequencing(.wrongPhase),
         .asr(.workerUnavailable), .asr(.notInitialized), .asr(.ioError("eof")),
         .asr(.engineError("boom"))]
        + insertFailures.map { .insert($0) }

    @Test("session and insert failures use the specified diagnostic wording")
    func descriptionsAreSpecified() {
        let expected = [
            "microphone permission not granted",
            "captured no usable audio",
            "ASR returned an empty transcript (nothing to insert)",
            "invalid trigger sequencing: event not valid in the current phase",
            "ASR failed: the ASR worker paths didn't resolve or the subprocess failed to spawn",
            "ASR failed: transcribe called before a successful start()",
            "ASR failed: ASR worker IPC error (worker may have died): eof",
            "ASR failed: ASR worker returned an error: boom",
            "paste failed: no Accessibility permission, so the focused field cannot be read",
            "paste failed: the focused element does not take text",
            "paste failed: nothing has keyboard focus to paste into",
            "paste failed: another app turned on Secure Input, usually for a password field, and it blocks the paste",
            "paste failed: Secure Input is on",
            "paste failed: the focused field is a password field, and dictation never types into one",
            "paste failed: the app never read the pasted text, so the paste most likely did not land",
            "paste failed: the ⌘V keystroke could not be sent",
        ]
        #expect(Self.sessionFailures.map(\.description) == expected)
    }

    @Test("the password-field refusal still says why nothing was typed")
    func passwordRefusalIsExplicit() {
        let text = DictationInsertFailure.secureFieldFocused.description
        #expect(text.contains("password field"))
    }

    @Test("every failure has a fixed log name, and an ASR failure's text is never in it")
    func logCodesCarryNoPayload() {
        // Stands in for dictated words inside a worker's or the pipe's error.
        let sentinel = "SENTINEL-dictated-words-7f3a"
        let expected: [(DictationSession.SessionFailure, String)] = [
            (.micPermissionDenied, "microphone_permission"),
            (.emptyCapture, "empty_capture"),
            (.emptyTranscript, "no_text"),
            (.invalidSequencing(.wrongPhase), "invalid_sequence"),
            (.asr(.engineError(sentinel)), "recognition_failed"),
            (.asr(.ioError(sentinel)), "recognition_failed"),
            (.insert(.accessibilityPermissionMissing), "accessibility_permission"),
            (.insert(.focusedElementNotEditable), "field_not_editable"),
            (.insert(.noFocusedElement), "no_field"),
            (.insert(.secureInputActive(heldByOtherProcess: true)), "secure_input"),
            (.insert(.secureInputActive(heldByOtherProcess: false)), "secure_input"),
            (.insert(.secureFieldFocused), "secure_field"),
            (.insert(.pasteNeverRequested), "paste_not_requested"),
            (.insert(.keyEventPostFailed), "key_event_failed"),
        ]
        for (failure, code) in expected {
            #expect(failure.logCode == code, "\(failure)")
        }
        let asr: [(DictationAsrFailure, String)] = [
            (.workerUnavailable, "worker_unavailable"), (.notInitialized, "not_initialized"),
            (.ioError(sentinel), "worker_io"), (.engineError(sentinel), "engine_error"),
        ]
        for (failure, code) in asr {
            #expect(failure.logCode == code)
        }
        // Not vacuous: the description these replace in the log carries it.
        #expect(DictationAsrFailure.engineError(sentinel).description.contains(sentinel))
    }
}
#endif
