import AppKit
import SwiftUI
import XCTest
@testable import CardEnvelopeBuilder

final class CanvasAppearanceTests: XCTestCase {
    func testCanvasControlsHaveContrastInAquaAndDarkAqua() throws {
        let light = try check(.aqua, scheme: .light)
        let dark = try check(.darkAqua, scheme: .dark)
        XCTAssertGreaterThan(light.background, dark.background)
        XCTAssertLessThan(light.text, dark.text)
    }

    private func check(_ name: NSAppearance.Name, scheme: ColorScheme) throws -> (text: Double, background: Double) {
        guard #available(macOS 14, *) else { throw XCTSkip("SwiftUI color resolution requires macOS 14.") }
        let appearance = try XCTUnwrap(NSAppearance(named: name))
        var levels: (text: Double, background: Double)?
        appearance.performAsCurrentDrawingAppearance {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let canvas = luminance(WorkspaceColor.canvas.resolve(in: environment))
            let panel = luminance(WorkspaceColor.panel.resolve(in: environment))
            let ink = luminance(WorkspaceColor.ink.resolve(in: environment))
            let ticks = luminance(WorkspaceColor.muted.resolve(in: environment))
            let focus = luminance(WorkspaceColor.focus.resolve(in: environment))
            XCTAssertGreaterThanOrEqual(contrast(ink, canvas), 4.5)
            XCTAssertGreaterThanOrEqual(contrast(ink, panel), 4.5)
            XCTAssertGreaterThanOrEqual(contrast(ticks, panel), 4.5)
            XCTAssertGreaterThanOrEqual(contrast(focus, panel), 3)
            levels = (text: ink, background: canvas)
        }
        return try XCTUnwrap(levels)
    }

    @available(macOS 14, *)
    private func luminance(_ color: Color.Resolved) -> Double {
        func linear(_ channel: Float) -> Double {
            let value = Double(channel)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    private func contrast(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
