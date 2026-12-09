import Foundation
import XCTest
@testable import MonitorSwitcherCore

final class ConfigTests: XCTestCase {
    func testParseQuotedUnquotedAndComments() throws {
        let raw = """
        # Comment line
        PRIMARY_DISPLAY_NAME='Demo Primary 4K' # trailing comment after single quotes
        SECONDARY_DISPLAY_NAME="Demo Secondary" # trailing comment after double quotes
        EXTERNAL_INPUT=17 # unquoted value with inline comment
        MAC_INPUT="18"
        EXTERNAL_MIRROR=false
        RECONNECT_DELAY="0.5"
        DISPLAY_WAIT_ATTEMPTS="10"
        AUDIO_WAIT_ATTEMPTS="6"
        LAYOUT_RETRIES="2"
        EXTERNAL_LABEL="$(touch /tmp/should-not-run)"
        UNKNOWN_KEY="ignored"
        """

        let config = try Config.parse(raw)
        XCTAssertEqual(config.primaryDisplayName, "Demo Primary 4K")
        XCTAssertEqual(config.secondaryDisplayName, "Demo Secondary")
        XCTAssertEqual(config.externalInput, "17")
        XCTAssertEqual(config.macInput, "18")
        XCTAssertFalse(config.externalMirror)
        XCTAssertEqual(config.reconnectDelay, 0.5)
        XCTAssertEqual(config.displayWaitAttempts, 10)
        XCTAssertEqual(config.audioWaitAttempts, 6)
        XCTAssertEqual(config.layoutRetries, 2)
        // Literal string preserved without shell execution
        XCTAssertEqual(config.externalLabel, "$(touch /tmp/should-not-run)")
    }

    func testParseHandlesCRLF() throws {
        let raw = "PRIMARY_DISPLAY_NAME=\"PG27UQR\"\r\nEXTERNAL_INPUT=\"15\"\r\nMAC_INPUT=\"18\"\r\n"
        let config = try Config.parse(raw)
        XCTAssertEqual(config.primaryDisplayName, "PG27UQR")
        XCTAssertEqual(config.externalInput, "15")
        XCTAssertEqual(config.macInput, "18")
    }

    func testParseExampleTemplateSucceeds() throws {
        let config = try Config.parse(Config.exampleTemplate)
        XCTAssertEqual(config.primaryDisplayName, "PG27UQR")
        XCTAssertEqual(config.secondaryDisplayName, "U27U2G6R4B")
        XCTAssertEqual(config.externalInput, "17")
        XCTAssertEqual(config.macInput, "18")
        XCTAssertTrue(config.externalMirror)
        XCTAssertEqual(config.reconnectDelay, 1.2)
    }

    func testValidationRejectsInvalidNumbersAndBooleans() {
        XCTAssertThrowsError(try Config.parse("RECONNECT_DELAY=\"abc\""))
        XCTAssertThrowsError(try Config.parse("RECONNECT_DELAY=\"-1\""))
        XCTAssertThrowsError(try Config.parse("DISPLAY_WAIT_ATTEMPTS=\"0\""))
        XCTAssertThrowsError(try Config.parse("AUDIO_WAIT_ATTEMPTS=\"-2\""))
        XCTAssertThrowsError(try Config.parse("LAYOUT_RETRIES=\"0\""))
        XCTAssertThrowsError(try Config.parse("EXTERNAL_MIRROR=\"maybe\""))
    }

    func testDefaultURLPrecedence() {
        let home = URL(fileURLWithPath: "/tmp/test-home")

        let defaultURL = Config.defaultURL(explicitPath: nil, environment: [:], homeDirectory: home)
        XCTAssertEqual(defaultURL.path, "/tmp/test-home/.config/monitor-switcher/config")

        let xdgURL = Config.defaultURL(
            explicitPath: nil,
            environment: ["XDG_CONFIG_HOME": "~/xdg"],
            homeDirectory: home
        )
        XCTAssertEqual(xdgURL.path, "/tmp/test-home/xdg/monitor-switcher/config")

        let envURL = Config.defaultURL(
            explicitPath: nil,
            environment: ["XDG_CONFIG_HOME": "~/xdg", "MONITOR_SWITCHER_CONFIG": "~/custom.cfg"],
            homeDirectory: home
        )
        XCTAssertEqual(envURL.path, "/tmp/test-home/custom.cfg")

        let explicitURL = Config.defaultURL(
            explicitPath: "/etc/ms.cfg",
            environment: ["MONITOR_SWITCHER_CONFIG": "~/custom.cfg"],
            homeDirectory: home
        )
        XCTAssertEqual(explicitURL.path, "/etc/ms.cfg")
    }

    func testInitConfigCreateRefuseOverwriteAndForce() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("monitor-switcher-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let target = tmpDir.appendingPathComponent("nested/config")
        try MonitorSwitcherService.initConfig(at: target, force: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))

        XCTAssertThrowsError(try MonitorSwitcherService.initConfig(at: target, force: false)) { error in
            XCTAssertEqual(error as? SwitcherError, .configAlreadyExists(path: target.path))
        }

        try "PRIMARY_DISPLAY_NAME=\"Old\"\n".write(to: target, atomically: true, encoding: .utf8)
        try MonitorSwitcherService.initConfig(at: target, force: true)
        let reloaded = try Config.load(from: target)
        XCTAssertEqual(reloaded.primaryDisplayName, "PG27UQR")
    }
}
