import Foundation

enum PopoverSettle {
    static func runOutsideTheMainQueue(
        isShown: Bool,
        close: () -> Void,
        later: (@escaping () -> Void) -> Void,
        work: @escaping () -> Void
    ) {
        run(
            isShown: isShown,
            close: close,
            later: later,
            work: { RunLoop.main.perform(work) }
        )
    }

    static func run(
        isShown: Bool,
        close: () -> Void,
        later: (@escaping () -> Void) -> Void,
        work: @escaping () -> Void
    ) {
        guard isShown else { return work() }
        close()
        later(work)
    }
}
