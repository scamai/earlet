import DictationHistory
import Foundation

// What the History pane and Home's counts say, and how the list is grouped
// and searched: decided here, where tests reach, and drawn by the views in
// DictationHistoryView.swift and DictationHomeView.swift.

public enum DictationHistoryCopy {
    /// One day of the list, newest first.
    public struct Day: Identifiable, Equatable, Sendable {
        public var id: Date { start }
        public var start: Date
        public var title: String
        public var entries: [DictationHistoryEntry]
    }

    /// The entries that match `query`, grouped by the calendar day they were
    /// recorded on, newest first. Case and accents are ignored, so "cafe"
    /// finds "café"; an empty query keeps them all.
    public static func days(_ entries: [DictationHistoryEntry], matching query: String = "",
                            now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var days: [Day] = []
        for entry in entries where wanted.isEmpty || entry.text.localizedStandardContains(wanted) {
            let start = calendar.startOfDay(for: entry.recordedAt)
            if days.last?.start == start {
                days[days.count - 1].entries.append(entry)
            } else {
                days.append(Day(start: start, title: dayTitle(start, now: now, calendar: calendar), entries: [entry]))
            }
        }
        return days
    }

    /// "Today", "Yesterday", "Monday, October 12", and the year too when it
    /// is not this year's.
    public static func dayTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: calendar.locale ?? .current,
                                     calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.wide).month(.wide).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return date.formatted(style)
    }

    /// How a dictation's words reached the user, for its row; nil for the
    /// ordinary case, typed in.
    public static func delivery(_ delivery: DictationHistoryEntry.Delivery) -> String? {
        switch delivery {
        case .inserted: return nil
        case .clipboard: return "Couldn't type it; copied to the clipboard"
        case .notInserted: return "Couldn't type or copy it"
        case .recovered: return "Recovered from a saved recording"
        }
    }

    /// Speaking time: "42 s", "9 min", "1 h 20 min".
    public static func speakingTime(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    public static let emptyTitle = "No dictations yet"
    public static let emptyDetail = "Each dictation you make is saved here, encrypted on this Mac."
    public static let offTitle = "History is off"
    public static let offDetail = "New dictations aren't saved. The ones already saved stay until you delete them or their time is up."
    public static let lockedTitle = "History is locked"
    public static let lockedDetail = "Earlet couldn't open its key in your login keychain, so saved dictations can't be shown and new ones aren't saved. If the keychain is locked, unlock it in Keychain Access, then click Try Again. Dictation itself still works."
    public static let storage = "Saved encrypted on this Mac, under a key kept in your login keychain. A password field, Secure Input or a spoken command is never saved."
    public static let deleteAllQuestion = "Delete all history?"
    public static let deleteAllDetail = "Every saved dictation and recording is deleted from this Mac, and the key that opens them is destroyed. This can't be undone."
    public static let deleteOneQuestion = "Delete this dictation?"
    public static let deleteOneDetail = "Its words and its recording are deleted from this Mac."
    public static let countsFootnote = "Counted from your history on this Mac. Each Chinese, Japanese or Korean character counts as one word."

    /// Dictations a newer version saved: kept, and shown by that version.
    public static func newer(_ count: Int) -> String {
        count == 1
            ? "1 dictation was saved by a newer version of Earlet. It is kept, for that version to show."
            : "\(count) dictations were saved by a newer version of Earlet. They are kept, for that version to show."
    }

    public static func unreadable(_ count: Int) -> String {
        count == 1
            ? "1 saved dictation can't be opened with this Mac's history key."
            : "\(count) saved dictations can't be opened with this Mac's history key."
    }

    // ─── What the correction watch made of a dictation ───

    /// A row's learning line: a glyph in its tone and a sentence, in the
    /// row's secondary style.
    public struct LearningLine: Equatable, Sendable {
        public var symbol: String
        public var tone: DictationColorRole
        public var text: String
    }

    /// What a dictation's row says about its correction watch; nil when
    /// there was no watch, or it ended before it could tell. Learned
    /// entries and waiting rewrites are named, as the Vocabulary list names
    /// them; a secret-shaped rewrite never reaches the record to be named.
    public static func learning(_ learning: DictationHistoryEntry.Learning?, watching: Bool) -> LearningLine? {
        guard let learning else {
            return watching ? LearningLine(symbol: "eye", tone: .ink3, text: "Watching for your fixes…") : nil
        }
        switch learning.outcome {
        case .notWatched:
            return LearningLine(symbol: "eye.slash", tone: .ink3,
                                text: "Couldn't read this field, so a fix here isn't learned")
        case .noFix:
            return LearningLine(symbol: "eye", tone: .ink3, text: "Watched for fixes: none made")
        case .changeNotKept:
            return LearningLine(symbol: "pencil", tone: .ink3,
                                text: "Saw a change, but it didn't stay still long enough to learn from")
        case .nothingLearned:
            return LearningLine(symbol: "pencil", tone: .ink3, text: "Saw your fix; nothing in it to learn")
        case .alreadyKnown:
            return LearningLine(symbol: "checkmark", tone: .ink3, text: "Saw your fix; it's already in your vocabulary")
        case .needsAnotherFix:
            return LearningLine(symbol: "clock", tone: .wheatStrong, text: learning.waiting.isEmpty
                ? "Saw your fix; the same fix once more and Earlet uses it"
                : "Saw your fix: \(quoted(learning.waiting)) needs the same fix once more")
        case .learned:
            var text = "Learned \(quoted(learning.learned))"
            if !learning.waiting.isEmpty { text += "; \(quoted(learning.waiting)) needs the same fix once more" }
            return LearningLine(symbol: "checkmark.circle.fill", tone: .live, text: text)
        case .unknown:
            return nil
        }
    }

    /// Home's line under the last seven days' figures; nil when none of
    /// those dictations has a watch's record.
    public static func learningSummary(_ stats: DictationLearningStats) -> String? {
        guard stats.recorded > 0 else { return nil }
        let typedIn = "the \(stats.recorded) \(stats.recorded == 1 ? "dictation" : "dictations") it typed in"
        guard stats.watched > 0 else {
            return "Learning: Earlet couldn't read the field for any of \(typedIn). It learns only in apps whose text it can read; adding a word in Vocabulary always works."
        }
        let watched = stats.watched < stats.recorded ? "\(stats.watched) of \(typedIn)"
            : (stats.recorded == 1 ? typedIn : "all \(stats.recorded) dictations it typed in")
        guard stats.fixesSeen > 0 else { return "Learning: Earlet could watch \(watched), and saw no fixes in them." }
        let fixes = stats.fixesSeen == 1 ? "saw your fix in 1" : "saw your fixes in \(stats.fixesSeen)"
        return "Learning: Earlet could watch \(watched), \(fixes) and learned from \(stats.learned)."
    }

    /// “GCP”, “GCP” and “jcp → GCP”, “a”, “b” and “c”: in English whatever
    /// the system's language, like the rest of the window.
    static func quoted(_ items: [String]) -> String {
        let quoted = items.map { "“\($0)”" }
        guard let last = quoted.last else { return "" }
        return quoted.count == 1 ? last : quoted.dropLast().joined(separator: ", ") + " and " + last
    }

    /// The question before a shorter keep deletes what it would.
    public static func keepQuestion(dictations: Int, recordings: Int) -> String {
        switch (dictations, recordings) {
        case (0, let recordings): return "Delete \(recordings) \(recordings == 1 ? "recording" : "recordings")?"
        case (let dictations, _): return "Delete \(dictations) older \(dictations == 1 ? "dictation" : "dictations")?"
        }
    }
}
