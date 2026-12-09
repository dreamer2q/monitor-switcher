import Foundation
import MonitorSwitcherCore

let args = Array(CommandLine.arguments.dropFirst())
let action = CLI.parse(arguments: args)

switch action {
case .launchMenuBar(let configPath):
    MainActor.assumeIsolated {
        MenuBarApp.run(configPath: configPath)
    }
default:
    let exitCode = CLI.execute(action: action)
    exit(exitCode)
}
