import DictationHistory
import DictationKit
import DictationLearning
import Foundation

// What one correction watch made of the dictation it watched, as that
// dictation's History row records it (docs/design-macos.md, "History").
// Decided here, from the watch's revisions and its end, where tests reach
// every case; DictationModel hands the result to the history.

enum DictationLearningRecord {
    typealias Learning = DictationHistoryEntry.Learning

    /// The record after a settled revision was learned from.
    ///
    /// `previous` is the record so far. A later revision of the same
    /// dictation replaces the earlier one's contribution (LEARNING.md §4.6),
    /// so an entry the watch learned earlier is kept only while
    /// `stillKnown` finds it in the vocabulary: a revision that reverts the
    /// fix takes its word away, and the record says so. `unchanged` says the
    /// revision is the dictation as it was pasted.
    ///
    /// A pair still waiting whose written side is secret-shaped is never
    /// named (LEARNING.md §4.1); the outcome still says a fix is waiting.
    static func revised(_ previous: Learning?, outcome: DictationLearning.ObserveOutcome,
                        unchanged: Bool, stillKnown: (String) -> Bool) -> Learning {
        var learned: [String] = []
        let fresh = outcome.learnedWords + outcome.learnedAliases.map(name)
        for item in (previous?.learned ?? []).filter(stillKnown) + fresh where !learned.contains(item) {
            learned.append(item)
        }
        let waiting = outcome.waiting.filter { !$0.secret }.map(name)
        let result: Learning.Outcome
        if !learned.isEmpty {
            result = .learned
        } else if outcome.pendingCorrections > 0 {
            result = .needsAnotherFix
        } else if outcome.candidates > 0 {
            result = .alreadyKnown
        } else if unchanged {
            result = .noFix
        } else {
            result = .nothingLearned
        }
        return Learning(result, learned: learned, waiting: waiting)
    }

    /// The record when the watch ended. A revision's record stands. Without
    /// one, the end says whether the field was watched and whether the
    /// dictation changed in it. Nil when a pause, the next dictation or the
    /// learning switch ended the watch before it found the span: whether
    /// this field can be read is then not known, and the row says nothing.
    static func ended(_ previous: Learning?, end: DictationCorrectionWatchEnd) -> Learning? {
        if let previous { return previous }
        // A span still located at the end, or handed over by a final-only
        // watch, was watched whatever the flag says.
        guard end.watched || end.spanObservedToEnd || end.editedSpan != nil else {
            switch DictationTerminalCondition(rawValue: end.reason) {
            case .abandoned?, .nextTake?: return nil
            default: return Learning(.notWatched)
            }
        }
        return Learning(end.sawChange ? .changeNotKept : .noFix)
    }

    /// A pair as the Vocabulary list writes it.
    static func name(_ pair: DictationLearning.Pair) -> String {
        DictationVocabularyCopy.alias(heard: pair.heard, meant: pair.meant)
    }
}
