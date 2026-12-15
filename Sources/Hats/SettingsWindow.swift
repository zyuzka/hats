import AppKit
import SwiftUI

struct SettingsTabs: View {
    @ObservedObject var model: HatsModel
    @ObservedObject var drafts: SettingsDrafts
    @ObservedObject var choice: SettingsTabChoice

    var body: some View {
        TabView(selection: $choice.tab) {
            GeneralPanel(model: model)
                .tabItem { Text("General") }
                .tag(SettingsTab.general)
            ManageHatsPanel(model: model, open: nil)
                .tabItem { Text("Hats") }
                .tag(SettingsTab.hats)
            AutoSwitchPanel(model: model, drafts: drafts)
                .tabItem { Text("Auto-switch") }
                .tag(SettingsTab.autoSwitch)
            ContextThresholdsPanel(model: model, drafts: drafts)
                .tabItem { Text("Context (beta)") }
                .tag(SettingsTab.context)
            GatewaysPanel(model: model, drafts: drafts)
                .tabItem { Text("Gateway") }
                .tag(SettingsTab.gateway)
        }
        .padding(14)
        .frame(width: 460, height: 456)
        .onChange(of: model.snapshot.settings) { now in drafts.prune(in: now) }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: HatsModel?
    private var drafts = SettingsDrafts()
    private let choice = SettingsTabChoice()

    func show(model: HatsModel, on tab: SettingsTab?) {
        DockPresence.aWindowIsAboutToOpen()
        choice.tab = SettingsTabChoice.getTabOnOpening(
            asked: tab,
            shown: choice.tab,
            isTheWindowOpen: window != nil
        )
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        self.model = model
        drafts = SettingsDrafts()
        let view = SettingsTabs(model: model, drafts: drafts, choice: choice)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Hats Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.makeFirstResponder(nil)
        guard let model else { return true }

        return SettingsCloseQuestion.canClose(
            drafts: drafts,
            in: model.snapshot.settings,
            ask: SettingsCloseQuestion.findAnswer
        )
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

enum SettingsCloseQuestion {
    case discard
    case cancel

    static let answers: [SettingsCloseQuestion] = [
        .discard,
        .cancel,
    ]

    static func canClose(
        drafts: SettingsDrafts,
        in settings: AppSettings,
        ask: ([SettingsLeftover]) -> SettingsCloseQuestion
    ) -> Bool {
        let leftovers = drafts.getLeftovers(in: settings)
        guard !leftovers.isEmpty else { return true }
        switch ask(leftovers) {
        case .discard:
            drafts.discardAll()
            return true
        case .cancel:
            return false
        }
    }

    static func findAnswer(_ leftovers: [SettingsLeftover]) -> SettingsCloseQuestion {
        getAnswer(at: PromptWindow.ask(getPrompt(leftovers), keys: .enterPicksTheFirst))
    }

    static func getPrompt(_ leftovers: [SettingsLeftover]) -> HatPrompt {
        let lines = leftovers.map { "\($0.name) \(getShown($0.text)): \($0.reason)" }

        return HatPrompt(
            title: "Some typed numbers were not applied",
            text: (lines + ["Discard them, or cancel and fix them."]).joined(separator: "\n"),
            buttons: answers.map(getTitle)
        )
    }

    static let shownDigits = 8

    static func getShown(_ text: String) -> String {
        text.count > shownDigits ? text.prefix(shownDigits) + "…" : text
    }

    static func getAnswer(at index: Int) -> SettingsCloseQuestion {
        guard answers.indices.contains(index) else { return .cancel }

        return answers[index]
    }

    private static func getTitle(_ answer: SettingsCloseQuestion) -> String {
        switch answer {
        case .discard: return "Discard"
        case .cancel: return "Cancel"
        }
    }
}
