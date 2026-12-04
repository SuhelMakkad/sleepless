import AppKit
import ServiceManagement
import SleeplessCore

/// Owns the menu bar item and its menu, and keeps both in sync with `pmset`.
@MainActor
final class StatusController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let header = SleepHeaderView()
    private let passwordFreeItem = NSMenuItem(title: "Don’t Ask for Password", action: nil, keyEquivalent: "")
    private let openAtLoginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Quit Sleepless", action: nil, keyEquivalent: "q")

    /// The confirmed live setting; `nil` until read, or if it can't be read.
    private var sleepDisabled: Bool?

    /// The value being applied while a change runs. Shown on the switch only:
    /// the menu bar icon always shows the confirmed setting.
    private var pendingValue: Bool?

    /// Set while any privileged operation runs: a change, adding or removing the
    /// password-free rule, or allowing sleep on quit. Only one runs at a time.
    private var isBusy = false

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

        quitItem.target = self
        quitItem.action = #selector(quit)
        menu.addItem(quitItem)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        passwordFreeItem.state = SudoersRule.isInstalled ? .on : .off

        switch SMAppService.mainApp.status {
        case .enabled:
            openAtLoginItem.state = .on
        case .requiresApproval:
            openAtLoginItem.state = .mixed
        default:
            openAtLoginItem.state = .off
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item === passwordFreeItem || item === quitItem ? !isBusy : true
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

    /// Rereads the setting, unless an operation is in flight: its result wins.
    private func refresh() {
        guard !isBusy else {
            return
        }

        sleepDisabled = SleepSetting.isSleepDisabled()
        render()
    }

    private func render() {
        header.update(sleepDisabled: sleepDisabled, pending: pendingValue, isBusy: isBusy)

        let symbol: String
        let status: String

        switch sleepDisabled {
        case true?:
            symbol = "cup.and.heat.waves.fill"
            status = "Sleep prevented"
        case false?:
            symbol = "cup.and.saucer"
            status = "Sleep allowed"
        case nil:
            symbol = "cup.and.saucer"
            status = "Couldn’t read the sleep setting"
        }

        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sleepless, \(status.lowercased())")
        image?.isTemplate = true

        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = sleepDisabled == nil
        statusItem.button?.toolTip = "Sleepless — \(status)"
    }

    // MARK: - Operations

    /// Claims the single operation slot, synchronously, before any task starts.
    private func beginOperation() -> Bool {
        guard !isBusy else {
            NSSound.beep()
            render()
            return false
        }

        isBusy = true
        render()
        return true
    }

    private func endOperation() {
        isBusy = false
        pendingValue = nil
        refresh()
    }

    // MARK: - Changing the setting

    private func requestChange(sleepDisabled target: Bool) {
        guard beginOperation() else {
            return
        }

        pendingValue = target
        render()

        Task {
            await apply(sleepDisabled: target)
            endOperation()
        }
    }

    /// Applies the setting: silently through sudo when the user opted in to the
    /// password-free rule, otherwise through the system authentication dialog.
    /// Returns whether the live setting now matches `target`. Caller holds the slot.
    @discardableResult
    private func apply(sleepDisabled target: Bool) async -> Bool {
        var applied = false

        if SudoersRule.isInstalled {
            applied = await PmsetCommand.runWithoutPassword(sleepDisabled: target)
        }

        if !applied {
            let prompt = target
                ? "Sleepless wants to keep your Mac awake, even with the lid closed."
                : "Sleepless wants to let your Mac sleep again."

            applied = await runAsAdministrator(
                PmsetCommand.commandLine(sleepDisabled: target),
                prompt: prompt,
                errorTitle: "Couldn’t Change Sleep"
            )
        }

        guard applied else {
            return false
        }

        if await waitForLiveSetting(target) {
            return true
        }

        showError("Couldn’t Confirm the Change", "The command ran, but macOS still reports the old setting. Check with “pmset -g”.")
        return false
    }

    /// `pmset` saves the setting before powerd applies it, so poll the live
    /// IORegistry value briefly. The saved value doesn't count as confirmation.
    private func waitForLiveSetting(_ target: Bool) async -> Bool {
        for _ in 0..<30 {
            if SleepSetting.liveValue() == target {
                return true
            }

            try? await Task.sleep(for: .milliseconds(100))
        }

        return false
    }

    /// Runs `script` as root via the system authentication dialog. Returns `false`
    /// if the user cancels (silently) or it fails (with an alert titled `errorTitle`).
    private func runAsAdministrator(_ script: String, prompt: String, errorTitle: String) async -> Bool {
        // Let the menu finish closing so the dialog isn't stacked on top of it.
        if isMenuOpen {
            menu.cancelTracking()
            try? await Task.sleep(for: .milliseconds(200))
        }

        NSApp.activate()

        switch await AdministratorScript.run(AdministratorAppleScript.source(running: script, prompt: prompt)) {
        case .succeeded:
            return true
        case .cancelled:
            return false
        case .failed(let message):
            showError(errorTitle, message)
            return false
        }
    }

    // MARK: - Password-free access

    @objc private func togglePasswordFree() {
        guard beginOperation() else {
            return
        }

        Task {
            if SudoersRule.isInstalled {
                await removePasswordFreeAccess()
            } else {
                await installPasswordFreeAccess()
            }

            endOperation()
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

        _ = await runAsAdministrator(
            script,
            prompt: "Sleepless wants to stop asking for your password when you turn sleep on or off.",
            errorTitle: "Couldn’t Turn Off Password Prompts"
        )
    }

    private func removePasswordFreeAccess() async {
        let removed = await runAsAdministrator(
            SudoersRule.removalScript(),
            prompt: "Sleepless wants to ask for your password again when you turn sleep on or off.",
            errorTitle: "Password-Free Access Is Still On"
        )

        if removed && SudoersRule.isInstalled {
            showError("Password-Free Access Is Still On", "The rule at /etc/sudoers.d/sleepless is still there.")
        }
    }

    // MARK: - Open at Login

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp

        // Registered but switched off in System Settings: only the user can approve it there.
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }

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

    /// The setting outlives the app, so don't let the icon vanish while sleep may
    /// still be off without saying so.
    @objc private func quit() {
        guard !isBusy else {
            NSSound.beep()
            return
        }

        refresh()

        guard sleepDisabled != false else {
            NSApp.terminate(nil)
            return
        }

        NSApp.activate()

        let alert = NSAlert()

        if sleepDisabled == true {
            alert.messageText = "Your Mac still won’t sleep"
            alert.informativeText = "Sleep stays off after Sleepless quits, even with the lid closed."
        } else {
            alert.messageText = "Sleepless can’t read the sleep setting"
            alert.informativeText = "Your Mac may not sleep after Sleepless quits. Check with “pmset -g” before you close the lid."
        }

        alert.addButton(withTitle: "Allow Sleep and Quit")
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            allowSleepAndQuit()
        case .alertSecondButtonReturn:
            NSApp.terminate(nil)
        default:
            break
        }
    }

    private func allowSleepAndQuit() {
        guard beginOperation() else {
            return
        }

        pendingValue = false
        render()

        Task {
            let allowed = await apply(sleepDisabled: false)
            endOperation()

            if allowed {
                NSApp.terminate(nil)
            }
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
