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
