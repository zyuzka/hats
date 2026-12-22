import AppKit
import SwiftUI

protocol SignInWindowFace: AnyObject {
    var wasClosedByAPerson: () -> Void { get set }

    func show(_ model: SignInModel)
    func close()
}

final class SignInWindow: NSObject, NSWindowDelegate, SignInWindowFace {
    private var window: NSWindow?
    private var closing = false
    private weak var shown: SignInModel?

    var wasClosedByAPerson: () -> Void = { Journal.log("signIn.closeIgnored") }

    func show(_ model: SignInModel) {
        DockPresence.aWindowIsAboutToOpen()
        let isNew = shown !== model
        shown = model
        if let window {
            if isNew { window.contentViewController = NSHostingController(rootView: SignInView(model: model)) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = NSHostingController(rootView: SignInView(model: model))
        let window = NSWindow(contentViewController: controller)
        window.title = "Sign in"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = .floating
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        guard let window else { return }
        closing = true
        window.close()
        self.window = nil
        closing = false
    }

    func windowWillClose(_ notification: Notification) {
        guard !closing else { return }
        window = nil
        wasClosedByAPerson()
    }
}
