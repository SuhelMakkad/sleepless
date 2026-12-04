import AppKit
import ServiceManagement
import SleeplessCore

/// Owns the menu bar item and its menu, and keeps both in sync with `pmset`.
@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let header = SleepHeaderView()
    private let passwordFreeItem = NSMenuItem(title: "Don’t Ask for Password", action: nil, keyEquivalent: "")
    private let openAtLoginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")

    /// The live setting; `nil` until read, or if it can't be read.
    private var sleepDisabled: Bool?

    /// The value being applied right now. Only one change runs at a time.
    private var pendingValue: Bool?

    private var isMenuOpen = false

    override init() {
        super.init()

        buildMenu()
        statusItem.menu = menu

        header.onChange = { [weak self] value in
            self?.requestChange(sleepDisabled: value)
        }

        refresh()
        startObserving()
    }

    // MARK: - Menu

    private func buildMenu() {
        menu.delegate = self

        let headerItem = NSMenuItem()
        headerItem.view = header
        menu.addItem(headerItem)
        menu.addItem(.separator())

        passwordFreeItem.target = self
        passwordFreeItem.action = #selector(togglePasswordFree)
        passwordFreeItem.toolTip = "Lets your account turn sleep on and off without a password prompt."
        menu.addItem(passwordFreeItem)

        openAtLoginItem.target = self
        openAtLoginItem.action = #selector(toggleOpenAtLogin)
        menu.addItem(openAtLoginItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Sleepless", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        passwordFreeItem.state = SudoersRule.isInstalled ? .on : .off
        openAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    // MARK: - State

    private func startObserving() {
        // Catches changes made elsewhere, e.g. `sudo pmset` in Terminal. The common
        // run-loop mode keeps it firing while the menu is open.
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }

        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    /// Rereads the setting, unless a change is in flight: its result wins.
    private func refresh() {
        guard pendingValue == nil else {
            return
        }

        sleepDisabled = SleepSetting.isSleepDisabled()
        render()
    }

    private func render() {
        let shown = pendingValue ?? sleepDisabled
        header.update(sleepDisabled: shown)

        let symbol: String
        let status: String

        switch shown {
        case true?:
            symbol = "cup.and.heat.waves.fill"
            status = "Sleep prevented"
        case false?:
            symbol = "cup.and.saucer"
            status = "Sleep allowed"
        case nil:
            symbol = "cup.and.saucer"
            status = "Sleep setting unknown"
        }

        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sleepless, \(status.lowercased())")
        image?.isTemplate = true

        statusItem.button?.image = image
        statusItem.button?.toolTip = "Sleepless — \(status)"
    }

    // MARK: - Changing the setting

    private func requestChange(sleepDisabled target: Bool) {
        Task {
            await change(sleepDisabled: target)
        }
    }

    /// Applies the setting: silently through sudo when the password-free rule is
    /// installed, otherwise through the system authentication dialog. Returns whether
    /// the live setting now matches `target`.
    @discardableResult
    private func change(sleepDisabled target: Bool) async -> Bool {
        guard pendingValue == nil else {
            render()
            return false
        }

        pendingValue = target
        render()

        var applied = await PmsetCommand.runWithoutPassword(sleepDisabled: target)

        if !applied {
            let prompt = target
                ? "Sleepless wants to keep your Mac awake, even with the lid closed."
                : "Sleepless wants to let your Mac sleep again."

            applied = await runAsAdministrator(PmsetCommand.commandLine(sleepDisabled: target), prompt: prompt)
        }

        let confirmed = applied ? await waitForSetting(target) : false

        pendingValue = nil
        refresh()

        if applied && !confirmed {
            showError("Couldn’t Change Sleep", "The command ran, but macOS still reports the old setting.")
        }

        return confirmed
    }

    /// `pmset` saves the setting before powerd applies it, so poll the live value briefly.
    private func waitForSetting(_ target: Bool) async -> Bool {
        for _ in 0..<30 {
            if SleepSetting.isSleepDisabled() == target {
                return true
            }

            try? await Task.sleep(for: .milliseconds(100))
        }

        return false
    }

    /// Runs `script` as root via the system authentication dialog. Returns `false`
    /// if the user cancels (silently) or it fails (with an alert).
    private func runAsAdministrator(_ script: String, prompt: String) async -> Bool {
        // Let the menu finish closing so the dialog isn't stacked on top of it.
        if isMenuOpen {
            menu.cancelTracking()
            try? await Task.sleep(for: .milliseconds(200))
        }

        NSApp.activate()

        switch AdministratorScript.run(AdministratorAppleScript.source(running: script, prompt: prompt)) {
        case .succeeded:
            return true
        case .cancelled:
            return false
        case .failed(let message):
            showError("Couldn’t Change Sleep", message)
            return false
        }
    }

    // MARK: - Password-free access

    @objc private func togglePasswordFree() {
        Task {
            if SudoersRule.isInstalled {
                await removePasswordFreeAccess()
            } else {
                await installPasswordFreeAccess()
            }
        }
    }

    private func installPasswordFreeAccess() async {
        let username = NSUserName()

        guard let script = SudoersRule.installScript(for: username) else {
            showError("Couldn’t Turn Off Password Prompts", "Sleepless can’t write a sudoers rule for the account name “\(username)”.")
            return
        }

        NSApp.activate()

        let alert = NSAlert()
        alert.messageText = "Turn sleep on and off without a password?"
        alert.informativeText = """
            Sleepless will add a rule to /etc/sudoers.d that lets your account run only “pmset -a disablesleep 0” and “pmset -a disablesleep 1” as root, without a password.

            Any app running as you could use it to change this one setting. You can turn this off at any time from this menu.
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        _ = await runAsAdministrator(script, prompt: "Sleepless wants to stop asking for your password when you turn sleep on or off.")
    }

    private func removePasswordFreeAccess() async {
        _ = await runAsAdministrator(SudoersRule.removalScript(), prompt: "Sleepless wants to ask for your password again when you turn sleep on or off.")
    }

    // MARK: - Open at Login

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp

        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            showError("Couldn’t Change Login Item", error.localizedDescription)
        }

        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: - Quitting

    /// The setting outlives the app, so don't let the icon vanish while sleep is
    /// still off without saying so.
    @objc private func quit() {
        guard sleepDisabled == true else {
            NSApp.terminate(nil)
            return
        }

        NSApp.activate()

        let alert = NSAlert()
        alert.messageText = "Your Mac still won’t sleep"
        alert.informativeText = "Sleep stays off after Sleepless quits, even with the lid closed."
        alert.addButton(withTitle: "Allow Sleep and Quit")
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task {
                if await change(sleepDisabled: false) {
                    NSApp.terminate(nil)
                }
            }
        case .alertSecondButtonReturn:
            NSApp.terminate(nil)
        default:
            break
        }
    }

    // MARK: - Errors

    private func showError(_ title: String, _ message: String) {
        NSApp.activate()

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
