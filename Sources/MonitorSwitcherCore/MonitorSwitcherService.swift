import Foundation

public struct MonitorSwitcherService: Sendable {
    public let config: Config
    public let configURL: URL
    public let runner: any CommandRunning
    public let system: SystemEnvironment

    public init(
        config: Config,
        configURL: URL,
        runner: any CommandRunning = SystemCommandRunner(),
        system: SystemEnvironment = .current()
    ) {
        self.config = config
        self.configURL = configURL
        self.runner = runner
        self.system = system
    }

    // MARK: - Tool Discovery

    public func resolveTools() -> ToolPaths {
        ToolPaths(
            m1ddc: findBinary(configured: config.m1ddcBin, name: "m1ddc"),
            displayplacer: findBinary(configured: config.displayplacerBin, name: "displayplacer"),
            switchAudio: findBinary(configured: config.switchAudioBin, name: "SwitchAudioSource")
        )
    }

    private func findBinary(configured: String, name: String) -> String? {
        if !configured.isEmpty {
            let expanded = Config.expandTilde(configured, homeDirectory: system.homeDirectory)
            return runner.isExecutable(atPath: expanded) ? expanded : nil
        }

        var searchDirs: [String] = []
        if let pathEnv = system.environment["PATH"], !pathEnv.isEmpty {
            searchDirs.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
        }
        for fallbackDir in ["/opt/homebrew/bin", "/usr/local/bin"] where !searchDirs.contains(fallbackDir) {
            searchDirs.append(fallbackDir)
        }

        for dir in searchDirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name).path
            if runner.isExecutable(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func requireM1DDC(_ tools: ToolPaths) throws -> String {
        guard let bin = tools.m1ddc else {
            throw SwitcherError.missingTool(
                name: "m1ddc",
                installHint: "brew install m1ddc (Apple Silicon Macs only)"
            )
        }
        return bin
    }

    private func requireDisplayPlacer(_ tools: ToolPaths) throws -> String {
        guard let bin = tools.displayplacer else {
            throw SwitcherError.missingTool(
                name: "displayplacer",
                installHint: "brew install displayplacer"
            )
        }
        return bin
    }

    // MARK: - Display Resolution

    /// Parses lines of the form `[1] PG27UQR (11111111-2222-3333-4444-555555555555)`.
    public static func parseDisplayList(_ output: String) -> [ConnectedDisplay] {
        var result: [ConnectedDisplay] = []
        let pattern = /^\[([0-9]+)\]\s+(.+?)\s+\(([A-Fa-f0-9-]+)\)$/
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = try? pattern.wholeMatch(in: line),
                  let index = Int(match.output.1)
            else {
                continue
            }
            result.append(
                ConnectedDisplay(
                    index: index,
                    name: String(match.output.2),
                    uuid: String(match.output.3)
                )
            )
        }
        return result
    }

