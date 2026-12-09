import Foundation

public struct Config: Sendable, Equatable {
    public var primaryDisplayName: String = ""
    public var primaryDisplayUUID: String = ""
    public var secondaryDisplayName: String = ""
    public var secondaryDisplayUUID: String = ""

    public var externalInput: String = "17"
    public var macInput: String = "18"

    public var externalMirror: Bool = true
    public var externalMirrorMode: String = ""
    public var macPrimaryMode: String = ""
    public var macSecondaryMode: String = ""

    public var externalAudio: String = ""
    public var macAudio: String = ""

    public var reconnectDelay: Double = 1.2
    public var displayWaitAttempts: Int = 20
    public var audioWaitAttempts: Int = 12
    public var layoutRetries: Int = 3

    public var externalLabel: String = "External (HDMI-1)"
    public var macLabel: String = "Mac Mode"
    public var externalIcon: String = "gamecontroller.fill"
    public var macIcon: String = "display.2"

    public var m1ddcBin: String = ""
    public var displayplacerBin: String = ""
    public var switchAudioBin: String = ""

    public init() {}

    public static func defaultURL(
        explicitPath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let explicit = explicitPath, !explicit.isEmpty {
            return URL(fileURLWithPath: expandTilde(explicit, homeDirectory: homeDirectory))
        }
        if let envPath = environment["MONITOR_SWITCHER_CONFIG"], !envPath.isEmpty {
            return URL(fileURLWithPath: expandTilde(envPath, homeDirectory: homeDirectory))
        }
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: expandTilde(xdg, homeDirectory: homeDirectory))
                .appendingPathComponent("monitor-switcher/config")
        }
        return homeDirectory.appendingPathComponent(".config/monitor-switcher/config")
    }

    public static func expandTilde(_ path: String, homeDirectory: URL) -> String {
        if path == "~" {
            return homeDirectory.path
        }
        if path.hasPrefix("~/") {
            return homeDirectory.appendingPathComponent(String(path.dropFirst(2))).path
        }
        return path
    }

    public static func load(from url: URL) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Config()
        }
        let content: String
        do {
            content = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw SwitcherError.ioError("Could not read config at \(url.path): \(error.localizedDescription)")
        }
        return try parse(content)
    }

    /// Safely parses `KEY="value"` configuration files without executing shell syntax.
    public static func parse(_ content: String) throws -> Config {
        var config = Config()

        for rawLine in content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            guard let eqIndex = line.firstIndex(of: "=") else {
                continue
            }

            let key = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            let value = parseValue(rawValue)

            switch key {
            case "PRIMARY_DISPLAY_NAME":
                config.primaryDisplayName = value
            case "PRIMARY_DISPLAY_UUID":
                config.primaryDisplayUUID = value
            case "SECONDARY_DISPLAY_NAME":
                config.secondaryDisplayName = value
            case "SECONDARY_DISPLAY_UUID":
                config.secondaryDisplayUUID = value
            case "EXTERNAL_INPUT":
                if !value.isEmpty { config.externalInput = value }
            case "MAC_INPUT":
                if !value.isEmpty { config.macInput = value }
            case "EXTERNAL_MIRROR":
                config.externalMirror = try parseBool(value, key: key)
            case "EXTERNAL_MIRROR_MODE":
                config.externalMirrorMode = value
            case "MAC_PRIMARY_MODE":
                config.macPrimaryMode = value
            case "MAC_SECONDARY_MODE":
                config.macSecondaryMode = value
            case "EXTERNAL_AUDIO":
                config.externalAudio = value
            case "MAC_AUDIO":
                config.macAudio = value
            case "RECONNECT_DELAY":
                guard let num = Double(value), num >= 0, num.isFinite else {
                    throw SwitcherError.invalidConfig("RECONNECT_DELAY must be a non-negative number (got '\(value)').")
                }
                config.reconnectDelay = num
            case "DISPLAY_WAIT_ATTEMPTS":
                guard let num = Int(value), num > 0 else {
                    throw SwitcherError.invalidConfig("DISPLAY_WAIT_ATTEMPTS must be a positive integer (got '\(value)').")
                }
                config.displayWaitAttempts = num
            case "AUDIO_WAIT_ATTEMPTS":
                guard let num = Int(value), num > 0 else {
                    throw SwitcherError.invalidConfig("AUDIO_WAIT_ATTEMPTS must be a positive integer (got '\(value)').")
                }
                config.audioWaitAttempts = num
            case "LAYOUT_RETRIES":
                guard let num = Int(value), num > 0 else {
                    throw SwitcherError.invalidConfig("LAYOUT_RETRIES must be a positive integer (got '\(value)').")
                }
                config.layoutRetries = num
            case "EXTERNAL_LABEL":
                if !value.isEmpty { config.externalLabel = value }
            case "MAC_LABEL":
                if !value.isEmpty { config.macLabel = value }
            case "EXTERNAL_ICON":
                if !value.isEmpty { config.externalIcon = value }
            case "MAC_ICON":
                if !value.isEmpty { config.macIcon = value }
            case "M1DDC_BIN":
                config.m1ddcBin = value
            case "DISPLAYPLACER_BIN":
                config.displayplacerBin = value
            case "SWITCHAUDIO_BIN":
                config.switchAudioBin = value
            default:
                break
            }
        }

        return config
    }

    private static func parseValue(_ raw: String) -> String {
        if raw.hasPrefix("\"") {
            let rest = raw.dropFirst()
            if let endQuote = rest.firstIndex(of: "\"") {
                return String(rest[..<endQuote])
            }
        } else if raw.hasPrefix("'") {
            let rest = raw.dropFirst()
            if let endQuote = rest.firstIndex(of: "'") {
                return String(rest[..<endQuote])
            }
        }
        if let hashIdx = raw.firstIndex(of: "#") {
            return String(raw[..<hashIdx]).trimmingCharacters(in: .whitespaces)
        }
        return raw.trimmingCharacters(in: .whitespaces)
    }

    private static func parseBool(_ raw: String, key: String) throws -> Bool {
        switch raw.lowercased() {
        case "true", "1", "yes":
            return true
        case "false", "0", "no":
            return false
        default:
            throw SwitcherError.invalidConfig("\(key) must be true or false (got '\(raw)').")
        }
    }

    public static let exampleTemplate: String = """
    # =============================================================================
    # monitor-switcher configuration
    # =============================================================================
    # Copy this file to ~/.config/monitor-switcher/config (or run `monitor-switcher init`).
    # Run `monitor-switcher detect` to discover your display names, DDC inputs,
    # displayplacer modes, and audio output device names.
    #
    # Syntax: KEY="value" (plain key-value pairs; shell execution is NOT performed).

    # --- Shared (Primary) Monitor ---
    # Display name reported by `m1ddc display list` (exact match preferred, then substring).
    PRIMARY_DISPLAY_NAME="PG27UQR"
    # Optional fallback UUID if name matching fails (leave empty if not needed).
    PRIMARY_DISPLAY_UUID=""

    # --- Secondary Monitor (Optional) ---
    # Leave empty for single-monitor setups.
    # In dual-monitor setups, the shared monitor is mirrored onto the secondary monitor
    # when switching to the external input so macOS windows stay accessible.
    SECONDARY_DISPLAY_NAME="U27U2G6R4B"
    SECONDARY_DISPLAY_UUID=""

    # --- DDC/CI Input Source Codes (VCP 0x60) ---
    # Common MCCS standard values (check your monitor with `monitor-switcher detect`):
    #   15 = DisplayPort-1    16 = DisplayPort-2
    #   17 = HDMI-1           18 = HDMI-2
    #   27 = USB-C (varies by manufacturer)
    EXTERNAL_INPUT="17"
    MAC_INPUT="18"

    # --- Display Layouts (displayplacer arguments without `id:...`) ---
    # Dual-monitor external mode: mirror shared display onto secondary display.
    # Set EXTERNAL_MIRROR="false" to skip mirroring when switching to external input.
    EXTERNAL_MIRROR="true"
    EXTERNAL_MIRROR_MODE="res:1920x1080 hz:60 color_depth:8 scaling:on origin:(0,0) degree:0"

    # Mac mode layout restored when switching back to macOS.
    # Leave both empty to skip displayplacer layout restoration.
    MAC_PRIMARY_MODE="res:1920x1080 hz:144 color_depth:8 enabled:true scaling:on origin:(0,0) degree:0"
    MAC_SECONDARY_MODE="res:1920x1080 hz:60 color_depth:8 enabled:true scaling:on origin:(1920,0) degree:0"

    # --- Audio Output Switching (Optional, requires SwitchAudioSource) ---
    # Exact audio output names from `SwitchAudioSource -a -t output`.
    # Leave empty to skip audio switching.
    EXTERNAL_AUDIO="Mac mini Speakers"
    MAC_AUDIO="PG27UQR"

    # --- Timing & Retries ---
    # Seconds to wait after switching DDC back to Mac before calling displayplacer.
    RECONNECT_DELAY="1.2"
    # Max poll attempts (0.3s interval) for display and audio endpoints to appear.
    DISPLAY_WAIT_ATTEMPTS="20"
    AUDIO_WAIT_ATTEMPTS="12"
    # Retry count for displayplacer when restoring the Mac layout.
    LAYOUT_RETRIES="3"

    # --- Menu Bar UI (used by MonitorSwitcher.app) ---
    EXTERNAL_LABEL="PS5 Mode (HDMI-1)"
    MAC_LABEL="Mac Dual-4K (144Hz)"
    # SF Symbol names for the menu bar icon in each mode
    EXTERNAL_ICON="gamecontroller.fill"
    MAC_ICON="display.2"

    # --- Optional Tool Paths (auto-detected if empty) ---
    M1DDC_BIN=""
    DISPLAYPLACER_BIN=""
    SWITCHAUDIO_BIN=""
    """
}
