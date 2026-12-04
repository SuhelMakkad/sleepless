import AppKit
import ServiceManagement
import SleeplessCore

/// Owns the menu bar item and its menu, and keeps both in sync with `pmset`.
@MainActor
final class StatusController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let header = SleepHeaderView()
    private let timerSectionItem = NSMenuItem.sectionHeader(title: "Keep Awake For")
    private var presetItems: [NSMenuItem] = []
    private let customTimerItem = NSMenuItem(title: "Custom…", action: nil, keyEquivalent: "")
    private let noTimerItem = NSMenuItem(title: "Keep Awake Without a Timer", action: nil, keyEquivalent: "")
    private let editPresetsItem = NSMenuItem(title: "Edit Timer Presets…", action: nil, keyEquivalent: "")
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

    /// When the running timer allows sleep again; `nil` when there's no timer.
    /// Its date is saved, so a crash, `pkill` or restart picks it up again.
    private var deadline: TimerDeadline? {
        didSet {
            guard deadline != oldValue else {
                return
            }

            UserDefaults.standard.set(deadline?.date, forKey: Self.deadlineKey)
            armDeadline()
        }
    }

    /// Set when a timer ended but couldn't allow sleep without a password. The
    /// menu says so until sleep is allowed or another timer starts.
    private var timerEndFailed = false

    private static let deadlineKey = "timerDeadline"
    private static let presetsKey = "timerPresets"
    private static let customMinutesKey = "customTimerMinutes"

    /// The durations listed in the menu.
    private var presets: [TimerDuration] {
        get { TimerPresets.normalized(UserDefaults.standard.array(forKey: Self.presetsKey) as? [Int]) }
        set { UserDefaults.standard.set(newValue.map(\.minutes), forKey: Self.presetsKey) }
    }

    /// Fires at the deadline. The 5-second refresh and the wake check back it up,
    /// since run-loop timers don't count time asleep.
    private var deadlineTimer: Timer?

    /// Held while a timer runs so App Nap can't put off allowing sleep.
    private var timerActivity: NSObjectProtocol?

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

        // A deadline that passed while Sleepless wasn't running ends on the first refresh.
        deadline = (UserDefaults.standard.object(forKey: Self.deadlineKey) as? Date).map { TimerDeadline(restoring: $0) }
        armDeadline()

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

        // The presets go between the section header and Custom…; see rebuildPresetItems.
        menu.addItem(timerSectionItem)

        customTimerItem.target = self
        customTimerItem.action = #selector(chooseCustomTimer)
        menu.addItem(customTimerItem)

        noTimerItem.target = self
        noTimerItem.action = #selector(keepAwakeWithoutTimer)
        menu.addItem(noTimerItem)
        menu.addItem(.separator())

        editPresetsItem.target = self
        editPresetsItem.action = #selector(editTimerPresets)
        menu.addItem(editPresetsItem)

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

        rebuildPresetItems()
    }

    private func rebuildPresetItems() {
        presetItems.forEach(menu.removeItem)

        presetItems = presets.map { duration in
            let item = NSMenuItem(title: duration.title, action: #selector(choosePresetTimer), keyEquivalent: "")
            item.target = self
            item.representedObject = duration.minutes
            return item
        }

        let start = menu.index(of: timerSectionItem) + 1

        for (offset, item) in presetItems.enumerated() {
            menu.insertItem(item, at: start + offset)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildPresetItems()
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

    /// Everything that needs the operation slot is disabled while it's held.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let needsSlot = [passwordFreeItem, quitItem, customTimerItem, noTimerItem].contains { $0 === item } || presetItems.contains { $0 === item }

        return needsSlot ? !isBusy : true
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

        // A timer keeps its time left when the clock changes, so its end time moves.
        NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.deadline?.clockChanged()
                self?.refresh()
            }
        }
    }

    /// Rereads the setting, unless an operation is in flight: its result wins.
    /// Once sleep is allowed, however that happened, there's no timer left to run.
    /// - Parameter endingDueTimer: whether a timer that's due may start allowing sleep.
    private func refresh(endingDueTimer: Bool = true) {
        guard !isBusy else {
            return
        }

        let value = SleepSetting.liveValue()
        let changed = value != sleepDisabled

        sleepDisabled = value

        if value == false {
            noteSleepAllowed()
        }

        render()

        if changed {
            onSettingChange?(value)
        }

        if endingDueTimer {
            endTimerIfDue()
        }
    }

    /// Called whenever macOS confirms sleep is allowed: no timer is left to run.
    private func noteSleepAllowed() {
        deadline = nil
        timerEndFailed = false
    }

    private var timerStatus: SleepHeaderView.TimerStatus {
        if let deadline {
            return .endsAt(deadline.date)
        }

        return timerEndFailed ? .endFailed : .none
    }

    private func render() {
        header.update(sleepDisabled: sleepDisabled, pending: pendingValue, isBusy: isBusy, timer: timerStatus)

        let symbol: String
        let status: String

        switch sleepDisabled {
        case true?:
            symbol = "cup.and.heat.waves.fill"
            switch timerStatus {
            case .endsAt(let date):
                status = "Sleep prevented until \(TimerText.deadline(date, now: .now))"
            case .endFailed:
                status = "Timer ended; sleep still prevented"
            case .none:
                status = "Sleep prevented"
            }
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

        // A running timer: a new choice replaces it, or it can go away and leave sleep prevented.
        let hasTimer = sleepDisabled == true && deadline != nil

        timerSectionItem.title = hasTimer ? "Reset Timer For" : "Keep Awake For"
        noTimerItem.isHidden = !hasTimer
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

        // The refresh may have started another operation, such as a timer that's
        // due; its own endOperation shows them then.
        if !isBusy {
            presentQueuedErrorsSoon()
        }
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

        // endOperation() read the live setting again, which may have caught up since the wait.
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

    private enum SilentOutcome {
        case applied
        case refused
        case unconfirmed
    }

    /// Changes the setting only through the password-free rule: it never shows a
    /// password prompt or an alert, for changes nobody may be there to answer.
    /// `.refused` means the command didn't run; `.unconfirmed` that it ran but
    /// macOS hasn't confirmed the new value. Caller holds the slot.
    private func applySilently(sleepDisabled target: Bool) async -> SilentOutcome {
        guard usesPasswordFreeRule, await PmsetCommand.runWithoutPassword(sleepDisabled: target) else {
            return .refused
        }

        return await waitForLiveSetting(target) ? .applied : .unconfirmed
    }

    /// `pmset` saves the setting before powerd applies it, so poll the live
    /// IORegistry value briefly. The saved value doesn't count as confirmation.
    /// The command has already run, so the wait ignores cancellation.
    /// A confirmed Off ends the timer there and then, even if something turns
    /// prevention back on before the operation finishes.
    private func waitForLiveSetting(_ target: Bool) async -> Bool {
        for _ in 0..<30 {
            if SleepSetting.liveValue() == target {
                if !target {
                    noteSleepAllowed()
                }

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

        // AdministratorScript.run checks again once it's running, right before queuing.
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

    // MARK: - Timer

    @objc private func choosePresetTimer(_ sender: NSMenuItem) {
        guard let minutes = sender.representedObject as? Int, let duration = TimerDuration(minutes: minutes) else {
            return
        }

        startTimer(duration)
    }

    @objc private func chooseCustomTimer() {
        NSApp.activate()

        let saved = UserDefaults.standard.integer(forKey: Self.customMinutesKey)
        let initial = TimerDuration(minutes: saved) ?? TimerDuration(minutes: 60)!

        guard let duration = TimerDialogs.customDuration(initial: initial, isReset: sleepDisabled == true && deadline != nil) else {
            return
        }

        UserDefaults.standard.set(duration.minutes, forKey: Self.customMinutesKey)
        startTimer(duration)
    }

    /// Ends the timer and leaves sleep prevented. Needs no authorization.
    @objc private func keepAwakeWithoutTimer() {
        guard !isBusy else {
            NSSound.beep()
            return
        }

        deadline = nil
        render()
    }

    @objc private func editTimerPresets() {
        NSApp.activate()

        PresetsWindow.show(presets) { [weak self] durations in
            self?.savePresets(durations)
        }
    }

    /// Saving the defaults forgets the choice, so a later version's defaults apply.
    private func savePresets(_ durations: [TimerDuration]) {
        if durations == TimerPresets.defaults {
            UserDefaults.standard.removeObject(forKey: Self.presetsKey)
        } else {
            presets = durations
        }
    }

    /// Keeps the Mac awake for `duration`, then allows sleep. A timer has to end
    /// while nobody is there to type a password, so it needs the password-free rule;
    /// the first timer offers to set it up. The explanation is shown before the
    /// operation slot is taken, so nothing waits on it.
    private func startTimer(_ duration: TimerDuration) {
        guard !isBusy else {
            NSSound.beep()
            return
        }

        var setupScript: String?

        if !usesPasswordFreeRule {
            guard let script = passwordFreeSetupScript(errorTitle: Self.timerErrorTitle), confirmPasswordFreeSetup(forTimer: true) else {
                return
            }

            setupScript = script
        }

        guard beginOperation() else {
            return
        }

        Task {
            if let setupScript {
                let installed = await installPasswordFreeAccess(setupScript, errorTitle: Self.timerErrorTitle)

                guard installed else {
                    endOperation()
                    return
                }
            }

            await runTimer(duration)
            endOperation()
        }
    }

    private static let timerErrorTitle = "Couldn’t Start Timer"

    /// Starts or resets the timer, turning prevention on first if it's off. Only
    /// the password-free rule is used, so a timer never starts unless it can also
    /// end without a password. The timer counts from when macOS confirms
    /// prevention is on. Caller holds the slot.
    private func runTimer(_ duration: TimerDuration) async {
        let previous = (deadline, timerEndFailed)

        // Saved before the command runs, so a crash right after it still ends the timer.
        deadline = TimerDeadline(after: duration)

        if SleepSetting.liveValue() == true {
            timerEndFailed = false
            return
        }

        pendingValue = true
        render()

        switch await applySilently(sleepDisabled: true) {
        case .applied:
            deadline = TimerDeadline(after: duration)
            timerEndFailed = false
        case .refused:
            // Nothing changed, so whatever timer or warning there was still stands.
            (deadline, timerEndFailed) = previous
            showError(Self.timerErrorTitle, "Sleepless couldn’t change the setting without a password. Turn Don’t Ask for Password off and on again, then try again.")
        case .unconfirmed:
            // macOS may still apply it later, and then nothing would end it, so undo
            // it. The Off is the last setting saved, so it wins even if macOS is slow
            // to confirm it.
            if await applySilently(sleepDisabled: false) == .applied {
                showError(Self.timerErrorTitle, "macOS didn’t confirm that sleep is prevented, so Sleepless let your Mac sleep normally again.")
            } else {
                showError(Self.timerErrorTitle, "macOS hasn’t confirmed the change. Until the Sleepless menu says “Sleeps normally.” or shows a timer, assume your Mac may not sleep.")
            }
        }
    }

    private func armDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil

        guard let deadline else {
            if let timerActivity {
                ProcessInfo.processInfo.endActivity(timerActivity)
                self.timerActivity = nil
            }

            return
        }

        if timerActivity == nil {
            // Keeps timers on time without holding off sleep itself.
            timerActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Allowing sleep when the Sleepless timer ends"
            )
        }

        let timer = Timer(fire: deadline.date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }

        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        deadlineTimer = timer
    }

    /// Allows sleep once the deadline has passed. If another operation holds the
    /// slot, its `endOperation` refreshes and lands back here. Nobody may be there,
    /// so it never asks for a password or shows an alert; if it can't allow sleep,
    /// the menu says so and the switch can still turn prevention off. The timer
    /// ends either way, so nothing retries every few seconds.
    private func endTimerIfDue() {
        guard let deadline, deadline.isDue(), !isBusy else {
            return
        }

        guard beginOperation() else {
            return
        }

        pendingValue = false
        render()

        Task {
            let outcome = await applySilently(sleepDisabled: false)

            self.deadline = nil
            timerEndFailed = outcome != .applied
            endOperation()
        }
    }

    // MARK: - Password-free access

    @objc private func togglePasswordFree() {
        if SudoersRule.exists {
            // The timer couldn't end without the rule, and the password prompt
            // could otherwise hold it up, so it ends first, with the user's say-so.
            guard deadline == nil || confirmCancellingTimerForRevocation(), beginOperation() else {
                return
            }

            deadline = nil
            render()

            Task {
                await removePasswordFreeAccess()
                endOperation()
            }

            return
        }

        let errorTitle = "Couldn’t Turn Off Password Prompts"

        guard let script = passwordFreeSetupScript(errorTitle: errorTitle), confirmPasswordFreeSetup(forTimer: false), beginOperation() else {
            return
        }

        Task {
            await installPasswordFreeAccess(script, errorTitle: errorTitle)
            endOperation()
        }
    }

    private func confirmCancellingTimerForRevocation() -> Bool {
        NSApp.activate()

        let alert = NSAlert()
        alert.messageText = "Turn off Don’t Ask for Password?"
        alert.informativeText = "Your timer can’t end without it, so Sleepless will cancel the timer. Your Mac stays awake until you turn Prevent Sleep off."
        alert.addButton(withTitle: "Cancel Timer and Turn Off")
        alert.addButton(withTitle: "Cancel")

        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The script that installs the rule, or `nil` after explaining why it can't.
    private func passwordFreeSetupScript(errorTitle: String) -> String? {
        let username = NSUserName()

        // A file this app didn't write. The removal script leaves it alone unless
        // it's exactly what Sleepless would write, so don't promise the menu removes it.
        guard !SudoersRule.exists else {
            showError(errorTitle, "/etc/sudoers.d/sleepless already exists, but Sleepless didn’t set it up, so it won’t rely on it. Remove the file, then try again.")
            return nil
        }

        guard let script = SudoersRule.installScript(for: username) else {
            showError(errorTitle, "Sleepless can’t write a sudoers rule for the account name “\(username)”.")
            return nil
        }

        return script
    }

    /// Explains the rule and asks to go ahead.
    /// - Parameter forTimer: whether a timer is waiting on it, which changes the wording.
    private func confirmPasswordFreeSetup(forTimer: Bool) -> Bool {
        NSApp.activate()

        let rule = """
            Sleepless will add a rule to /etc/sudoers.d that lets your account run only “pmset -a disablesleep 0” and “pmset -a disablesleep 1” as root, without a password.

            Any app running as you could use it to change this one setting. You can turn this off at any time with Don’t Ask for Password in this menu.
            """

        let alert = NSAlert()

        if forTimer {
            alert.messageText = "Let timers end without a password?"
            alert.informativeText = "When a timer ends, Sleepless allows sleep again, often while you’re away with the lid closed. That only works if it doesn’t need your password.\n\n" + rule
            alert.addButton(withTitle: "Allow and Start Timer")
        } else {
            alert.messageText = "Turn sleep on and off without a password?"
            alert.informativeText = rule
            alert.addButton(withTitle: "Continue")
        }

        alert.addButton(withTitle: "Cancel")

        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Installs the rule with one administrator prompt and returns whether it's
    /// now in use. Caller holds the slot.
    @discardableResult
    private func installPasswordFreeAccess(_ script: String, errorTitle: String) async -> Bool {
        let outcome = await runAsAdministrator(
            script,
            prompt: "Sleepless wants to stop asking for your password when you turn sleep on or off.",
            errorTitle: errorTitle
        )

        if case .succeeded = outcome, SudoersRule.exists {
            hasPasswordFreeConsent = true
        }

        return usesPasswordFreeRule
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

        // A due timer would take the slot and refuse both buttons below; the
        // alert covers it instead.
        refresh(endingDueTimer: false)

        guard sleepDisabled != false else {
            return .terminateNow
        }

        NSApp.activate()

        let alert = NSAlert()

        if sleepDisabled == true && deadline != nil {
            alert.messageText = "Your Mac still won’t sleep"
            alert.informativeText = "Quitting cancels your timer, so sleep stays off after Sleepless quits, even with the lid closed."
        } else if sleepDisabled == true {
            alert.messageText = "Your Mac still won’t sleep"
            alert.informativeText = "Sleep stays off after Sleepless quits, even with the lid closed."
        } else {
            alert.messageText = "Sleepless can’t confirm your Mac will sleep"
            alert.informativeText = "macOS isn’t reporting the live sleep setting, so sleep may still be off after Sleepless quits, even with the lid closed."

            if deadline != nil {
                alert.informativeText += " Quitting also cancels your timer."
            }
        }

        alert.addButton(withTitle: "Allow Sleep and Quit")
        alert.addButton(withTitle: "Quit Anyway")
        alert.addButton(withTitle: "Cancel")

        let choice = alert.runModal()

        // The widget or Control Center may have started a change while the alert was open.
        switch choice {
        case .alertFirstButtonReturn:
            // Sleep may have been allowed some other way while the alert was open.
            refresh(endingDueTimer: false)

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

            // The user chose to leave sleep off; a later launch shouldn't end it.
            deadline = nil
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

            // endOperation() read the live setting again, which may have caught up since the wait.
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

    private var queuedErrors: [(title: String, message: String)] = []

    /// Shows an alert once the current operation, if any, has finished. An alert
    /// left open while the operation slot is held, or one running inside a Task,
    /// would hold up everything else on the main actor, including a timer that's
    /// due, for as long as nobody answers it.
    private func showError(_ title: String, _ message: String) {
        queuedErrors.append((title, message))

        if !isBusy {
            presentQueuedErrorsSoon()
        }
    }

    /// Runs from a run-loop timer, outside any Task or main-queue block, so Tasks
    /// keep running while the alert is open.
    private func presentQueuedErrorsSoon() {
        guard !queuedErrors.isEmpty else {
            return
        }

        perform(#selector(presentQueuedErrors), with: nil, afterDelay: 0)
    }

    @objc private func presentQueuedErrors() {
        while !isBusy, !queuedErrors.isEmpty {
            let error = queuedErrors.removeFirst()

            NSApp.activate()

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = error.title
            alert.informativeText = error.message
            alert.runModal()
        }
    }
}
