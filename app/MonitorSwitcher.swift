import AppKit
import Foundation

enum DisplayMode: Equatable {
    case external
    case mac
    case unknown
}

struct AppConfig {
    var externalLabel: String = "External (HDMI-1)"
    var macLabel: String = "Mac Mode"
    var externalIcon: String = "gamecontroller.fill"
    var macIcon: String = "display.2"
    var cliPath: String = ""

    static func defaultConfigURL() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let explicit = env["MONITOR_SWITCHER_CONFIG"], !explicit.isEmpty {
            return URL(fileURLWithPath: (explicit as NSString).expandingTildeInPath)
        }
        if let xdg = env["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: (xdg as NSString).expandingTildeInPath)
                .appendingPathComponent("monitor-switcher/config")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/monitor-switcher/config")
    }

    static func load(from url: URL = defaultConfigURL()) -> AppConfig {
        var config = AppConfig()
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return config
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let eqIndex = line.firstIndex(of: "=") else { continue }

            let key = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            var val = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)

            if val.hasPrefix("\""), let endQuote = val.dropFirst().firstIndex(of: "\"") {
                val = String(val[val.index(after: val.startIndex)..<endQuote])
            } else if val.hasPrefix("'"), let endQuote = val.dropFirst().firstIndex(of: "'") {
                val = String(val[val.index(after: val.startIndex)..<endQuote])
            } else if let commentIdx = val.firstIndex(of: "#") {
                val = String(val[..<commentIdx]).trimmingCharacters(in: .whitespaces)
            }

