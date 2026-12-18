import Carbon
import Foundation
import XCTest
@testable import Switcher

@MainActor
final class AppSettingsTests: XCTestCase {
    func testDefaultClipDurationAndClamping() {
        let suiteName = "com.switchcapture.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.clipDurationSeconds, 30.0)
        XCTAssertEqual(settings.shortcut, .default)

        settings.clipDurationSeconds = 1.0
        XCTAssertEqual(settings.clipDurationSeconds, 5.0)

        settings.clipDurationSeconds = 999.0
        XCTAssertEqual(settings.clipDurationSeconds, 300.0)
    }

    func testDurationFormatting() {
        XCTAssertEqual(AppSettings.formatDuration(30), "30s")
        XCTAssertEqual(AppSettings.formatDuration(60), "1m")
        XCTAssertEqual(AppSettings.formatDuration(90), "1m 30s")
    }

    func testShortcutDisplayString() {
        let shortcut = KeyboardShortcutConfig(
            keyCode: UInt32(kVK_ANSI_S),
            carbonModifiers: UInt32(controlKey | shiftKey)
        )
        XCTAssertEqual(shortcut.displayString, "⌃⇧S")
    }

    func testUniqueClipURLAvoidsCollisions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwitcherURLTest_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = ClipExporter.uniqueClipURL(in: tempDir, date: date)
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Switcher_"))
        XCTAssertEqual(first.pathExtension, "mp4")

        FileManager.default.createFile(atPath: first.path, contents: Data())
        let second = ClipExporter.uniqueClipURL(in: tempDir, date: date)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.lastPathComponent.contains("-2.mp4"))
    }
}
