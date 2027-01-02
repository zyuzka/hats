import AppKit

enum KeyboardNavigation {
    static var isOn: Bool { NSApp?.isFullKeyboardAccessEnabled ?? false }
}
