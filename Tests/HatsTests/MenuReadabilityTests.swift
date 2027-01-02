import AppKit
@testable import Hats
import SwiftUI
import XCTest

final class MenuReadabilityTests: XCTestCase {
    private func getLuminance(_ color: NSColor) throws -> Double {
        let parts = try XCTUnwrap(color.usingColorSpace(.sRGB))
        let linear = [parts.redComponent, parts.greenComponent, parts.blueComponent].map { part -> Double in
            part <= 0.03928 ? Double(part) / 12.92 : pow((Double(part) + 0.055) / 1.055, 2.4)
        }

        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private func getContrast(_ one: NSColor, _ other: NSColor) throws -> Double {
        let (a, b) = (try getLuminance(one), try getLuminance(other))

        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testAWarningCanBeReadInBothAppearances() throws {
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            var contrast = 0.0
            try XCTUnwrap(NSAppearance(named: look)).performAsCurrentDrawingAppearance {
                contrast = (try? getContrast(ProviderColors.warning, .windowBackgroundColor)) ?? 0
            }
            XCTAssertGreaterThanOrEqual(contrast, 4.5, "small text needs 4.5 to 1: \(look.rawValue)")
        }
    }

    func testNoTextIsSystemOrange() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Hats")
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(of: "Color.orange.opacity", with: "")
            XCTAssertFalse(text.contains("Color.orange") || text.contains("(.orange)"), file.lastPathComponent)
        }
    }

    func testABarSaysItsNumberAloudAndShowsNone() {
        let cases: [(UsageBarFill, String?, String)] = [
            (.solid, "18:12", "5h: 41%, resets 18:12"),
            (.solid, nil, "5h: 41%"),
            (.faint, "18:12", "5h: 41%, not confirmed, resets 18:12"),
            (.emptyDashed, "18:12", "5h: unknown, resets 18:12"),
        ]
        for (fill, resets, spoken) in cases {
            let bar = UsageBar(label: "5h", percent: 41, tone: .neutral, fill: fill, resets: resets)
            XCTAssertEqual(bar.spoken, spoken)
        }
    }

    func testALongAddressStaysOnOneLineInBothDisplays() {
        for display in UsageDisplay.allCases {
            let heights = ["a@b.co", "a.very.long.address.for.testing@some-company-name.example.com"].map { address in
                getHeight(of: address, display: display)
            }
            XCTAssertEqual(heights[0], heights[1], "\(display): the row grew with the address")
        }
    }

    private func getHeight(of address: String, display: UsageDisplay) -> CGFloat {
        var hat = Account(id: "a", email: address, browser: nil)
        hat.name = "Personal"
        let window = UsageWindow(used: 41, limit: 100, resetsAt: Date().addingTimeInterval(9000))
        let row = HatRowState(
            hat: hat,
            isWearing: false,
            usage: UsageReading(session: window, weekly: window),
            usageTrouble: nil,
            week: WeekSighting(window: window, isConfirmed: true)
        )
        let view = HatRowView(
            row: row,
            isChanging: false,
            handover: nil,
            display: display,
            tool: .claudeCode,
            onWear: {},
            onRelogin: {}
        )

        return NSHostingView(rootView: view.frame(width: 340)).fittingSize.height
    }

    func testAHatIsAButtonSoTheKeyboardAndVoiceOverReachIt() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let row = try String(contentsOf: root.appendingPathComponent("Sources/Hats/HatRowView.swift"), encoding: .utf8)
        let list = try String(contentsOf: root.appendingPathComponent("Sources/Hats/HatListView.swift"), encoding: .utf8)

        XCTAssertTrue(row.contains("Button(action: tapped)"))
        XCTAssertFalse(row.contains("onTapGesture"))
        XCTAssertTrue(row.contains(".focusable(KeyboardNavigation.isOn && row.click != .nothing)"))
        XCTAssertFalse(list.contains(".focusable(false)"))
    }
}
