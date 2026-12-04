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

    /// Called whenever the confirmed setting changes, however it was changed.
    var onSettingChange: ((Bool?) -> Void)?

    /// Set only after this app installs the password-free rule, cleared when it
    /// removes it. A file at the rule path without this is never trusted.
    private var hasPasswordFreeConsent: Bool {
        get { UserDefaults.standard.bool(forKey: "passwordFreeEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "passwordFreeEnabled") }
    }

    private var usesPasswordFreeRule: Bool {
        hasPasswordFreeConsent && SudoersRule.exists
    }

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

        // Targets self so validateMenuItem can disable it while busy; the actual
        // quit still goes through applicationShouldTerminate.
        quitItem.target = self
        quitItem.action = #selector(quitFromMenu)
        menu.addItem(quitItem)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        // Mixed: something is at the rule path that this app didn't set up.
        // Choosing the item offers to remove it, which only works if it's ours.
        passwordFreeItem.state = SudoersRule.exists ? (hasPasswordFreeConsent ? .on : .mixed) : .off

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

        let value = SleepSetting.liveValue()
        let changed = value != sleepDisabled

        sleepDisabled = value
        render()

        if changed {
            onSettingChange?(value)
        }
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

    enum ExternalChangeResult {
        case applied
        case busy
        case cancelled
        case notApplied
    }

    /// Applies a change asked for outside the menu, such as from the widget or
    /// Control Center, and waits for it. `.applied` means the live setting now
    /// matches `target`.
    func change(sleepDisabled target: Bool) async -> ExternalChangeResult {
        refresh()

        if !isBusy && sleepDisabled == target {
            return .applied
        }

        guard beginOperation() else {
            return .busy
        }

        pendingValue = target
        render()

        let outcome = await apply(sleepDisabled: target)
        endOperation()

        // macOS may confirm the change after the wait, while an alert is still open.
        if sleepDisabled == target {
            return .applied
        }

        return outcome == .cancelled ? .cancelled : .notApplied
    }

    private enum ApplyOutcome {
        case applied
        case cancelled
        case notApplied
    }

    /// Applies the setting: silently through sudo when the user opted in to the
    /// password-free rule, otherwise through the system authentication dialog.
    /// `.applied` means the live setting now matches `target`; `.cancelled` that the
    /// user cancelled the dialog or the caller's task was cancelled before it showed.
    /// Caller holds the slot.
    @discardableResult
    private func apply(sleepDisabled target: Bool) async -> ApplyOutcome {
        var ran = false

        if usesPasswordFreeRule {
            ran = await PmsetCommand.runWithoutPassword(sleepDisabled: target)
        }

        if !ran {
            let prompt = target
                ? "Sleepless wants to keep your Mac awake, even with the lid closed."
                : "Sleepless wants to let your Mac sleep again."

            let outcome = await runAsAdministrator(
                PmsetCommand.commandLine(sleepDisabled: target),
                prompt: prompt,
                errorTitle: "Couldn’t Change Sleep"
            )

            switch outcome {
            case .succeeded:
                break
            case .cancelled:
                return .cancelled
            case .failed:
                return .notApplied
            }
        }

        if await waitForLiveSetting(target) {
            return .applied
        }

        let confirmation = target ? "Stays awake, even with the lid closed." : "Sleeps normally."
        let fallback = target ? "your Mac may still sleep" : "your Mac still won’t sleep"

        showError(
            "Couldn’t Confirm the Change",
            "macOS saved the change but hasn’t confirmed it’s in effect. Until the Sleepless menu says “\(confirmation)”, assume \(fallback)."
        )
        return .notApplied
    }

    /// `pmset` saves the setting before powerd applies it, so poll the live
    /// IORegistry value briefly. The saved value doesn't count as confirmation.
    /// The command has already run, so the wait ignores cancellation.
    private func waitForLiveSetting(_ target: Bool) async -> Bool {
        for _ in 0..<30 {
            if SleepSetting.liveValue() == target {
                return true
            }

            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
                    continuation.resume()
                }
            }
        }

        return false
    }

    /// Runs `script` as root via the system authentication dialog. A failure is
    /// shown in an alert titled `errorTitle`; cancelling is silent. A cancelled task,
    /// such as a widget or Control Center request that was given up, runs nothing.
    private func runAsAdministrator(_ script: String, prompt: String, errorTitle: String) async -> AdministratorScript.Outcome {
        // Let the menu finish closing so the dialog isn't stacked on top of it. A
        // cancelled request leaves the menu alone.
        if isMenuOpen && !Task.isCancelled {
            menu.cancelTracking()
            try? await Task.sleep(for: .milliseconds(200))
        }

        // Nothing suspends from here until the script is queued. Every caller holds the
        // operation slot, so the queue is idle and the script starts right away.
        guard !Task.isCancelled else {
            return .cancelled
        }

        NSApp.activate()

        let outcome = await AdministratorScript.run(AdministratorAppleScript.source(running: script, prompt: prompt))

        if case .failed(let message) = outcome {
            showError(errorTitle, message)
        }

        return outcome
    }

    // MARK: - Password-free access

    @objc private func togglePasswordFree() {
        guard beginOperation() else {
            return
        }

        Task {
            if SudoersRule.exists {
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

        let outcome = await runAsAdministrator(
            script,
            prompt: "Sleepless wants to stop asking for your password when you turn sleep on or off.",
            errorTitle: "Couldn’t Turn Off Password Prompts"
        )

        if case .succeeded = outcome, SudoersRule.exists {
            hasPasswordFreeConsent = true
        }
    }

    private func removePasswordFreeAccess() async {
        let username = NSUserName()

        guard let script = SudoersRule.removalScript(for: username) else {
            showError("Password-Free Access Is Still On", "Sleepless can’t check the sudoers rule for the account name “\(username)”.")
            return
        }

        let outcome = await runAsAdministrator(
            script,
            prompt: "Sleepless wants to ask for your password again when you turn sleep on or off.",
            errorTitle: "Password-Free Access Is Still On"
        )

        guard case .succeeded = outcome else {
            return
        }

        hasPasswordFreeConsent = false

        if SudoersRule.exists {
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

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    /// Every quit, whether from the menu, ⌘Q or a Quit Apple event, lands here.
    /// The setting outlives the app, so don't let the icon vanish while sleep may
    /// still be off without saying so. Logout, restart and shutdown aren't held up.
    func shouldTerminate() -> NSApplication.TerminateReply {
        if isSystemQuit() {
            return .terminateNow
        }

        #if WIDGETS
        // To run the widget's or Control Center's intent, App Intents launches Sleepless
        // in the background if it isn't running, then asks it to quit once it's idle.
        // It's a menu bar app, so it stays open.
        if isAppIntentsIdleQuit() {
            return .terminateCancel
        }
        #endif

        guard !isBusy else {
            NSSound.beep()
            return .terminateCancel
        }

        refresh()

        guard sleepDisabled != false else {
            return .terminateNow
        }

        NSApp.activate()

        let alert = NSAlert()

        if sleepDisabled == true {
            alert.messageText = "Your Mac still won’t sleep"
            alert.informativeText = "Sleep stays off after Sleepless quits, even with the lid closed."
        } else {
            alert.messageText = "Sleepless can’t confirm your Mac will sleep"
            alert.informativeText = "macOS isn’t reporting the live sleep setting, so sleep may still be off after Sleepless quits, even with the lid closed."
        }

        alert.addButton(withTitle: "Allow Sleep and Quit")
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        let choice = alert.runModal()

        // The widget or Control Center may have started a change while the alert was open.
        switch choice {
        case .alertFirstButtonReturn:
            // Sleep may have been allowed some other way while the alert was open.
            refresh()

            if !isBusy && sleepDisabled == false {
                return .terminateNow
            }

            guard beginOperation() else {
                return .terminateCancel
            }

            allowSleepThenFinishTerminating()
            return .terminateLater
        case .alertSecondButtonReturn:
            guard !isBusy else {
                NSSound.beep()
                return .terminateCancel
            }

            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    /// Quits only once macOS confirms sleep is allowed; stays open otherwise.
    /// Caller holds the slot.
    private func allowSleepThenFinishTerminating() {
        pendingValue = false
        render()

        Task {
            await apply(sleepDisabled: false)
            endOperation()

            // macOS may confirm the change after the wait, while an alert is still open.
            NSApp.reply(toApplicationShouldTerminate: sleepDisabled == false)
        }
    }

    #if WIDGETS
    /// Whether this is a Quit Apple event from linkd, the system service that runs
    /// App Intents. The sender is identified by its audit token, which can't be reused
    /// by another process the way a PID can.
    private func isAppIntentsIdleQuit() -> Bool {
        guard
            let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventClass == AEEventClass(kCoreEventClass),
            event.eventID == AEEventID(kAEQuitApplication),
            let tokenData = event.attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data,
            tokenData.count == MemoryLayout<audit_token_t>.size
        else {
            return false
        }

        var token = audit_token_t()
        _ = withUnsafeMutableBytes(of: &token) { tokenData.copyBytes(to: $0) }

        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath_audittoken(&token, &path, UInt32(path.count))

        guard length > 0 else {
            return false
        }

        return String(decoding: path.prefix(Int(length)), as: UTF8.self) == "/usr/libexec/linkd"
    }
    #endif

    private func isSystemQuit() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }

        let reason = AEKeyword(kAEQuitReason)
        return event.attributeDescriptor(forKeyword: reason) != nil || event.paramDescriptor(forKeyword: reason) != nil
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