            switch key {
            case "EXTERNAL_LABEL" where !val.isEmpty:
                config.externalLabel = val
            case "MAC_LABEL" where !val.isEmpty:
                config.macLabel = val
            case "EXTERNAL_ICON" where !val.isEmpty:
                config.externalIcon = val
            case "MAC_ICON" where !val.isEmpty:
                config.macIcon = val
            case "CLI_PATH" where !val.isEmpty:
                config.cliPath = (val as NSString).expandingTildeInPath
            default:
                break
            }
        }
        return config
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private let externalItem = NSMenuItem(title: "External (HDMI-1)", action: #selector(switchToExternal), keyEquivalent: "")
    private let macItem = NSMenuItem(title: "Mac Mode", action: #selector(switchToMac), keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Toggle Input", action: #selector(toggleMode), keyEquivalent: "")
    private let refreshItem = NSMenuItem(title: "Refresh Status", action: #selector(refreshClicked), keyEquivalent: "")
    private let configItem = NSMenuItem(title: "Open Config…", action: #selector(openConfig), keyEquivalent: ",")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Quit Monitor Switcher", action: #selector(quitApp), keyEquivalent: "q")

    private let launchAgentLabel = "com.monitorswitcher.app"
    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private var config = AppConfig.load()
    private var currentMode: DisplayMode = .unknown
    private var isSwitching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Monitor Switcher (Left-click: menu, Right-click / Option-click: instant toggle)"
        }

        setupMenu()
        reloadConfig()
        updateUI()
        refreshStatus()
    }

    private func reloadConfig() {
        config = AppConfig.load()
        externalItem.title = config.externalLabel
        macItem.title = config.macLabel
        externalItem.image = symbol(config.externalIcon, fallback: "gamecontroller")
        macItem.image = symbol(config.macIcon, fallback: "display.2")
    }

    private func resolveCLIPath() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []

        if let envCLI = env["MONITOR_SWITCHER_CLI"], !envCLI.isEmpty {
            candidates.append((envCLI as NSString).expandingTildeInPath)
        }
        if !config.cliPath.isEmpty {
            candidates.append(config.cliPath)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/monitor-switcher",
            "/usr/local/bin/monitor-switcher",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/monitor-switcher").path,
            URL(fileURLWithPath: Bundle.main.bundlePath)
                .deletingLastPathComponent()
                .appendingPathComponent("../bin/monitor-switcher")
                .standardized.path
        ])

        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    private func symbol(_ name: String, fallback: String? = nil) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? (fallback.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) })
        let img = base?.withSymbolConfiguration(config)
        img?.isTemplate = true
        return img
    }

    private func barSymbol(_ name: String, fallback: String = "display.2") -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: "Monitor Switcher")
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: "Monitor Switcher")
        let img = base?.withSymbolConfiguration(config)
        img?.isTemplate = true
        return img
    }

    private func setupMenu() {
        menu.delegate = self

        externalItem.target = self
        macItem.target = self

        toggleItem.target = self
        toggleItem.image = symbol("arrow.left.arrow.right")

        refreshItem.target = self
        refreshItem.image = symbol("arrow.clockwise")

        configItem.target = self
        configItem.image = symbol("gearshape")

        loginItem.target = self
        loginItem.image = symbol("power")

        quitItem.target = self
        quitItem.image = symbol("xmark.square")

        menu.addItem(externalItem)
        menu.addItem(macItem)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(refreshItem)
        menu.addItem(configItem)
        menu.addItem(.separator())
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            openMenu()
            return
        }
        let isRightClick = event.type == .rightMouseUp
        let isOptionClick = event.modifierFlags.contains(.option)
        if isRightClick || isOptionClick {
            toggleMode()
        } else {
            openMenu()
        }
    }

    private func openMenu() {
        reloadConfig()
        updateUI()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        reloadConfig()
        updateUI()
        refreshStatus()
    }

    private func updateUI() {
        if let button = statusItem.button {
            if isSwitching {
                button.image = barSymbol("arrow.triangle.2.circlepath")
            } else {
                switch currentMode {
                case .external:
                    button.image = barSymbol(config.externalIcon, fallback: "gamecontroller.fill")
                case .mac:
                    button.image = barSymbol(config.macIcon, fallback: "display.2")
                case .unknown:
                    button.image = barSymbol("display.trianglebadge.exclamationmark", fallback: "display")
                }
            }
        }

        externalItem.state = (currentMode == .external) ? .on : .off
        macItem.state = (currentMode == .mac) ? .on : .off
        externalItem.isEnabled = !isSwitching
        macItem.isEnabled = !isSwitching
        toggleItem.isEnabled = !isSwitching
        loginItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
    }

    private func runCLI(_ args: [String], completion: @escaping @MainActor (Int32, String) -> Void) {
        guard let cli = resolveCLIPath() else {
            completion(-1, "monitor-switcher CLI not found. Install it with 'make install-cli' (expected at /opt/homebrew/bin/monitor-switcher).")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cli)
            process.arguments = args

            var env = ProcessInfo.processInfo.environment
            let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            if let existing = env["PATH"], !existing.isEmpty {
                env["PATH"] = "\(defaultPath):\(existing)"
            } else {
                env["PATH"] = defaultPath
            }
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let status = process.terminationStatus
                Task { @MainActor in
                    completion(status, output)
                }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in
                    completion(-1, message)
                }
            }
        }
    }

    private func refreshStatus() {
        runCLI(["status"]) { [weak self] code, output in
            guard let self = self else { return }
            if code == 0 {
                if output.hasPrefix("External") || output.hasPrefix("PS5") {
                    self.currentMode = .external
                } else if output.hasPrefix("Mac") {
                    self.currentMode = .mac
                } else {
                    self.currentMode = .unknown
                }
            } else {
                self.currentMode = .unknown
            }
            self.updateUI()
        }
    }

    private func performSwitch(_ arg: String, targetMode: DisplayMode?) {
        guard !isSwitching else { return }
        isSwitching = true
        updateUI()

        runCLI([arg]) { [weak self] code, output in
            guard let self = self else { return }
            self.isSwitching = false
            if code == 0 {
                if let targetMode = targetMode {
                    self.currentMode = targetMode
                } else if output.contains("-> External") || output.contains("-> PS5") {
                    self.currentMode = .external
                } else if output.contains("-> Mac") {
                    self.currentMode = .mac
                }
                self.updateUI()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.refreshStatus()
                }
            } else {
                self.updateUI()
                let alert = NSAlert()
                alert.messageText = "Monitor Switcher Failed"
                alert.informativeText = output.isEmpty ? "Exit code \(code)" : output
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    @objc private func switchToExternal() {
        performSwitch("external", targetMode: .external)
    }

    @objc private func switchToMac() {
        performSwitch("mac", targetMode: .mac)
    }

    @objc private func toggleMode() {
        performSwitch("toggle", targetMode: nil)
    }

    @objc private func refreshClicked() {
        reloadConfig()
        refreshStatus()
    }

    @objc private func openConfig() {
        let url = AppConfig.defaultConfigURL()
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
            return
        }
        runCLI(["init"]) { _, _ in
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.open(url.deletingLastPathComponent())
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentURL.path) {
            try? fm.removeItem(at: launchAgentURL)
        } else {
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let appExecutable = Bundle.main.executablePath ?? "/Applications/MonitorSwitcher.app/Contents/MacOS/MonitorSwitcher"
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [appExecutable],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL)
            }
        }
        updateUI()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
