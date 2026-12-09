import Foundation

public enum CLIAction: Sendable, Equatable {
    case launchMenuBar(configPath: String?)
    case toggle(configPath: String?, dryRun: Bool)
    case external(configPath: String?, dryRun: Bool)
    case mac(configPath: String?, dryRun: Bool)
    case status(configPath: String?, json: Bool)
    case detect(configPath: String?)
    case doctor(configPath: String?)
    case initConfig(configPath: String?, force: Bool)
    case version
    case help
    case error(String)
}

public enum CLI {
    public static let didSwitchNotification = Notification.Name("com.monitorswitcher.didSwitch")

    public static func parse(arguments: [String]) -> CLIAction {
        var configPath: String?
        var dryRun = false
        var jsonOutput = false
        var force = false
        var command: String?

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]

            // Ignore macOS LaunchServices process serial number flag when launched from Finder/LaunchAgent
            if arg.hasPrefix("-psn_") {
                i += 1
                continue
            }

            switch arg {
            case "-c", "--config":
                guard i + 1 < arguments.count else {
                    return .error("--config requires a path argument.")
                }
                configPath = arguments[i + 1]
                i += 2
            case "-n", "--dry-run":
                dryRun = true
                i += 1
            case "--json":
                jsonOutput = true
                i += 1
            case "--force":
                force = true
                i += 1
            case "-h", "--help":
                return .help
            case "-v", "--version":
                return .version
            default:
                if arg.hasPrefix("-") {
                    return .error("Unknown option: \(arg) (run 'monitor-switcher --help').")
                }
                if command == nil {
                    command = arg
                    i += 1
                } else {
                    return .error("Unexpected argument: \(arg) (run 'monitor-switcher --help').")
                }
            }
        }

        guard let cmd = command else {
            if dryRun || jsonOutput || force {
                return .error("Specify a command with CLI flags (e.g. 'toggle', 'external', 'mac', 'status', 'init').")
            }
            return .launchMenuBar(configPath: configPath)
        }

        switch cmd {
        case "menubar", "app", "gui":
            return .launchMenuBar(configPath: configPath)
        case "toggle":
            return .toggle(configPath: configPath, dryRun: dryRun)
        case "external", "ext", "ps5", "console":
            return .external(configPath: configPath, dryRun: dryRun)
        case "mac", "host":
            return .mac(configPath: configPath, dryRun: dryRun)
        case "status":
            return .status(configPath: configPath, json: jsonOutput)
        case "detect":
            return .detect(configPath: configPath)
        case "doctor":
            return .doctor(configPath: configPath)
        case "init":
            return .initConfig(configPath: configPath, force: force)
        case "version":
            return .version
        case "help":
            return .help
        default:
            return .error("Unknown command: \(cmd) (run 'monitor-switcher --help').")
        }
    }

    public static func usageText() -> String {
        """
        monitor-switcher v\(AppInfo.version) — Apple Silicon DDC/CI display, layout & audio switcher

        Usage:
          monitor-switcher                      Launch the macOS menu bar app
          monitor-switcher [options] <command>  Run a CLI command

        Commands:
          toggle              Toggle between External and Mac inputs
          external            Switch shared monitor to external input (aliases: ext, ps5, console)
          mac                 Switch shared monitor back to Mac (alias: host)
          status              Show current active mode and DDC input code
          detect              List connected displays, DDC inputs, layout, and audio devices
          doctor              Verify environment, tools, config, and display resolution
          init                Create a starter config at ~/.config/monitor-switcher/config
          menubar             Explicitly launch the macOS menu bar app (aliases: app, gui)
          version             Print version
          help                Show this help message

        Options:
          -c, --config PATH   Use a custom config file (or set MONITOR_SWITCHER_CONFIG)
          -n, --dry-run       Print planned actions without changing displays or audio
              --json          Output machine-readable JSON (with 'status')
              --force         Overwrite existing config file (with 'init')
          -h, --help          Show this help message
          -v, --version       Print version
        """
    }

    @discardableResult
    public static func execute(
        action: CLIAction,
        runner: any CommandRunning = SystemCommandRunner(),
        system: SystemEnvironment = .current(),
        writeOut: (String) -> Void = { print($0) },
        writeErr: (String) -> Void = { fputs($0 + "\n", stderr) },
        postNotification: Bool = true
    ) -> Int32 {
        switch action {
        case .help:
            writeOut(usageText())
            return 0
        case .version:
            writeOut("monitor-switcher \(AppInfo.version)")
            return 0
        case .error(let message):
            writeErr("monitor-switcher: error: \(message)")
            return 1
        case .launchMenuBar:
            writeErr("monitor-switcher: error: menu bar mode must be launched via the application entrypoint.")
            return 1
        case .initConfig(let configPath, let force):
            let url = Config.defaultURL(
                explicitPath: configPath,
                environment: system.environment,
                homeDirectory: system.homeDirectory
            )
            do {
                try MonitorSwitcherService.initConfig(at: url, force: force)
                writeOut("Created config at \(url.path)")
                writeOut("Next: run 'monitor-switcher detect' and edit \(url.path).")
                return 0
            } catch {
                writeErr("monitor-switcher: error: \(error.localizedDescription)")
                return 1
            }

        case .toggle(let configPath, let dryRun):
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                let outcome = try service.toggle(dryRun: dryRun)
                emitOutcome(outcome, dryRun: dryRun, postNotification: postNotification, writeOut: writeOut, writeErr: writeErr)
                return 0
            }

        case .external(let configPath, let dryRun):
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                let outcome = try service.switchToExternal(dryRun: dryRun)
                emitOutcome(outcome, dryRun: dryRun, postNotification: postNotification, writeOut: writeOut, writeErr: writeErr)
                return 0
            }

        case .mac(let configPath, let dryRun):
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                let outcome = try service.switchToMac(dryRun: dryRun)
                emitOutcome(outcome, dryRun: dryRun, postNotification: postNotification, writeOut: writeOut, writeErr: writeErr)
                return 0
            }

        case .status(let configPath, let json):
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                let status = try service.status()
                if json {
                    writeOut(try status.jsonString())
                } else {
                    writeOut(status.plainDescription)
                }
                return 0
            }

        case .detect(let configPath):
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                writeOut(service.detect())
                return 0
            }

        case .doctor(let configPath):
            let url = Config.defaultURL(
                explicitPath: configPath,
                environment: system.environment,
                homeDirectory: system.homeDirectory
            )
            let exists = FileManager.default.fileExists(atPath: url.path)
            return runService(
                configPath: configPath,
                runner: runner,
                system: system,
                writeErr: writeErr
            ) { service in
                let report = service.doctor(configFileExists: exists)
                writeOut(report.formattedText)
                return report.isHealthy ? 0 : 1
            }
        }
    }

    private static func runService(
        configPath: String?,
        runner: any CommandRunning,
        system: SystemEnvironment,
        writeErr: (String) -> Void,
        body: (MonitorSwitcherService) throws -> Int32
    ) -> Int32 {
        let url = Config.defaultURL(
            explicitPath: configPath,
            environment: system.environment,
            homeDirectory: system.homeDirectory
        )
        do {
            let config = try Config.load(from: url)
            let service = MonitorSwitcherService(config: config, configURL: url, runner: runner, system: system)
            return try body(service)
        } catch {
            writeErr("monitor-switcher: error: \(error.localizedDescription)")
            return 1
        }
    }

    private static func emitOutcome(
        _ outcome: SwitchOutcome,
        dryRun: Bool,
        postNotification: Bool,
        writeOut: (String) -> Void,
        writeErr: (String) -> Void
    ) {
        for warning in outcome.warnings {
            writeErr("monitor-switcher: warning: \(warning)")
        }
        for line in outcome.dryRunLines {
            writeOut(line)
        }
        writeOut(outcome.message)
        if !dryRun && postNotification {
            DistributedNotificationCenter.default().post(name: didSwitchNotification, object: nil)
        }
    }
}
