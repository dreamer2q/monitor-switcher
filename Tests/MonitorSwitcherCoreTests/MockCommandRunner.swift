import Foundation
import os
@testable import MonitorSwitcherCore

struct RecordedCall: Sendable, Equatable {
    let executable: String
    let arguments: [String]
}

final class MockCommandRunner: CommandRunning, @unchecked Sendable {
    struct State: Sendable {
        var executables: Set<String> = [
            "/mock/bin/m1ddc",
            "/mock/bin/displayplacer",
            "/mock/bin/SwitchAudioSource",
        ]
        var calls: [RecordedCall] = []
        var sleeps: [Double] = []
        var currentInput: String = "18"
        var displayListOutput: String = """
        [1] Demo Primary 4K (11111111-1111-1111-1111-111111111111)
        [2] Demo Secondary (22222222-2222-2222-2222-222222222222)
        """
        var displayPlacerListOutput: String = """
        Persistent screen id: 11111111-1111-1111-1111-111111111111
        Persistent screen id: 22222222-2222-2222-2222-222222222222
        displayplacer "id:11111111-1111-1111-1111-111111111111 res:1920x1080 hz:144" "id:22222222-2222-2222-2222-222222222222 res:1920x1080 hz:60"
        """
        var audioOutputs: [String] = ["Mac mini Speakers", "Demo Primary 4K"]
        var displayPlacerFailuresRemaining: Int = 0
        var secondaryDDCUnsupported: Bool = true
        var m1ddcSetInputExitCode: Int32 = 0
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(state: State = State()) {
        self.lock = OSAllocatedUnfairLock(initialState: state)
    }

    var calls: [RecordedCall] {
        lock.withLock { $0.calls }
    }

    var sleeps: [Double] {
        lock.withLock { $0.sleeps }
    }

    var currentInput: String {
        get { lock.withLock { $0.currentInput } }
        set { lock.withLock { $0.currentInput = newValue } }
    }

    func update(_ body: @Sendable (inout State) -> Void) {
        lock.withLock(body)
    }

    func isExecutable(atPath path: String) -> Bool {
        lock.withLock { $0.executables.contains(path) }
    }

    func sleep(seconds: Double) {
        lock.withLock { $0.sleeps.append(seconds) }
    }

    func run(executable: String, arguments: [String], environment: [String: String]?) throws -> CommandResult {
        lock.withLock { state in
            state.calls.append(RecordedCall(executable: executable, arguments: arguments))
            let tool = URL(fileURLWithPath: executable).lastPathComponent

            switch tool {
            case "m1ddc":
                if arguments == ["display", "list"] {
                    return CommandResult(exitCode: 0, stdout: state.displayListOutput, stderr: "")
                }
                if arguments.count == 4 && arguments[0] == "display" && arguments[2] == "get" && arguments[3] == "input" {
                    let uuid = arguments[1]
                    if state.secondaryDDCUnsupported && uuid == "22222222-2222-2222-2222-222222222222" {
                        return CommandResult(exitCode: 1, stdout: "DDC communication failure: no valid reply\n", stderr: "")
                    }
                    return CommandResult(exitCode: 0, stdout: "\(state.currentInput)\n", stderr: "")
                }
                if arguments.count == 5 && arguments[0] == "display" && arguments[2] == "set" && arguments[3] == "input" {
                    if state.m1ddcSetInputExitCode != 0 {
                        return CommandResult(exitCode: state.m1ddcSetInputExitCode, stdout: "", stderr: "DDC write error")
                    }
                    state.currentInput = arguments[4]
                    return CommandResult(exitCode: 0, stdout: "", stderr: "")
                }
                return CommandResult(exitCode: 1, stdout: "", stderr: "unsupported m1ddc args")

            case "displayplacer":
                if arguments == ["list"] {
                    return CommandResult(exitCode: 0, stdout: state.displayPlacerListOutput, stderr: "")
                }
                if state.displayPlacerFailuresRemaining > 0 {
                    state.displayPlacerFailuresRemaining -= 1
                    return CommandResult(exitCode: 1, stdout: "", stderr: "transient displayplacer error")
                }
                return CommandResult(exitCode: 0, stdout: "", stderr: "")

            case "SwitchAudioSource":
                if arguments == ["-a", "-t", "output"] {
                    return CommandResult(exitCode: 0, stdout: state.audioOutputs.joined(separator: "\n") + "\n", stderr: "")
                }
                if arguments.count == 4 && arguments[0] == "-t" && arguments[1] == "output" && arguments[2] == "-s" {
                    return CommandResult(exitCode: 0, stdout: "", stderr: "")
                }
                return CommandResult(exitCode: 1, stdout: "", stderr: "unsupported SwitchAudioSource args")

            default:
                return CommandResult(exitCode: 127, stdout: "", stderr: "unknown tool: \(executable)")
            }
        }
    }
}
