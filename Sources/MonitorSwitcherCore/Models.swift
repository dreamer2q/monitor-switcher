import Foundation

public enum AppInfo {
    public static let version = "1.0.0"
    public static let bundleIdentifier = "com.monitorswitcher.app"
}

public enum DisplayMode: String, Sendable, Equatable, Codable {
    case external
    case mac
    case unknown
}

public struct ConnectedDisplay: Sendable, Equatable {
    public let index: Int
    public let name: String
    public let uuid: String

    public init(index: Int, name: String, uuid: String) {
        self.index = index
        self.name = name
        self.uuid = uuid
    }
}

public struct ToolPaths: Sendable, Equatable {
    public let m1ddc: String?
    public let displayplacer: String?
    public let switchAudio: String?

    public init(m1ddc: String?, displayplacer: String?, switchAudio: String?) {
        self.m1ddc = m1ddc
        self.displayplacer = displayplacer
        self.switchAudio = switchAudio
    }
}

public struct SwitchStatus: Sendable, Equatable, Codable {
    public let mode: DisplayMode
    public let input: String
    public let display: String
    public let uuid: String

    public init(mode: DisplayMode, input: String, display: String, uuid: String) {
        self.mode = mode
        self.input = input
        self.display = display
        self.uuid = uuid
    }

    public var plainDescription: String {
        switch mode {
        case .external:
            return "External (input=\(input))"
        case .mac:
            return "Mac (input=\(input))"
        case .unknown:
            return "Unknown (input=\(input))"
        }
    }

    public func jsonString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard let text = String(data: data, encoding: .utf8) else {
            throw SwitcherError.ioError("Failed to encode status as UTF-8 JSON.")
        }
        return text
    }
}

public struct SwitchOutcome: Sendable, Equatable {
    public let targetMode: DisplayMode
    public let message: String
    public let dryRunLines: [String]
    public let warnings: [String]

    public init(
        targetMode: DisplayMode,
        message: String,
        dryRunLines: [String] = [],
        warnings: [String] = []
    ) {
        self.targetMode = targetMode
        self.message = message
        self.dryRunLines = dryRunLines
        self.warnings = warnings
    }
}

public struct DoctorCheck: Sendable, Equatable {
    public enum Severity: String, Sendable, Equatable {
        case ok = "OK"
        case info = "INFO"
        case warn = "WARN"
        case fail = "FAIL"
    }

    public let severity: Severity
    public let message: String

    public init(severity: Severity, message: String) {
        self.severity = severity
        self.message = message
    }

    public var formattedLine: String {
        let tag = "[\(severity.rawValue)]"
        let padded = tag.padding(toLength: 6, withPad: " ", startingAt: 0)
        return "\(padded) \(message)"
    }
}

public struct DoctorReport: Sendable, Equatable {
    public let version: String
    public let checks: [DoctorCheck]

    public init(version: String, checks: [DoctorCheck]) {
        self.version = version
        self.checks = checks
    }

    public var failureCount: Int {
        checks.filter { $0.severity == .fail }.count
    }

    public var isHealthy: Bool {
        failureCount == 0
    }

    public var formattedText: String {
        var lines: [String] = ["=== monitor-switcher doctor (v\(version)) ==="]
        lines.append(contentsOf: checks.map(\.formattedLine))
        lines.append("")
        if failureCount > 0 {
            lines.append("Doctor found \(failureCount) issue(s).")
        } else {
            lines.append("All required checks passed.")
        }
        return lines.joined(separator: "\n")
    }
}

public struct SystemEnvironment: Sendable, Equatable {
    public let architecture: String
    public let macOSVersion: String
    public let environment: [String: String]
    public let homeDirectory: URL

    public init(
        architecture: String,
        macOSVersion: String,
        environment: [String: String],
        homeDirectory: URL
    ) {
        self.architecture = architecture
        self.macOSVersion = macOSVersion
        self.environment = environment
        self.homeDirectory = homeDirectory
    }

    public static func current() -> SystemEnvironment {
        var sysinfo = utsname()
        uname(&sysinfo)
        let arch = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(cString: $0)
            }
        }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        return SystemEnvironment(
            architecture: arch,
            macOSVersion: version,
            environment: ProcessInfo.processInfo.environment,
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        )
    }
}

public enum SwitcherError: Error, LocalizedError, Equatable, Sendable {
    case invalidConfig(String)
    case missingTool(name: String, installHint: String)
    case displayNotFound(configPath: String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case configAlreadyExists(path: String)
    case ioError(String)
    case usageError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfig(let detail):
            return detail
        case .missingTool(let name, let hint):
            return "\(name) not found. Install with: \(hint)"
        case .displayNotFound(let configPath):
            return "Could not resolve primary display. Set PRIMARY_DISPLAY_NAME or PRIMARY_DISPLAY_UUID in \(configPath) (run 'monitor-switcher detect' to list displays)."
        case .commandFailed(let command, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "\(command) failed with exit code \(exitCode)."
            }
            return "\(command) failed (exit \(exitCode)): \(trimmed)"
        case .configAlreadyExists(let path):
            return "Config file already exists at \(path) (pass --force to overwrite)."
        case .ioError(let detail):
            return detail
        case .usageError(let detail):
            return detail
        }
    }
}