    /// Priority: exact name match -> case-insensitive substring match -> fallback UUID.
    public static func resolveDisplayUUID(
        name: String,
        fallback: String,
        displays: [ConnectedDisplay]
    ) -> String? {
        if name.isEmpty {
            return fallback.isEmpty ? nil : fallback
        }
        if let exact = displays.first(where: { $0.name == name }) {
            return exact.uuid
        }
        if let partial = displays.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
            return partial.uuid
        }
        return fallback.isEmpty ? nil : fallback
    }

    private func listDisplays(m1ddc: String) -> [ConnectedDisplay] {
        guard let res = try? runner.run(executable: m1ddc, arguments: ["display", "list"], environment: system.environment),
              res.exitCode == 0
        else {
            return []
        }
        return Self.parseDisplayList(res.stdout)
    }

    private func resolveDisplays(m1ddc: String) throws -> (primary: String, secondary: String?) {
        let displays = listDisplays(m1ddc: m1ddc)
        guard let primary = Self.resolveDisplayUUID(
            name: config.primaryDisplayName,
            fallback: config.primaryDisplayUUID,
            displays: displays
        ) else {
            throw SwitcherError.displayNotFound(configPath: configURL.path)
        }
        let secondary = Self.resolveDisplayUUID(
            name: config.secondaryDisplayName,
            fallback: config.secondaryDisplayUUID,
            displays: displays
        )
        return (primary, secondary)
    }

    // MARK: - Low-Level Helpers

    private func waitForDisplay(uuid: String, displayplacer: String?, dryRun: Bool) -> Bool {
        guard !dryRun, let dp = displayplacer else { return true }
        for _ in 0..<config.displayWaitAttempts {
            if let res = try? runner.run(executable: dp, arguments: ["list"], environment: system.environment),
               res.stdout.contains(uuid)
            {
                return true
            }
            runner.sleep(seconds: 0.3)
        }
        return false
    }

    private func switchAudio(
        to device: String,
        tools: ToolPaths,
        dryRun: Bool,
        dryRunLines: inout [String],
        warnings: inout [String]
    ) {
        guard !device.isEmpty else { return }
        guard let switchAudio = tools.switchAudio else {
            warnings.append(
                "SwitchAudioSource not found; skipping audio switch to '\(device)' (install: brew install switchaudio-osx)."
            )
            return
        }
        if dryRun {
            dryRunLines.append(Self.formatDryRun(executable: switchAudio, arguments: ["-t", "output", "-s", device]))
            return
        }
        for _ in 0..<config.audioWaitAttempts {
            if let listRes = try? runner.run(
                executable: switchAudio,
                arguments: ["-a", "-t", "output"],
                environment: system.environment
            ) {
                let devices = listRes.stdout
                    .split(whereSeparator: \.isNewline)
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                if devices.contains(device) {
                    _ = try? runner.run(
                        executable: switchAudio,
                        arguments: ["-t", "output", "-s", device],
                        environment: system.environment
                    )
                    return
                }
            }
            runner.sleep(seconds: 0.3)
        }
        warnings.append("Audio output '\(device)' did not appear in time; skipping.")
    }

    private func currentInputCode(m1ddc: String, displayUUID: String) -> String {
        guard let res = try? runner.run(
            executable: m1ddc,
            arguments: ["display", displayUUID, "get", "input"],
            environment: system.environment
        ) else {
            return "unknown"
        }
        let trimmed = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode == 0 && !trimmed.isEmpty {
            return trimmed
        }
        return "unknown"
    }

    private func runChecked(
        executable: String,
        arguments: [String],
        dryRun: Bool,
        dryRunLines: inout [String]
    ) throws {
        if dryRun {
            dryRunLines.append(Self.formatDryRun(executable: executable, arguments: arguments))
            return
        }
        let res = try runner.run(executable: executable, arguments: arguments, environment: system.environment)
        if res.exitCode != 0 {
            let detail = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? res.stdout
                : res.stderr
            throw SwitcherError.commandFailed(
                command: URL(fileURLWithPath: executable).lastPathComponent,
                exitCode: res.exitCode,
                stderr: detail
            )
        }
    }

    public static func formatDryRun(executable: String, arguments: [String]) -> String {
        let formattedArgs = arguments.map { arg -> String in
            if arg.contains(where: { $0.isWhitespace }) {
                return "\"\(arg)\""
            }
            return arg
        }
        return ([ "[dry-run]", executable ] + formattedArgs).joined(separator: " ")
    }

    // MARK: - Public Operations

    public func status() throws -> SwitchStatus {
        let tools = resolveTools()
        let m1ddc = try requireM1DDC(tools)
        let (primaryID, _) = try resolveDisplays(m1ddc: m1ddc)

        let cur = currentInputCode(m1ddc: m1ddc, displayUUID: primaryID)
        let mode: DisplayMode
        if cur == config.externalInput {
            mode = .external
        } else if cur == config.macInput {
            mode = .mac
        } else {
            mode = .unknown
        }

        let displayName = config.primaryDisplayName.isEmpty ? primaryID : config.primaryDisplayName
        return SwitchStatus(mode: mode, input: cur, display: displayName, uuid: primaryID)
    }

    public func switchToExternal(dryRun: Bool = false) throws -> SwitchOutcome {
        let tools = resolveTools()
        let m1ddc = try requireM1DDC(tools)
        let (primaryID, secondaryID) = try resolveDisplays(m1ddc: m1ddc)

        var dryRunLines: [String] = []
        var warnings: [String] = []

        switchAudio(
            to: config.externalAudio,
            tools: tools,
            dryRun: dryRun,
            dryRunLines: &dryRunLines,
            warnings: &warnings
        )

        if let secondary = secondaryID, config.externalMirror {
            let dp = try requireDisplayPlacer(tools)
            _ = waitForDisplay(uuid: primaryID, displayplacer: dp, dryRun: dryRun)
            var mirrorSpec = "id:\(secondary)+\(primaryID)"
            if !config.externalMirrorMode.isEmpty {
                mirrorSpec += " \(config.externalMirrorMode)"
            }
            try runChecked(executable: dp, arguments: [mirrorSpec], dryRun: dryRun, dryRunLines: &dryRunLines)
        }

        try runChecked(
            executable: m1ddc,
            arguments: ["display", primaryID, "set", "input", config.externalInput],
            dryRun: dryRun,
            dryRunLines: &dryRunLines
        )

        let dispLabel = config.primaryDisplayName.isEmpty ? primaryID : config.primaryDisplayName
        let message: String
        if !config.externalAudio.isEmpty && tools.switchAudio != nil {
            message = "Switched \(dispLabel) -> External (input=\(config.externalInput)); audio -> \(config.externalAudio)."
        } else {
            message = "Switched \(dispLabel) -> External (input=\(config.externalInput))."
        }

        return SwitchOutcome(
            targetMode: .external,
            message: message,
            dryRunLines: dryRunLines,
            warnings: warnings
        )
    }

    public func switchToMac(dryRun: Bool = false) throws -> SwitchOutcome {
        let tools = resolveTools()
        let m1ddc = try requireM1DDC(tools)
        let (primaryID, secondaryID) = try resolveDisplays(m1ddc: m1ddc)

        var dryRunLines: [String] = []
        var warnings: [String] = []

        try runChecked(
            executable: m1ddc,
            arguments: ["display", primaryID, "set", "input", config.macInput],
            dryRun: dryRun,
            dryRunLines: &dryRunLines
        )

        if !config.macPrimaryMode.isEmpty {
            let dp = try requireDisplayPlacer(tools)
            if !dryRun && config.reconnectDelay > 0 {
                runner.sleep(seconds: config.reconnectDelay)
            }
            _ = waitForDisplay(uuid: primaryID, displayplacer: dp, dryRun: dryRun)

            var dpArgs = ["id:\(primaryID) \(config.macPrimaryMode)"]
            if let secondary = secondaryID, !config.macSecondaryMode.isEmpty {
                dpArgs.append("id:\(secondary) \(config.macSecondaryMode)")
            }

            if dryRun {
                dryRunLines.append(Self.formatDryRun(executable: dp, arguments: dpArgs))
            } else {
                var succeeded = false
                var lastResult: CommandResult?
                for attempt in 0..<config.layoutRetries {
                    let res = try runner.run(executable: dp, arguments: dpArgs, environment: system.environment)
                    lastResult = res
                    if res.exitCode == 0 {
                        succeeded = true
                        break
                    }
                    if attempt + 1 < config.layoutRetries {
                        runner.sleep(seconds: 0.6)
                    }
                }
                if !succeeded {
                    let code = lastResult?.exitCode ?? 1
                    let detail = (lastResult?.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                        ? (lastResult?.stdout ?? "")
                        : (lastResult?.stderr ?? "")
                    throw SwitcherError.commandFailed(command: "displayplacer", exitCode: code, stderr: detail)
                }
            }
        }

        switchAudio(
            to: config.macAudio,
            tools: tools,
            dryRun: dryRun,
            dryRunLines: &dryRunLines,
            warnings: &warnings
        )

        let dispLabel = config.primaryDisplayName.isEmpty ? primaryID : config.primaryDisplayName
        let message: String
        if !config.macAudio.isEmpty && tools.switchAudio != nil {
            message = "Switched \(dispLabel) -> Mac (input=\(config.macInput)); audio -> \(config.macAudio)."
        } else {
            message = "Switched \(dispLabel) -> Mac (input=\(config.macInput))."
        }

        return SwitchOutcome(
            targetMode: .mac,
            message: message,
            dryRunLines: dryRunLines,
            warnings: warnings
        )
    }

    public func toggle(dryRun: Bool = false) throws -> SwitchOutcome {
        let tools = resolveTools()
        let m1ddc = try requireM1DDC(tools)
        let (primaryID, _) = try resolveDisplays(m1ddc: m1ddc)
        let cur = currentInputCode(m1ddc: m1ddc, displayUUID: primaryID)
        if cur == config.externalInput {
            return try switchToMac(dryRun: dryRun)
        } else {
            return try switchToExternal(dryRun: dryRun)
        }
    }

    public func detect() -> String {
        let tools = resolveTools()
        var lines: [String] = []

        lines.append("=== Connected Displays (m1ddc) ===")
        if let m1ddc = tools.m1ddc {
            let listRes = try? runner.run(executable: m1ddc, arguments: ["display", "list"], environment: system.environment)
            let rawList = listRes?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rawList.isEmpty {
                lines.append(rawList)
                lines.append("")
                lines.append("=== Current DDC Input Codes (VCP 0x60) ===")
                let displays = Self.parseDisplayList(rawList)
                for display in displays {
                    let res = try? runner.run(
                        executable: m1ddc,
                        arguments: ["display", display.uuid, "get", "input"],
                        environment: system.environment
                    )
                    let val = res?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let errVal = res?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let isNumeric = !val.isEmpty && val.allSatisfy(\.isNumber)
                    if res?.exitCode == 0 && isNumeric {
                        lines.append("  \(display.name) (\(display.uuid)): input=\(val)")
                    } else {
                        let reason = !val.isEmpty ? val : (!errVal.isEmpty ? errVal : "no DDC reply")
                        lines.append("  \(display.name) (\(display.uuid)): unsupported (\(reason))")
                    }
                }
            } else {
                lines.append("  (no DDC displays detected)")
            }
        } else {
            lines.append("  m1ddc not installed (brew install m1ddc)")
        }

        lines.append("")
        lines.append("=== Current Display Layout (displayplacer) ===")
        if let dp = tools.displayplacer {
            let dpRes = try? runner.run(executable: dp, arguments: ["list"], environment: system.environment)
            let dpLines = (dpRes?.stdout ?? "")
                .split(whereSeparator: \.isNewline)
                .map(String.init)
                .filter { $0.hasPrefix("displayplacer ") }
            if !dpLines.isEmpty {
                for l in dpLines {
                    lines.append("  \(l)")
                }
            } else {
                lines.append("  (could not extract current displayplacer command)")
            }
        } else {
            lines.append("  displayplacer not installed (brew install displayplacer)")
        }

        lines.append("")
        lines.append("=== Audio Output Devices (SwitchAudioSource) ===")
        if let sa = tools.switchAudio {
            let saRes = try? runner.run(executable: sa, arguments: ["-a", "-t", "output"], environment: system.environment)
            let devices = (saRes?.stdout ?? "")
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !devices.isEmpty {
                for dev in devices {
                    lines.append("  \(dev)")
                }
            } else {
                lines.append("  (no audio output devices detected)")
            }
        } else {
            lines.append("  SwitchAudioSource not installed (optional: brew install switchaudio-osx)")
        }

        return lines.joined(separator: "\n")
    }

    public func doctor(configFileExists: Bool) -> DoctorReport {
        let tools = resolveTools()
        var checks: [DoctorCheck] = []

        if system.architecture == "arm64" {
            checks.append(.init(severity: .ok, message: "Architecture: Apple Silicon (\(system.architecture))"))
        } else {
            checks.append(.init(severity: .fail, message: "Architecture: \(system.architecture) (m1ddc requires Apple Silicon arm64)"))
        }
        checks.append(.init(severity: .info, message: "macOS version: \(system.macOSVersion)"))

        if let m1ddc = tools.m1ddc {
            checks.append(.init(severity: .ok, message: "m1ddc: \(m1ddc)"))
        } else {
            checks.append(.init(severity: .fail, message: "m1ddc: not found (brew install m1ddc)"))
        }

        if let dp = tools.displayplacer {
            checks.append(.init(severity: .ok, message: "displayplacer: \(dp)"))
        } else {
            checks.append(.init(severity: .warn, message: "displayplacer: not found (required for dual-monitor mirroring/layout restore: brew install displayplacer)"))
        }

        if let sa = tools.switchAudio {
            checks.append(.init(severity: .ok, message: "SwitchAudioSource: \(sa)"))
        } else {
            checks.append(.init(severity: .info, message: "SwitchAudioSource: not found (optional, for audio switching: brew install switchaudio-osx)"))
        }

        if configFileExists {
            checks.append(.init(severity: .ok, message: "Config file: \(configURL.path)"))
        } else {
            checks.append(.init(severity: .fail, message: "Config file: missing (\(configURL.path)) — run 'monitor-switcher init'"))
        }

        if let m1ddc = tools.m1ddc, configFileExists {
            let displays = listDisplays(m1ddc: m1ddc)
            let primaryID = Self.resolveDisplayUUID(
                name: config.primaryDisplayName,
                fallback: config.primaryDisplayUUID,
                displays: displays
            )
            let secondaryID = Self.resolveDisplayUUID(
                name: config.secondaryDisplayName,
                fallback: config.secondaryDisplayUUID,
                displays: displays
            )

            if let primaryID {
                let cur = currentInputCode(m1ddc: m1ddc, displayUUID: primaryID)
                let label = config.primaryDisplayName.isEmpty ? "<uuid>" : config.primaryDisplayName
                checks.append(.init(severity: .ok, message: "Primary display: \(label) -> \(primaryID) (current DDC input=\(cur))"))
            } else {
                checks.append(.init(severity: .fail, message: "Primary display: could not resolve '\(config.primaryDisplayName)'"))
            }

            if !config.secondaryDisplayName.isEmpty || !config.secondaryDisplayUUID.isEmpty {
                if let secondaryID {
                    let label = config.secondaryDisplayName.isEmpty ? "<uuid>" : config.secondaryDisplayName
                    checks.append(.init(severity: .ok, message: "Secondary display: \(label) -> \(secondaryID)"))
                } else {
                    checks.append(.init(severity: .warn, message: "Secondary display: could not resolve '\(config.secondaryDisplayName)'"))
                }
            } else {
                checks.append(.init(severity: .info, message: "Secondary display: not configured (single-monitor mode)"))
            }
        }

        return DoctorReport(version: AppInfo.version, checks: checks)
    }

    @discardableResult
    public static func initConfig(at url: URL, force: Bool = false) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) && !force {
            throw SwitcherError.configAlreadyExists(path: url.path)
        }
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try (Config.exampleTemplate + "\n").write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw SwitcherError.ioError("Failed to write config at \(url.path): \(error.localizedDescription)")
        }
        return url
    }
}
