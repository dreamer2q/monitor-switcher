import AppKit
import Foundation
import MonitorSwitcherCore

@MainActor
enum MenuBarApp {
    static func run(configPath: String?) {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let existingInstances = NSRunningApplication.runningApplications(
            withBundleIdentifier: AppInfo.bundleIdentifier
        ).filter { $0.processIdentifier != currentPID }
        if configPath == nil && !existingInstances.isEmpty {
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = MenuBarAppDelegate(configPathOverride: configPath)
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class MenuBarAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let configPathOverride: String?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private let externalItem = NSMenuItem(title: "External (HDMI-1)", action: #selector(switchToExternal), keyEquivalent: "")
    private let macItem = NSMenuItem(title: "Mac Mode", action: #selector(switchToMac), keyEquivalent: "")
    private let toggleItem = NSMenuItem(title: "Toggle Input", action: #selector(toggleMode), keyEquivalent: "")
    private let refreshItem = NSMenuItem(title: "Refresh Status", action: #selector(refreshClicked), keyEquivalent: "")
    private let configItem = NSMenuItem(title: "Open Config…", action: #selector(openConfig), keyEquivalent: ",")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Quit Monitor Switcher", action: #selector(quitApp), keyEquivalent: "q")

    private let launchAgentLabel = AppInfo.bundleIdentifier
    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private var config = Config()
    private var currentMode: DisplayMode = .unknown
    private var isSwitching = false
    private var distributedObserver: NSObjectProtocol?

    init(configPathOverride: String?) {
        self.configPathOverride = configPathOverride
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        setupMenu()
        reloadConfig()
        updateUI()
        refreshStatus()

        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: CLI.didSwitchNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatus()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let observer = distributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private func configURL() -> URL {
        Config.defaultURL(explicitPath: configPathOverride)
    }

    private func makeService() throws -> MonitorSwitcherService {
        let url = configURL()
        let loaded = try Config.load(from: url)
        self.config = loaded
        applyConfigToMenu()
        return MonitorSwitcherService(config: loaded, configURL: url)
    }

    private func reloadConfig() {
        let url = configURL()
        if let loaded = try? Config.load(from: url) {
            config = loaded
        } else {
            config = Config()
        }
        applyConfigToMenu()
    }

    private func applyConfigToMenu() {
        externalItem.title = config.externalLabel
        macItem.title = config.macLabel
        externalItem.image = symbol(config.externalIcon, fallback: "gamecontroller")
        macItem.image = symbol(config.macIcon, fallback: "display.2")
    }

    private func symbol(_ name: String, fallback: String? = nil) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? (fallback.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) })
        let img = base?.withSymbolConfiguration(cfg)
        img?.isTemplate = true
        return img
    }

    private func barSymbol(_ name: String, fallback: String = "display.2") -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: "Monitor Switcher")
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: "Monitor Switcher")
        let img = base?.withSymbolConfiguration(cfg)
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
                button.toolTip = "Monitor Switcher — Switching…"
            } else {
                let modeLabel: String
                switch currentMode {
                case .external:
                    button.image = barSymbol(config.externalIcon, fallback: "gamecontroller.fill")
                    modeLabel = config.externalLabel
                case .mac:
                    button.image = barSymbol(config.macIcon, fallback: "display.2")
                    modeLabel = config.macLabel
                case .unknown:
                    button.image = barSymbol("display.trianglebadge.exclamationmark", fallback: "display")
                    modeLabel = "Unknown"
                }
                button.toolTip = "Monitor Switcher (\(modeLabel))\nLeft-click: menu • Right-click / Option-click: toggle"
            }
        }

        externalItem.state = (currentMode == .external) ? .on : .off
        macItem.state = (currentMode == .mac) ? .on : .off
        externalItem.isEnabled = !isSwitching
        macItem.isEnabled = !isSwitching
        toggleItem.isEnabled = !isSwitching
        loginItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
    }

    private func refreshStatus() {
        let service: MonitorSwitcherService
        do {
            service = try makeService()
        } catch {
            currentMode = .unknown
            updateUI()
            return
        }

        Task.detached(priority: .userInitiated) {
            let mode: DisplayMode
            if let status = try? service.status() {
                mode = status.mode
            } else {
                mode = .unknown
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.currentMode = mode
                self.updateUI()
            }
        }
    }

    private enum SwitchAction: Sendable {
        case external
        case mac
        case toggle
    }

    private func performSwitch(_ action: SwitchAction) {
        guard !isSwitching else { return }
        let service: MonitorSwitcherService
        do {
            service = try makeService()
        } catch {
            showErrorAlert(message: error.localizedDescription)
            return
        }

        isSwitching = true
        updateUI()

        Task.detached(priority: .userInitiated) {
            let result: Result<SwitchOutcome, Error>
            do {
                let outcome: SwitchOutcome
                switch action {
                case .external:
                    outcome = try service.switchToExternal(dryRun: false)
                case .mac:
                    outcome = try service.switchToMac(dryRun: false)
                case .toggle:
                    outcome = try service.toggle(dryRun: false)
                }
                result = .success(outcome)
            } catch {
                result = .failure(error)
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isSwitching = false
                switch result {
                case .success(let outcome):
                    self.currentMode = outcome.targetMode
                    self.updateUI()
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(2))
                        self?.refreshStatus()
                    }
                case .failure(let error):
                    self.updateUI()
                    self.showErrorAlert(message: error.localizedDescription)
                }
            }
        }
    }

    private func showErrorAlert(message: String) {
        let alert = NSAlert()
        alert.messageText = "Monitor Switcher Failed"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    @objc private func switchToExternal() {
        performSwitch(.external)
    }

    @objc private func switchToMac() {
        performSwitch(.mac)
    }

    @objc private func toggleMode() {
        performSwitch(.toggle)
    }

    @objc private func refreshClicked() {
        reloadConfig()
        refreshStatus()
    }

    @objc private func openConfig() {
        let url = configURL()
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try MonitorSwitcherService.initConfig(at: url, force: false)
            } catch {
                showErrorAlert(message: error.localizedDescription)
                return
            }
        }
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
            NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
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
                "KeepAlive": false,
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
