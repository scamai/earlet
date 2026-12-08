// What each dictation's History row records about its correction watch
// (docs/design-macos.md, "History"): through the real release path, the real
// learning actor and the real sealed history, with only the watch faked. Read
// back by a fresh store, the way the next launch reads it.

#if canImport(Testing)
import DictationHistory
import DictationLearning
import Foundation
import Testing
@testable import DictationKit
@testable import DictationAppCore

@MainActor
@Suite("Learning, as History records it")
struct LearningHistoryTests {
    typealias Learning = DictationHistoryEntry.Learning

    private func enabled(app: String? = "com.apple.TextEdit",
                         _ configure: (inout Harness) -> Void = { _ in }) async -> (Harness, DictationModel) {
        var harness = Harness()
        harness.historyAvailable = true
        harness.targetApplication.mutate { $0 = app }
        configure(&harness)
        let model = harness.model()
        await model.toggle()
        #expect(model.enabled)
        return (harness, model)
    }

    /// One hold whose words are `reply`, through to its outcome and its save.
    private func dictate(_ reply: String, _ harness: Harness, _ model: DictationModel) async {
        let saved = model.history.entries.count
        harness.workers.made.last?.state.mutate { $0.replies = [.text(reply)] }
        harness.trigger.press()
        #expect(await eventually { model.recording })
        harness.trigger.release()
        #expect(await eventually { !model.busy && !model.recording && !model.transcribing })
        #expect(await eventually { model.history.entries.count == saved + 1 })
    }

    /// The newest dictation's record once every write handed over is done.
    private func newest(_ model: DictationModel) async -> DictationHistoryEntry? {
        await model.history.flush()
        return model.history.entries.first
    }

    private func reopened(_ harness: Harness) async throws -> DictationHistoryEntry? {
        try await harness.reopenedHistory().entries.first
    }

    @Test("a fix that teaches a word names it on the row, which says it is watched until the watch ends")
    func learnedIsNamed() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        let entry = try #require(await newest(model))
        #expect(entry.learning == nil)
        #expect(model.history.watching.contains(entry.id))
        #expect(DictationHistoryCopy.learning(entry.learning, watching: true)?.text == "Watching for your fixes…")

