import Foundation
import XCTest
@testable import MonitorSwitcherCore

final class CLITests: XCTestCase {
    func testParseNoArgsLaunchesMenuBar() {
        XCTAssertEqual(CLI.parse(arguments: []), .launchMenuBar(configPath: nil))
        XCTAssertEqual(CLI.parse(arguments: ["-psn_0_12345"]), .launchMenuBar(configPath: nil))
        XCTAssertEqual(CLI.parse(arguments: ["--config", "/tmp/my.cfg"]), .launchMenuBar(configPath: "/tmp/my.cfg"))
        XCTAssertEqual(CLI.parse(arguments: ["menubar"]), .launchMenuBar(configPath: nil))
        XCTAssertEqual(CLI.parse(arguments: ["app"]), .launchMenuBar(configPath: nil))
    }

    func testParseCommandsAndAliases() {
        XCTAssertEqual(CLI.parse(arguments: ["toggle"]), .toggle(configPath: nil, dryRun: false))
        XCTAssertEqual(CLI.parse(arguments: ["-n", "ps5"]), .external(configPath: nil, dryRun: true))
        XCTAssertEqual(CLI.parse(arguments: ["ext", "--dry-run"]), .external(configPath: nil, dryRun: true))
        XCTAssertEqual(CLI.parse(arguments: ["console"]), .external(configPath: nil, dryRun: false))
        XCTAssertEqual(CLI.parse(arguments: ["host"]), .mac(configPath: nil, dryRun: false))
        XCTAssertEqual(CLI.parse(arguments: ["status", "--json"]), .status(configPath: nil, json: true))
        XCTAssertEqual(CLI.parse(arguments: ["init", "--force"]), .initConfig(configPath: nil, force: true))
        XCTAssertEqual(CLI.parse(arguments: ["-v"]), .version)
        XCTAssertEqual(CLI.parse(arguments: ["--help"]), .help)
    }

    func testParseRejectsInvalidArgs() {
        if case .error = CLI.parse(arguments: ["--unknown"]) {} else {
            XCTFail("Expected error for unknown option")
        }
        if case .error = CLI.parse(arguments: ["--config"]) {} else {
            XCTFail("Expected error for missing --config value")
        }
        if case .error = CLI.parse(arguments: ["toggle", "extra"]) {} else {
            XCTFail("Expected error for extra argument")
        }
        if case .error = CLI.parse(arguments: ["--dry-run"]) {} else {
            XCTFail("Expected error for CLI-only flag without subcommand")
        }
    }

    func testExecuteStatusAndToggleViaCLI() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("monitor-switcher-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let cfgURL = tmpDir.appendingPathComponent("config")
        try """
        PRIMARY_DISPLAY_NAME="Demo Primary 4K"
        SECONDARY_DISPLAY_NAME="Demo Secondary"
        EXTERNAL_INPUT="17"
        MAC_INPUT="18"
        RECONNECT_DELAY="0"
        M1DDC_BIN="/mock/bin/m1ddc"
        DISPLAYPLACER_BIN="/mock/bin/displayplacer"
        SWITCHAUDIO_BIN="/mock/bin/SwitchAudioSource"
        """.write(to: cfgURL, atomically: true, encoding: .utf8)

        let runner = MockCommandRunner()
        let system = SystemEnvironment(
            architecture: "arm64",
            macOSVersion: "15.4.0",
            environment: ["PATH": "/mock/bin"],
            homeDirectory: tmpDir
        )

        var stdout: [String] = []
        var stderr: [String] = []

        let statusCode = CLI.execute(
            action: CLI.parse(arguments: ["-c", cfgURL.path, "status", "--json"]),
            runner: runner,
            system: system,
            writeOut: { stdout.append($0) },
            writeErr: { stderr.append($0) },
            postNotification: false
        )
        XCTAssertEqual(statusCode, 0)
        XCTAssertTrue(stderr.isEmpty)
        XCTAssertTrue(stdout.joined().contains("\"mode\":\"mac\""))

        stdout.removeAll()
        let toggleCode = CLI.execute(
            action: CLI.parse(arguments: ["-c", cfgURL.path, "toggle"]),
            runner: runner,
            system: system,
            writeOut: { stdout.append($0) },
            writeErr: { stderr.append($0) },
            postNotification: false
        )
        XCTAssertEqual(toggleCode, 0)
        XCTAssertEqual(runner.currentInput, "17")
        XCTAssertTrue(stdout.joined().contains("-> External"))
    }
}
