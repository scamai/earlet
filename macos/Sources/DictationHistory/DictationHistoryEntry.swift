import Foundation

// One dictation as the history keeps it, and the counts the window shows from
// it. The sealed files are DictationHistorySeal.swift, the folder and its
// rules DictationHistoryStore.swift.

/// One dictation: its words as they were delivered, where they went, when
/// and how long it was. Sealed on disk with the history key, never written
/// in the clear; its recording, when one is kept, is a separate sealed file
/// with the same id.
public struct DictationHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    /// How the words reached the user.
    public enum Delivery: String, Codable, Sendable {
        /// Typed into the field the user was in.
        case inserted
        /// The paste was refused; the words went onto the clipboard.
        case clipboard
        /// The paste and the clipboard both failed. The words waited in Copy
        /// last text, when it could hold them; the history is the copy that
        /// outlives it.
        case notInserted
        /// Transcribed again from a saved recording (Recover Last
        /// Dictation) and handed to Copy last text.
        case recovered
    }

    /// What Earlet's correction watch made of a dictation it typed in
    /// (LEARNING.md §7): whether it could watch the field, whether it saw a
    /// fix, and what it learned from it. Written when the watch has news,
    /// so a row can say it while the dictation is still in the list. It
    /// names vocabulary entries, the corrected spans the Vocabulary list
    /// shows; never a pair still waiting whose written side is
    /// secret-shaped (LEARNING.md §4.1).
    public struct Learning: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable, CaseIterable {
            /// The field's text could not be read, or did not prove the
            /// paste: Earlet could not watch it.
            case notWatched = "not_watched"
            /// Watched, and the dictation was left as it was.
            case noFix = "no_fix"
            /// Watched; it changed, but no change was kept long enough to
            /// settle into a correction.
            case changeNotKept = "change_not_kept"
            /// A fix was seen; the learning rules took nothing from it.
            case nothingLearned = "nothing_learned"
            /// A fix was seen; it was already in the vocabulary.
            case alreadyKnown = "already_known"
            /// A fix was seen; it waits for the same fix on another dictation.
            case needsAnotherFix = "needs_another_fix"
            /// A fix was seen and taught the vocabulary something new.
            case learned
            /// Written by a newer version of the app: shown as nothing.
            case unknown

            public init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                self = Outcome(rawValue: raw) ?? .unknown
            }
        }

        public var outcome: Outcome
        /// What it learned: words, and rewrites as "heard → meant".
        public var learned: [String]
        /// Rewrites waiting for a second matching fix, as "heard → meant";
        /// never a secret-shaped one.
        public var waiting: [String]

        public init(_ outcome: Outcome, learned: [String] = [], waiting: [String] = []) {
            self.outcome = outcome
            self.learned = learned
            self.waiting = waiting
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            outcome = try container.decode(Outcome.self, forKey: .outcome)
            learned = try container.decodeIfPresent([String].self, forKey: .learned) ?? []
            waiting = try container.decodeIfPresent([String].self, forKey: .waiting) ?? []
        }

        /// The watch saw the user change the dictation.
        public var sawFix: Bool {
            switch outcome {
            case .changeNotKept, .nothingLearned, .alreadyKnown, .needsAnotherFix, .learned: return true
            case .notWatched, .noFix, .unknown: return false
            }
        }

        /// The watch could read the field.
        public var watched: Bool { outcome != .notWatched && outcome != .unknown }
    }

    public let id: UUID
    /// When the hold began, on the wall clock.
    public var recordedAt: Date
    /// The words, formatted as they were delivered.
    public var text: String
    /// The recording's length; the hold's length when the recording failed.
    public var audioSeconds: Double
    /// The language the recognizer reported for this dictation ("en",
    /// "zh"), or nil when it reported none. Never a guess.
    public var language: String?
    /// The bundle identifier of the app the words went to, when known.
    public var appBundleID: String?
    public var delivery: Delivery
    /// What the correction watch made of it; nil when there was no watch
    /// (learning off, the words were not typed in, or saved by a version
    /// that did not record it) or it has no news yet.
    public var learning: Learning?

    public init(id: UUID = UUID(), recordedAt: Date, text: String, audioSeconds: Double,
                language: String?, appBundleID: String?, delivery: Delivery, learning: Learning? = nil) {
        self.id = id
        self.recordedAt = recordedAt
        self.text = text
        self.audioSeconds = audioSeconds
        self.language = language
        self.appBundleID = appBundleID
        self.delivery = delivery
        self.learning = learning
    }

    /// Words, counted the way the window counts them (`DictationWordCount`).
    public var words: Int { DictationWordCount.count(text) }
}