        harness.correctionWatch.settle("We use Trovioo")
        let expected = Learning(.learned, learned: ["Trovioo"], waiting: ["trovio → Trovioo"])
        #expect(await eventually { model.history.entries.first?.learning == expected })
        harness.correctionWatch.finish(span: nil, spanObservedToEnd: true, sawChange: true, watched: true)
        #expect(await eventually { !model.history.watching.contains(entry.id) })
        #expect(await newest(model)?.learning == expected, "the end keeps what the revision learned")
        #expect(try await reopened(harness)?.learning == expected)
        #expect(harness.logLines.get.allSatisfy { !$0.contains("Trovioo") }, "the log names a learned word")
    }

    @Test("a field Earlet could not read says so, and so does a paste whose app is unknown")
    func notWatched() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        harness.correctionWatch.finish(span: nil, reason: "span_missing", watched: false)
        #expect(await eventually { model.history.entries.first?.learning == Learning(.notWatched) })

        // No app to watch: the watch ends inside the paste, before the save.
        let (unknownHarness, unknownModel) = await enabled(app: nil)
        await dictate("we use trovio", unknownHarness, unknownModel)
        let entry = try #require(await newest(unknownModel))
        #expect(entry.learning == Learning(.notWatched))
        #expect(!unknownModel.history.watching.contains(entry.id))
    }

    @Test("a watched dictation left alone, and one changed but never settled, say which")
    func watchedEndings() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        harness.correctionWatch.finish(span: nil, reason: "field_cleared", watched: true)
        #expect(await eventually { model.history.entries.first?.learning == Learning(.noFix) })

        await dictate("we use trovio", harness, model)
        harness.correctionWatch.finish(span: nil, reason: "field_cleared", sawChange: true, watched: true)
        #expect(await eventually { model.history.entries.first?.learning == Learning(.changeNotKept) })
        #expect(model.history.lastSevenDaysLearning
                == DictationLearningStats(recorded: 2, watched: 2, fixesSeen: 1, learned: 0))
    }

    @Test("a secret-shaped fix still waiting is never named, on the row or on the disk")
    func secretNeverNamed() async throws {
        let (harness, model) = await enabled {
            $0.lexicon = WordListLexicon(words: ["the", "wifi", "password", "is", "sunshine"])
        }
        await dictate("the wifi password is sunshine", harness, model)
        harness.correctionWatch.settle("The wifi password is Sunshine42x!")
        #expect(await eventually { model.history.entries.first?.learning?.outcome == .needsAnotherFix })
        let learning = try #require(await newest(model)?.learning)
        #expect(learning == Learning(.needsAnotherFix))
        let line = try #require(DictationHistoryCopy.learning(learning, watching: false))
        #expect(!line.text.contains("Sunshine"))
        #expect(try await reopened(harness)?.learning == Learning(.needsAnotherFix))
    }

    @Test("reverting the fix takes the word off the row with the vocabulary")
    func revertedFix() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        let pasted = try #require(harness.inserts.texts.get.last)
        harness.correctionWatch.settle("We use Trovioo")
        #expect(await eventually { model.history.entries.first?.learning?.outcome == .learned })
        harness.correctionWatch.settle(pasted)
        #expect(await eventually { model.history.entries.first?.learning == Learning(.noFix) })
        #expect(model.vocabulary.rows.isEmpty)
    }

    @Test("a second revision of the same fix keeps the word it learned")
    func laterRevisionKeepsWord() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio today", harness, model)
        harness.correctionWatch.settle("We use Trovioo today")
        #expect(await eventually { model.history.entries.first?.learning?.outcome == .learned })
        harness.correctionWatch.settle("We use Trovioo today!")
        #expect(await eventually { harness.logLines.get.filter { $0.contains("stable revision") }.count == 2 })
        #expect(await newest(model)?.learning?.learned == ["Trovioo"],
                "the second revision found the word already known and the row forgot it")
    }

    @Test("a dictation deleted while it is watched is not brought back by its watch")
    func deletedStaysDeleted() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        let entry = try #require(await newest(model))
        await model.history.delete(entry)
        harness.correctionWatch.settle("We use Trovioo")
        #expect(await eventually { !model.vocabulary.rows.isEmpty })
        harness.correctionWatch.finish(span: nil, watched: true)
        await model.history.flush()
        #expect(model.history.entries.isEmpty)
        #expect(try await harness.reopenedHistory().entries.isEmpty)
    }

    @Test("a watch the next dictation abandoned still records whether it could watch, on its own row")
    func abandonedByNextDictation() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        let first = try #require(await newest(model))
        let firstEnd = try #require(harness.correctionWatch.detachEnd())
        await dictate("we meet at noon", harness, model)
        let second = try #require(await newest(model))
        #expect(second.id != first.id)
        // The first watch's end arrives after the second dictation began.
        firstEnd(DictationCorrectionWatchEnd(reason: "abandoned", editedSpan: nil, watched: true))
        #expect(await eventually { model.history.entries.first { $0.id == first.id }?.learning == Learning(.noFix) })
        #expect(model.history.entries.first { $0.id == second.id }?.learning == nil)
        #expect(model.history.watching.contains(second.id))
        #expect(!model.history.watching.contains(first.id))
    }

    @Test("a watch abandoned before it found its span leaves the row saying nothing")
    func abandonedBeforeAnchor() async throws {
        let (harness, model) = await enabled()
        await dictate("we use trovio", harness, model)
        let first = try #require(await newest(model))
        let firstEnd = try #require(harness.correctionWatch.detachEnd())
        await dictate("we meet at noon", harness, model)
        firstEnd(DictationCorrectionWatchEnd(reason: "abandoned", editedSpan: nil, watched: false))
        #expect(await eventually { !model.history.watching.contains(first.id) })
        await model.history.flush()
        let row = try #require(model.history.entries.first { $0.id == first.id })
        #expect(row.learning == nil)
    }

    @Test("a watch whose dictation was not saved never reaches the next dictation's row")
    func unsavedWatchStaysOut() async throws {
        let (harness, model) = await enabled { harness in
            let own = harness.ownBundleID
            harness.targetApplication.mutate { $0 = own }
        }
        // Typed into Earlet's own window: watched, never saved.
        harness.workers.made.last?.state.mutate { $0.replies = [.text("we use trovio")] }
        harness.trigger.press()
        #expect(await eventually { model.recording })
        harness.trigger.release()
        #expect(await eventually { !model.busy && !model.recording && !model.transcribing })
        #expect(harness.correctionWatch.begins.get.count == 1)
        await model.history.flush()
        #expect(model.history.entries.isEmpty)

        harness.targetApplication.mutate { $0 = "com.apple.TextEdit" }
        model.setLearningEnabled(false)
        await dictate("we meet at noon", harness, model)
        let entry = try #require(await newest(model))
        #expect(entry.learning == nil)
        #expect(model.history.watching.isEmpty, "the earlier watch was claimed by this dictation")
    }

    @Test("a record handed over right after its dictation waits for that dictation's save")
    func recordAfterSave() async throws {
        let (harness, model) = await enabled()
        harness.historyKeys.slowDown(0.3)
        let entry = DictationHistoryEntry(recordedAt: Date(), text: "we use Trovioo", audioSeconds: 1,
                                          language: "en", appBundleID: "com.apple.TextEdit", delivery: .inserted)
        model.history.enqueue(entry, recording: nil)
        model.history.setLearning(Learning(.learned, learned: ["Trovioo"]), for: entry.id)
        await model.history.flush()
        harness.historyKeys.slowDown(0)
        #expect(model.history.entries.first?.learning == Learning(.learned, learned: ["Trovioo"]))
        #expect(try await reopened(harness)?.learning == Learning(.learned, learned: ["Trovioo"]))
    }

    @Test("with learning off a dictation has no record and is never shown as watched")
    func learningOff() async throws {
        let (harness, model) = await enabled()
        model.setLearningEnabled(false)
        await dictate("we use trovio", harness, model)
        let entry = try #require(await newest(model))
        #expect(entry.learning == nil)
        #expect(model.history.watching.isEmpty)
        #expect(DictationHistoryCopy.learning(entry.learning, watching: false) == nil)
    }
}

