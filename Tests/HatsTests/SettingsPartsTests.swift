import AppKit
@testable import Hats
import SwiftUI
import XCTest

final class SettingsPartsTests: XCTestCase {
    private static let visibleHeight: CGFloat = 400

    private func createModel(_ change: (inout HatsSnapshot) -> Void = { _ in }) -> HatsModel {
        let model = HatsModel()
        var snapshot = HatsSnapshot()
        snapshot.settings.isGatewayEnabled = true
        snapshot.gateway = .running
        change(&snapshot)
        model.snapshot = snapshot

        return model
    }

    private func getHeight<Content: View>(_ content: Content) -> CGFloat {
        let host = NSHostingView(rootView: content.frame(width: 432))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 432, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let end = Date().addingTimeInterval(2)
        while findDocument(in: host) == nil, Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        return findDocument(in: host)?.frame.height ?? 0
    }

    private func findDocument(in view: NSView) -> NSView? {
        (view as? NSScrollView)?.documentView ?? view.subviews.lazy.compactMap { self.findDocument(in: $0) }.first
    }

    func testTheContextAndGatewayTabsFitWithoutALongScroll() {
        let model = createModel()
        let context = getHeight(ContextThresholdsPanel(model: model, drafts: SettingsDrafts()))
        let gateway = getHeight(GatewaysPanel(model: model, drafts: SettingsDrafts()))

        for (name, height) in [("Context", context), ("Gateway", gateway)] {
            XCTAssertGreaterThan(height, 200, "\(name) was drawn")
            XCTAssertLessThan(height, Self.visibleHeight + 50, "\(name) grew past the window again")
        }
    }

    func testATroubleInsideAdvancedOpensIt() {
        let quiet = createModel()
        let troubles: [(String, (inout HatsSnapshot) -> Void)] = [
            ("the port was refused", { $0.portRefusal = "port 9000 is taken" }),
            ("the gateway failed", { $0.gateway = .failed("port 8787 is taken") }),
            ("the check file", { $0.gatewayCheckTrouble = "no space left" }),
            ("another gateway in the profile", { $0.environment = Self.createReport(.foreign(value: "http://127.0.0.1:1")) }),
            ("an unreadable profile after Keep mine", {
                $0.settings.foreignProfileResolution = .keepMine
                $0.environment = Self.createReport(.unreadable)
            }),
        ]
        let closed = getHeight(GatewaysPanel(model: quiet, drafts: SettingsDrafts()))

        XCTAssertFalse(GatewayAdvancedRows.needsAttention(quiet.snapshot, drafts: SettingsDrafts()))
        for (name, change) in troubles {
            let model = createModel(change)
            XCTAssertTrue(GatewayAdvancedRows.needsAttention(model.snapshot, drafts: SettingsDrafts()), name)
            let height = getHeight(GatewaysPanel(model: model, drafts: SettingsDrafts()))
            XCTAssertGreaterThan(height, closed + 100, "\(name): a closed section would hide it")
        }
    }

    private static func createReport(_ verdict: ShellEnvironment.Verdict) -> GatewayEnvironmentReport {
        GatewayEnvironmentReport(verdict: verdict, profilePath: "~/.zshrc", wrote: false)
    }

    func testAChoiceOfThePersonDoesNotHoldAdvancedOpen() {
        let choices: [(String, (inout HatsSnapshot) -> Void)] = [
            ("a short settle", { $0.settings.gatewaySettleSeconds = 2 }),
            ("the gateway is off", { $0.environment = Self.createReport(.withdrawn) }),
            ("Keep mine", {
                $0.settings.foreignProfileResolution = .keepMine
                $0.environment = Self.createReport(.foreign(value: "http://127.0.0.1:1"))
            }),
        ]
        for (name, change) in choices {
            let snapshot = createModel(change).snapshot
            XCTAssertFalse(GatewayAdvancedRows.needsAttention(snapshot, drafts: SettingsDrafts()), name)
        }
    }

    func testAPercentThatCodexCannotUseIsAWarningAndOpensAdvanced() {
        let small = createModel {
            $0.settings.contextThresholds.setWarn(10)
            $0.settings.contextThresholds.setSave(11)
            $0.settings.codexContextWindow = 100_000
        }
        let closed = getHeight(ContextThresholdsPanel(model: createModel(), drafts: SettingsDrafts()))

        XCTAssertNil(HatsCopy.getCodexPercentWarning(savePercent: nil, window: 100_000))
        XCTAssertNil(HatsCopy.getCodexPercentWarning(savePercent: 90, window: 1_000_000))
        XCTAssertEqual(
            HatsCopy.getCodexPercentWarning(savePercent: 11, window: 100_000),
            "Codex compacts at its own limit, not at 11%: 10450 tokens is too low for it."
        )
        XCTAssertGreaterThan(getHeight(ContextThresholdsPanel(model: small, drafts: SettingsDrafts())), closed + 100)
    }

    func testABadNumberKeepsAdvancedOpen() {
        let model = createModel()
        for field in [SettingsField.port, .settle, .codexPort] {
            let drafts = SettingsDrafts()
            drafts.setText("99999999", of: field, in: model.snapshot.settings)
            XCTAssertTrue(GatewayAdvancedRows.needsAttention(model.snapshot, drafts: drafts), "\(field)")
        }
        let closed = getHeight(ContextThresholdsPanel(model: model, drafts: SettingsDrafts()))
        for field in [SettingsField.codexWindow, .keepNotes] {
            let drafts = SettingsDrafts()
            drafts.setText("1", of: field, in: model.snapshot.settings)
            let height = getHeight(ContextThresholdsPanel(model: model, drafts: drafts))
            XCTAssertGreaterThan(height, closed + 100, "\(field)")
        }
    }

    func testAPortIsWrittenWithoutASeparator() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats/GatewayAdvancedRows.swift")

        XCTAssertTrue(try String(contentsOf: source, encoding: .utf8).contains("Button(String(\"Try \\(nextPortToTry)\"))"))
    }
}
