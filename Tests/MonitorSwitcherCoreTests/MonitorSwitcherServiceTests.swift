import Foundation
import XCTest
@testable import MonitorSwitcherCore

final class MonitorSwitcherServiceTests: XCTestCase {
    private func makeDualConfig() -> Config {
        var config = Config()
        config.primaryDisplayName = "Demo Primary 4K"
        config.secondaryDisplayName = "Demo Secondary"
        config.externalInput = "17"
        config.macInput = "18"
        config.externalMirror = true
        config.externalMirrorMode = "res:1920x1080 hz:60 scaling:on origin:(0,0)"
        config.macPrimaryMode = "res:1920x1080 hz:144 enabled:true scaling:on origin:(0,0)"
        config.macSecondaryMode = "res:1920x1080 hz:60 enabled:true scaling:on origin:(1920,0)"
        config.externalAudio = "Mac mini Speakers"
        config.macAudio = "Demo Primary 4K"
        config.reconnectDelay = 1.2
        config.displayWaitAttempts = 3
        config.audioWaitAttempts = 3
        config.layoutRetries = 3
        config.m1ddcBin = "/mock/bin/m1ddc"
        config.displayplacerBin = "/mock/bin/displayplacer"
        config.switchAudioBin = "/mock/bin/SwitchAudioSource"
        return config
    }

    private func makeSystem(arch: String = "arm64") -> SystemEnvironment {
        SystemEnvironment(
            architecture: arch,
            macOSVersion: "15.4.0",
            environment: ["PATH": "/mock/bin:/usr/bin"],
            homeDirectory: URL(fileURLWithPath: "/tmp/home")
        )
    }

