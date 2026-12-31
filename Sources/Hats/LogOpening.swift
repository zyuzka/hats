enum LogOpening {
    static let title = "The log may still hold email addresses"

    static func getWarning(_ trouble: String) -> String {
        "Hats could not hide the addresses in the earlier lines of the log: \(trouble). "
            + "Look through the log before you send it to anyone."
    }

    static func open(
        hiding getTrouble: () -> String?,
        informing inform: (_ title: String, _ text: String) -> Void,
        opening show: () -> Void
    ) {
        if let trouble = getTrouble() { inform(title, getWarning(trouble)) }
        show()
    }
}