@Suite("A watch's record, from its revisions and its end")
struct LearningRecordTests {
    typealias Learning = DictationHistoryEntry.Learning
    typealias Pair = DictationLearning.Pair

    private func outcome(candidates: Int = 1, words: [String] = [], aliases: [Pair] = [],
                         waiting: [Pair] = []) -> DictationLearning.ObserveOutcome {
        .init(candidates: candidates, rejections: 0, wordsLearned: words.count, aliasesLearned: aliases.count,
              save: .saved, pendingCorrections: waiting.count, learnedWords: words, learnedAliases: aliases,
              waiting: waiting)
    }

    @Test("each revision outcome, in order of what it says")
    func revisions() {
        let pair = Pair(heard: "trovio", meant: "Trovioo", secret: false)
        let secret = Pair(heard: "sunshine", meant: "Sunshine42x!", secret: true)
        let none: (String) -> Bool = { _ in false }
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(words: ["Trovioo"], waiting: [pair]),
                                                unchanged: false, stillKnown: none)
                == Learning(.learned, learned: ["Trovioo"], waiting: ["trovio → Trovioo"]))
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(aliases: [pair]), unchanged: false, stillKnown: none)
                == Learning(.learned, learned: ["trovio → Trovioo"]))
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(waiting: [pair, secret]), unchanged: false,
                                                stillKnown: none)
                == Learning(.needsAnotherFix, waiting: ["trovio → Trovioo"]))
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(), unchanged: false, stillKnown: none)
                == Learning(.alreadyKnown))
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(candidates: 0), unchanged: false, stillKnown: none)
                == Learning(.nothingLearned))
        #expect(DictationLearningRecord.revised(nil, outcome: outcome(candidates: 0), unchanged: true, stillKnown: none)
                == Learning(.noFix))
    }

    @Test("a word learned earlier stays while the vocabulary holds it, once")
    func carried() {
        let earlier = Learning(.learned, learned: ["Trovioo"])
        #expect(DictationLearningRecord.revised(earlier, outcome: outcome(words: ["Trovioo"]), unchanged: false,
                                                stillKnown: { $0 == "Trovioo" }).learned == ["Trovioo"])
        #expect(DictationLearningRecord.revised(earlier, outcome: outcome(), unchanged: false,
                                                stillKnown: { _ in false }) == Learning(.alreadyKnown))
    }

    @Test("an end without a revision: read or not, changed or not; an interrupt before the span says nothing")
    func ends() {
        func end(_ reason: String, watched: Bool, changed: Bool = false) -> DictationCorrectionWatchEnd {
            DictationCorrectionWatchEnd(reason: reason, editedSpan: nil, sawChange: changed, watched: watched)
        }
        #expect(DictationLearningRecord.ended(nil, end: end("span_missing", watched: false)) == Learning(.notWatched))
        #expect(DictationLearningRecord.ended(nil, end: end("no_focused_field", watched: false)) == Learning(.notWatched))
        #expect(DictationLearningRecord.ended(nil, end: end("abandoned", watched: false)) == nil)
        #expect(DictationLearningRecord.ended(nil, end: end("next_take", watched: false)) == nil)
        #expect(DictationLearningRecord.ended(nil, end: end("watch_expired", watched: true)) == Learning(.noFix))
        #expect(DictationLearningRecord.ended(nil, end: end("abandoned", watched: true, changed: true))
                == Learning(.changeNotKept))
        let learned = Learning(.learned, learned: ["Trovioo"])
        #expect(DictationLearningRecord.ended(learned, end: end("span_missing", watched: false)) == learned)
        #expect(DictationLearningRecord.ended(nil, end: DictationCorrectionWatchEnd(
            reason: "focus_left", editedSpan: nil, spanObservedToEnd: true)) == Learning(.noFix),
            "a span read at the end was watched")
        #expect(DictationLearningRecord.ended(nil, end: DictationCorrectionWatchEnd(
            reason: "edit_settled", editedSpan: "we use trovio")) == Learning(.noFix),
            "a final-only watch that handed over its span was watched")
    }
}
#endif
