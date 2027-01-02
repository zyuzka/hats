import Foundation

struct CodexContinueMemory: Equatable {
    private var acted: [String: Date] = [:]
    private var handled: [String: Date] = [:]

    var remembered: Set<String> { Set(acted.keys).union(handled.keys) }

    mutating func due(
        _ scan: CodexWindowScan,
        warn: Int?,
        save: Int?,
        now: Date
    ) -> [CodexWindowMark] {
        forgetTheGone(scan.present, now: now)
        guard let warn, let save else { return [] }
        for mark in scan.marks where mark.percent < warn {
            acted[mark.session] = nil
        }

        return scan.marks
            .filter {
                isDue(
                    $0,
                    save: save,
                    now: now
                )
            }
            .sorted { $0.writtenAt < $1.writtenAt }
    }

    mutating func due(
        _ marks: [CodexWindowMark],
        warn: Int?,
        save: Int?,
        now: Date
    ) -> [CodexWindowMark] {
        due(
            CodexWindowScan(marks: marks, present: Set(marks.map(\.session))),
            warn: warn,
            save: save,
            now: now
        )
    }

    mutating func noteActed(_ mark: CodexWindowMark) {
        acted[mark.session] = mark.writtenAt
        handled[mark.session] = mark.writtenAt
    }

    mutating func noteHandled(_ mark: CodexWindowMark) {
        handled[mark.session] = mark.writtenAt
    }

    private mutating func forgetTheGone(_ present: Set<String>, now: Date) {
        let isKept: (String, Date) -> Bool = { session, at in
            present.contains(session) || now.timeIntervalSince(at) <= CodexContinue.freshFor
        }
        acted = acted.filter { isKept($0.key, $0.value) }
        handled = handled.filter { isKept($0.key, $0.value) }
    }

    private func isDue(
        _ mark: CodexWindowMark,
        save: Int,
        now: Date
    ) -> Bool {
        let idle = now.timeIntervalSince(mark.writtenAt)
        let hasEndedATurnAboveSave = mark.event == CodexContinue.endOfTurn && mark.fillAfterTheTurn >= save
        let hasRestedLongEnough = idle >= CodexContinue.idleFor && idle <= CodexContinue.freshFor
        let isNew = acted[mark.session] == nil && handled[mark.session] != mark.writtenAt

        return hasEndedATurnAboveSave && hasRestedLongEnough && isNew
    }
}