    func testDisplayListParsingAndUUIDResolution() {
        let list = """
        [1] Demo Primary 4K (11111111-1111-1111-1111-111111111111)
        [2] Demo Secondary (22222222-2222-2222-2222-222222222222)
        garbage line
        """
        let displays = MonitorSwitcherService.parseDisplayList(list)
        XCTAssertEqual(displays.count, 2)
        XCTAssertEqual(displays[0].name, "Demo Primary 4K")
        XCTAssertEqual(displays[0].uuid, "11111111-1111-1111-1111-111111111111")

        // Exact match
        XCTAssertEqual(
            MonitorSwitcherService.resolveDisplayUUID(name: "Demo Primary 4K", fallback: "FB", displays: displays),
            "11111111-1111-1111-1111-111111111111"
        )
        // Case-insensitive substring match
        XCTAssertEqual(
            MonitorSwitcherService.resolveDisplayUUID(name: "primary 4k", fallback: "FB", displays: displays),
            "11111111-1111-1111-1111-111111111111"
        )
        // Fallback UUID
        XCTAssertEqual(
            MonitorSwitcherService.resolveDisplayUUID(name: "Unknown", fallback: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", displays: displays),
            "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        )
        // Unresolved
        XCTAssertNil(
            MonitorSwitcherService.resolveDisplayUUID(name: "Unknown", fallback: "", displays: displays)
        )
    }

    func testStatusPlainAndJSON() throws {
        let runner = MockCommandRunner()
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        runner.currentInput = "18"
        let macStatus = try service.status()
        XCTAssertEqual(macStatus.mode, .mac)
        XCTAssertEqual(macStatus.plainDescription, "Mac (input=18)")
        let json = try macStatus.jsonString()
        XCTAssertTrue(json.contains("\"mode\":\"mac\""))
        XCTAssertTrue(json.contains("\"input\":\"18\""))
        XCTAssertTrue(json.contains("\"uuid\":\"11111111-1111-1111-1111-111111111111\""))

        runner.currentInput = "17"
        let extStatus = try service.status()
        XCTAssertEqual(extStatus.mode, .external)
        XCTAssertEqual(extStatus.plainDescription, "External (input=17)")

        runner.currentInput = "27"
        let unknownStatus = try service.status()
        XCTAssertEqual(unknownStatus.mode, .unknown)
        XCTAssertEqual(unknownStatus.plainDescription, "Unknown (input=27)")
    }

    func testDualMonitorSwitchToExternalOrdering() throws {
        let runner = MockCommandRunner()
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let outcome = try service.switchToExternal(dryRun: false)
        XCTAssertEqual(outcome.targetMode, .external)
        XCTAssertTrue(outcome.message.contains("-> External (input=17)"))
        XCTAssertTrue(outcome.message.contains("audio -> Mac mini Speakers"))
        XCTAssertEqual(runner.currentInput, "17")

        let calls = runner.calls
        let audioIdx = try XCTUnwrap(calls.firstIndex { $0.executable.hasSuffix("SwitchAudioSource") && $0.arguments == ["-t", "output", "-s", "Mac mini Speakers"] })
        let mirrorIdx = try XCTUnwrap(calls.firstIndex {
            $0.executable.hasSuffix("displayplacer")
                && $0.arguments == ["id:22222222-2222-2222-2222-222222222222+11111111-1111-1111-1111-111111111111 res:1920x1080 hz:60 scaling:on origin:(0,0)"]
        })
        let ddcIdx = try XCTUnwrap(calls.firstIndex {
            $0.executable.hasSuffix("m1ddc")
                && $0.arguments == ["display", "11111111-1111-1111-1111-111111111111", "set", "input", "17"]
        })

        XCTAssertLessThan(audioIdx, mirrorIdx)
        XCTAssertLessThan(mirrorIdx, ddcIdx)
    }

    func testDualMonitorSwitchToMacWithRetry() throws {
        let runner = MockCommandRunner()
        runner.update {
            $0.currentInput = "17"
            $0.displayPlacerFailuresRemaining = 1
        }
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let outcome = try service.switchToMac(dryRun: false)
        XCTAssertEqual(outcome.targetMode, .mac)
        XCTAssertTrue(outcome.message.contains("-> Mac (input=18)"))
        XCTAssertTrue(outcome.message.contains("audio -> Demo Primary 4K"))
        XCTAssertEqual(runner.currentInput, "18")

        // Slept reconnectDelay (1.2) + retry backoff (0.6)
        XCTAssertEqual(runner.sleeps, [1.2, 0.6])

        let dpLayoutCalls = runner.calls.filter {
            $0.executable.hasSuffix("displayplacer") && $0.arguments != ["list"]
        }
        XCTAssertEqual(dpLayoutCalls.count, 2)
        XCTAssertEqual(
            dpLayoutCalls[0].arguments,
            [
                "id:11111111-1111-1111-1111-111111111111 res:1920x1080 hz:144 enabled:true scaling:on origin:(0,0)",
                "id:22222222-2222-2222-2222-222222222222 res:1920x1080 hz:60 enabled:true scaling:on origin:(1920,0)",
            ]
        )
    }

    func testSwitchToMacPropagatesDisplayPlacerErrorAfterRetriesExhausted() {
        let runner = MockCommandRunner()
        runner.update {
            $0.currentInput = "17"
            $0.displayPlacerFailuresRemaining = 10
        }
        var cfg = makeDualConfig()
        cfg.layoutRetries = 2
        let service = MonitorSwitcherService(
            config: cfg,
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        XCTAssertThrowsError(try service.switchToMac(dryRun: false)) { error in
            guard case SwitcherError.commandFailed(let cmd, let code, let stderr) = error else {
                return XCTFail("Expected commandFailed, got \(error)")
            }
            XCTAssertEqual(cmd, "displayplacer")
            XCTAssertEqual(code, 1)
            XCTAssertTrue(stderr.contains("transient displayplacer error"))
        }
    }

    func testToggleCyclesBetweenMacAndExternal() throws {
        let runner = MockCommandRunner()
        runner.currentInput = "18"
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let first = try service.toggle(dryRun: false)
        XCTAssertEqual(first.targetMode, .external)
        XCTAssertEqual(runner.currentInput, "17")

        let second = try service.toggle(dryRun: false)
        XCTAssertEqual(second.targetMode, .mac)
        XCTAssertEqual(runner.currentInput, "18")
    }

    func testSingleMonitorSkipsMirrorAndOptionalAudio() throws {
        let runner = MockCommandRunner()
        var cfg = Config()
        cfg.primaryDisplayName = "primary 4k"
        cfg.externalInput = "15"
        cfg.macInput = "18"
        cfg.externalMirror = true
        cfg.m1ddcBin = "/mock/bin/m1ddc"
        cfg.displayplacerBin = "/mock/bin/displayplacer"

        let service = MonitorSwitcherService(
            config: cfg,
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let outcome = try service.switchToExternal(dryRun: false)
        XCTAssertEqual(outcome.targetMode, .external)
        XCTAssertTrue(outcome.message.contains("input=15"))
        XCTAssertFalse(runner.calls.contains { $0.executable.hasSuffix("displayplacer") })
        XCTAssertFalse(runner.calls.contains { $0.executable.hasSuffix("SwitchAudioSource") })
    }

    func testDryRunMakesZeroMutatingCallsAndPrintsAllPlannedCommands() throws {
        let runner = MockCommandRunner()
        runner.currentInput = "18"
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let outcome = try service.switchToExternal(dryRun: true)
        XCTAssertEqual(runner.currentInput, "18")
        XCTAssertTrue(outcome.dryRunLines.contains { $0.contains("SwitchAudioSource") })
        XCTAssertTrue(outcome.dryRunLines.contains { $0.contains("displayplacer") })
        XCTAssertTrue(outcome.dryRunLines.contains { $0.contains("set input 17") })
        XCTAssertFalse(runner.calls.contains { $0.arguments.contains("set") })
        XCTAssertFalse(runner.calls.contains { $0.executable.hasSuffix("displayplacer") })
    }

    func testDetectReportsDisplaysDDCInputsLayoutAndAudio() {
        let runner = MockCommandRunner()
        let service = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem()
        )

        let output = service.detect()
        XCTAssertTrue(output.contains("Demo Primary 4K (11111111-1111-1111-1111-111111111111): input=18"))
        XCTAssertTrue(output.contains("Demo Secondary (22222222-2222-2222-2222-222222222222): unsupported (DDC communication failure: no valid reply)"))
        XCTAssertTrue(output.contains("displayplacer \"id:11111111"))
        XCTAssertTrue(output.contains("Mac mini Speakers"))
    }

    func testDoctorHealthyAndFailureCases() {
        let runner = MockCommandRunner()
        let healthyService = MonitorSwitcherService(
            config: makeDualConfig(),
            configURL: URL(fileURLWithPath: "/tmp/config"),
            runner: runner,
            system: makeSystem(arch: "arm64")
        )
        let okReport = healthyService.doctor(configFileExists: true)
        XCTAssertTrue(okReport.isHealthy)
        XCTAssertTrue(okReport.formattedText.contains("All required checks passed."))

        let intelRunner = MockCommandRunner()
        intelRunner.update { $0.executables = [] }
        let badService = MonitorSwitcherService(
            config: Config(),
            configURL: URL(fileURLWithPath: "/tmp/missing"),
            runner: intelRunner,
            system: makeSystem(arch: "x86_64")
        )
        let badReport = badService.doctor(configFileExists: false)
        XCTAssertFalse(badReport.isHealthy)
        XCTAssertEqual(badReport.failureCount, 3) // x86_64 + missing m1ddc + missing config
    }
}