/// How many words a dictation holds. A run of letters or digits is one word
/// (an apostrophe or a point inside it does not split it: "don't", "3.6");
/// each Han, Hiragana, Katakana or Hangul character is one, because those
/// scripts do not put spaces between words. Punctuation counts for nothing.
public enum DictationWordCount {
    public static func count(_ text: String) -> Int {
        var words = 0
        var inWord = false
        var pendingJoiner = false
        for scalar in text.unicodeScalars {
            if isCharacterWord(scalar) {
                words += 1
                inWord = false
                pendingJoiner = false
            } else if isWordScalar(scalar) {
                if !inWord { words += 1 }
                inWord = true
                pendingJoiner = false
            } else if inWord, !pendingJoiner, isJoiner(scalar) {
                // "don't": the apostrophe keeps the word open for one scalar.
                pendingJoiner = true
            } else {
                inWord = false
                pendingJoiner = false
            }
        }
        return words
    }

    /// Letters, digits and the marks that ride on them.
    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        return properties.isAlphabetic || properties.numericType != nil
            || properties.generalCategory == .nonspacingMark || properties.generalCategory == .spacingMark
    }

    static func isJoiner(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "'" || scalar == "\u{2019}" || scalar == "."
    }

    /// One character, one word: CJK ideographs (the unified blocks, their
    /// extensions and the compatibility block), Hiragana, Katakana and
    /// Hangul.
    static func isCharacterWord(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF,    // Hiragana, Katakana
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,    // CJK ideographs
             0x20000...0x323AF,                                    // CJK extensions B–H
             0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:    // Hangul
            return true
        default:
            return false
        }
    }
}

/// What a set of dictations adds up to: how many, how many words, how long
/// the recordings were, and the pace those give. Measured from the history
/// alone; nothing here is estimated from an assumed typing speed.
public struct DictationHistoryStats: Equatable, Sendable {
    public var dictations: Int
    public var words: Int
    public var seconds: Double

    public init(dictations: Int = 0, words: Int = 0, seconds: Double = 0) {
        self.dictations = dictations
        self.words = words
        self.seconds = seconds
    }

    public init(_ entries: some Sequence<DictationHistoryEntry>) {
        self.init()
        for entry in entries {
            dictations += 1
            words += entry.words
            seconds += max(0, entry.audioSeconds)
        }
    }

    /// Words per minute of recording, rounded; nil below ten seconds of
    /// speech, where one short dictation would read as a rate.
    public var wordsPerMinute: Int? {
        guard seconds >= 10 else { return nil }
        return Int((Double(words) / (seconds / 60)).rounded())
    }
}

/// What the correction watch made of a set of dictations, counted only over
/// the ones that carry a watch's record: a dictation saved with learning off,
/// one that was not typed in, or one an older version saved, says nothing
/// about learning and is left out of every count, the total included.
public struct DictationLearningStats: Equatable, Sendable {
    /// Dictations with a watch's record.
    public var recorded: Int
    /// Of those, the ones whose field Earlet could read.
    public var watched: Int
    /// Of those, the ones the user was seen to change.
    public var fixesSeen: Int
    /// Of those, the ones that taught the vocabulary something new.
    public var learned: Int

    public init(recorded: Int = 0, watched: Int = 0, fixesSeen: Int = 0, learned: Int = 0) {
        self.recorded = recorded
        self.watched = watched
        self.fixesSeen = fixesSeen
        self.learned = learned
    }

    public init(_ entries: some Sequence<DictationHistoryEntry>) {
        self.init()
        for entry in entries {
            guard let learning = entry.learning, learning.outcome != .unknown else { continue }
            recorded += 1
            if learning.watched { watched += 1 }
            if learning.sawFix { fixesSeen += 1 }
            if learning.outcome == .learned { learned += 1 }
        }
    }
}
