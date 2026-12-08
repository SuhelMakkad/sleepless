import Foundation
import Testing
@testable import SleeplessCore

@Suite("pmset output")
struct PmsetOutputTests {
    @Test func readsDisabled() {
        let output = """
            System-wide power settings:
             SleepDisabled\t\t1
            Currently in use:
             standby              1
            """

        #expect(SleepSetting.parsePmsetOutput(output) == true)
    }

    @Test func readsEnabled() {
        #expect(SleepSetting.parsePmsetOutput(" SleepDisabled\t\t0\n") == false)
    }

    @Test func missingKeyIsUnknown() {
        #expect(SleepSetting.parsePmsetOutput("Currently in use:\n sleep 1\n") == nil)
    }

    @Test func registryReadMatchesPmset() {
        // Guards the assumption the app relies on: IOKit and pmset agree.
        #expect(SleepSetting.liveValue() != nil)
        #expect(SleepSetting.registryValue() == SleepSetting.pmsetValue())
    }
}

@Suite("sudoers rule")
struct SudoersRuleTests {
    @Test(arguments: ["suhel", "john.doe", "a_b-c", "_mbsetupuser", "user1"])
    func acceptsNormalUsernames(_ name: String) {
        #expect(SudoersRule.isValidUsername(name))
    }

    @Test(arguments: ["", "ALL", "Admin", "-rf", ".hidden", "1abc", "a b", "a'b", "a\"b", "a;b", "a$(id)", "a\nb", "suhel\n", "\nsuhel", "a,root", String(repeating: "a", count: 65)])
    func rejectsUnsafeUsernames(_ name: String) {
        #expect(!SudoersRule.isValidUsername(name))
        #expect(SudoersRule.lines(for: name) == nil)
        #expect(SudoersRule.installScript(for: name) == nil)
    }

    @Test func verificationLooksForTheRulesOwnGrant() throws {
        let lines = try #require(SudoersRule.lines(for: "suhel"))

        #expect(SudoersRule.grant == "NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1")
        #expect(lines.last?.hasSuffix(" " + SudoersRule.grant) == true)
    }

    @Test func ruleAllowsOnlyTheTwoCommands() throws {
        let lines = try #require(SudoersRule.lines(for: "suhel"))
        let rules = lines.filter { !$0.hasPrefix("#") }

        #expect(rules == ["suhel ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"])
    }

    @Test func fileNameIsNotSkippedBySudo() {
        let name = SudoersRule.path.split(separator: "/").last ?? ""

        #expect(!name.contains("."))
        #expect(!name.hasSuffix("~"))
    }

    @Test func installStagesValidatesThenVerifies() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))
        let lines = script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

        func index(_ prefix: String) throws -> Int {
            try #require(lines.firstIndex { $0.hasPrefix(prefix) }, "missing \(prefix)")
        }

        let steps = [
            try index("trap cleanup EXIT"),
            try index("case \"$mode\" in [0-7][0-7][0-7])"),
            try index(#"[ "$owner" = 0 ] && [ $(( 0$mode & 022 )) = 0 ]"#),
            try index(#"listing=$(/bin/ls -lde "$dir")"#),
            try index(#"[ -z "$(printf '%s\n' "$listing" | /usr/bin/sed -n 2p)" ]"#),
            try index(#"[ ! -e "$rule" ] && [ ! -L "$rule" ]"#),
            try index(#"tmp=$(/usr/bin/mktemp "$dir/.sleepless."#),
            try index(#"/usr/sbin/visudo -csqf "$tmp""#),
            try index(#"/bin/link "$tmp" "$rule""#),
            try index("published=1"),
            try index("/usr/sbin/visudo -cq > /dev/null || fail"),
            try index("/usr/bin/sudo -n -l -U 'suhel' | /usr/bin/grep -qF '(root) \(SudoersRule.grant)' || fail"),
            try index("verified=1"),
        ]

        #expect(lines.first == "set -eu")
        #expect(steps == steps.sorted())
        #expect(lines.last == "verified=1")
    }

    @Test func installNeverChangesTheSettingOrReplacesAFile() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))

        // pmset only appears inside the rule text and the read-only `sudo -l -U` check.
        let pmsetLines = script.split(separator: "\n").filter { $0.contains("/usr/bin/pmset") }
        #expect(pmsetLines.count == 2)
        #expect(pmsetLines.allSatisfy { $0.contains("'(root) \(SudoersRule.grant)'") || $0.hasPrefix("printf '%s\\n' ") })

        #expect(!script.contains("mv "))
        #expect(!script.contains("/bin/ln "))
    }

    @Test func rollbackRemovesOnlyThePublishedInodeBeforeStaging() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))
        let rollback = try #require(script.range(of: #"[ "$rule" -ef "$tmp" ]; then /bin/rm -f "$rule"; fi"#))
        let cleanStaging = try #require(script.range(of: #"if [ -n "$tmp" ]; then /bin/rm -f "$tmp"; fi"#))

        #expect(script.contains("cleanup() {\n  set +e"))
        #expect(rollback.lowerBound < cleanStaging.lowerBound)
    }

    @Test func removalComparesTheWholeFile() throws {
        let script = try #require(SudoersRule.removalScript(for: "suhel"))
        let lines = try #require(SudoersRule.lines(for: "suhel"))

        #expect(script.contains("printf '%s\\n' \(SudoersRule.quoted(lines)) | /usr/bin/cmp -s - \"$rule\""))
        #expect(script.contains(#"[ "$owner" != 0 ]"#))
        #expect(SudoersRule.removalScript(for: "ALL") == nil)
    }

    @Test func printfWritesExactlyTheRuleLines() throws {
        let lines = try #require(SudoersRule.lines(for: "suhel"))
        let output = try #require(runShell("printf '%s\\n' \(SudoersRule.quoted(lines))"))

        #expect(output == lines.joined(separator: "\n") + "\n")
    }

    @Test func makefileChecksTheSameRulePath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let makefile = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)

        #expect(makefile.contains("RULE := \(SudoersRule.path)"))
    }

    @Test func scriptsParse() throws {
        #expect(shellSyntaxIsValid(try #require(SudoersRule.installScript(for: "suhel"))))
        #expect(shellSyntaxIsValid(try #require(SudoersRule.removalScript(for: "suhel"))))
    }
}

@Suite("pmset command")
struct PmsetCommandTests {
    @Test func matchesTheSudoersRule() {
        #expect(PmsetCommand.commandLine(sleepDisabled: true) == "/usr/bin/pmset -a disablesleep 1")
        #expect(PmsetCommand.commandLine(sleepDisabled: false) == "/usr/bin/pmset -a disablesleep 0")
    }
}

@Suite("running pmset")
struct PmsetLaunchTests {
    /// `/usr/bin/true` stands in for sudo, so nothing privileged ever runs here.
    @Test func launchesWhenNotCancelled() async {
        #expect(await PmsetCommand.launch("/usr/bin/true", []))
    }

    @Test func cancelledRequestLaunchesNothing() async {
        let launched = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PmsetCommand.launch("/usr/bin/true", [])
        }.value

        #expect(!launched)
    }
}

@Suite("AppleScript quoting")
struct AppleScriptTests {
    @Test func escapesQuotesBackslashesAndNewlines() {
        #expect(AdministratorAppleScript.literal("a \"b\" \\ c\nd") == #""a \"b\" \\ c\nd""#)
    }

    @Test func buildsDoShellScript() {
        let source = AdministratorAppleScript.source(running: "echo 'hi'", prompt: "Why")

        #expect(source == #"do shell script "echo 'hi'" with prompt "Why" with administrator privileges"#)
    }

    @Test(arguments: [true, false])
    func fullAdministratorScriptCompiles(install: Bool) throws {
        let script = try #require(install ? SudoersRule.installScript(for: "suhel") : SudoersRule.removalScript(for: "suhel"))
        let compiled = try #require(NSAppleScript(source: AdministratorAppleScript.source(running: script, prompt: "Why")))
        var error: NSDictionary?
        let didCompile = compiled.compileAndReturnError(&error)

        #expect(didCompile, "\(String(describing: error))")
    }

    @Test func installScriptSurvivesAppleScriptQuoting() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))
        let source = AdministratorAppleScript.source(running: script, prompt: "Why")

        #expect(compiledAppleScriptString(source) == script)
    }
}

@Suite("sleep timer")
struct SleepTimerTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private let locale = Locale(identifier: "en_US")

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test(arguments: [
        (1, "1 Minute"), (15, "15 Minutes"), (60, "1 Hour"), (90, "1 Hour 30 Minutes"),
        (120, "2 Hours"), (121, "2 Hours 1 Minute"), (480, "8 Hours"),
    ])
    func titles(_ minutes: Int, _ title: String) throws {
        #expect(try #require(TimerDuration(minutes: minutes)).title == title)
    }

    @Test(arguments: [0, -5, TimerDuration.maximumMinutes + 1])
    func rejectsDurationsOutOfRange(_ minutes: Int) {
        #expect(TimerDuration(minutes: minutes) == nil)
    }

    @Test func deadlineTodayShowsTheTimeOnly() {
        #expect(TimerText.deadline(date(5, 15, 45), now: date(5, 14, 0), calendar: calendar, locale: locale) == "3:45\u{202F}PM")
    }

    @Test func deadlineTomorrowSaysSo() {
        #expect(TimerText.deadline(date(6, 0, 30), now: date(5, 23, 0), calendar: calendar, locale: locale) == "tomorrow at 12:30\u{202F}AM")
    }

    @Test func deadlineThisWeekUsesTheWeekday() {
        #expect(TimerText.deadline(date(8, 9, 0), now: date(5, 9, 0), calendar: calendar, locale: locale) == "Tuesday at 9:00\u{202F}AM")
    }

    @Test func deadlineLaterUsesTheDate() {
        #expect(TimerText.deadline(date(12, 9, 0), now: date(5, 9, 0), calendar: calendar, locale: locale) == "Dec 12 at 9:00\u{202F}AM")
    }

    @Test(arguments: [
        (0, 0, nil), (0, 1, 1), (1, 30, 90), (24, 0, 1440), (24, 1, nil), (0, 60, nil),
        (-1, 0, nil), (0, -1, nil), (Int.max, 0, nil), (25, 0, nil),
        (153_722_867_280_912_930, 8, nil), (Int.min, 0, nil), (0, Int.max, nil),
    ] as [(Int, Int, Int?)])
    func typedDurations(_ hours: Int, _ minutes: Int, _ total: Int?) {
        #expect(TimerDuration(hours: hours, minutes: minutes)?.minutes == total)
    }

    @Test func deadlineCountsElapsedTime() throws {
        let start = ContinuousClock.now
        let now = date(5, 12, 0)
        let deadline = TimerDeadline(after: try #require(TimerDuration(minutes: 60)), now: now, clock: start)

        #expect(deadline.date == date(5, 13, 0))
        #expect(!deadline.isDue(clock: start + .seconds(3599)))
        #expect(deadline.isDue(clock: start + .seconds(3600)))
    }

    @Test func clockChangesKeepTheTimeLeft() throws {
        let start = ContinuousClock.now
        var deadline = TimerDeadline(after: try #require(TimerDuration(minutes: 60)), now: date(5, 12, 0), clock: start)

        // Ten minutes in, the clock jumps forward two hours: 50 minutes are still left.
        deadline.clockChanged(now: date(5, 14, 10), clock: start + .seconds(600))

        #expect(deadline.date == date(5, 15, 0))
        #expect(!deadline.isDue(clock: start + .seconds(600)))
        #expect(deadline.isDue(clock: start + .seconds(3600)))
    }

    @Test func restoredDeadlinesUseTheWallClock() {
        let start = ContinuousClock.now
        let now = date(5, 12, 0)

        #expect(TimerDeadline(restoring: date(5, 11, 0), now: now, clock: start).isDue(clock: start))
        #expect(!TimerDeadline(restoring: date(5, 12, 30), now: now, clock: start).isDue(clock: start + .seconds(1799)))
        #expect(TimerDeadline(restoring: date(5, 12, 30), now: now, clock: start).isDue(clock: start + .seconds(1800)))
    }

    @Test func presetsAreSortedUniqueAndCapped() {
        let presets = TimerPresets.normalized([240, 30, 30, 0, 99999, 15, 60, 120, 480, 5, 10, 20, 45, 90])

        #expect(presets.map(\.minutes) == [5, 10, 15, 20, 30, 45, 60, 90])
    }

    @Test func missingOrUnusablePresetsFallBackToDefaults() {
        #expect(TimerPresets.normalized(nil) == TimerPresets.defaults)
        #expect(TimerPresets.normalized([]) == TimerPresets.defaults)
        #expect(TimerPresets.normalized([0, -1, 2000]) == TimerPresets.defaults)
    }

    @Test func defaultsAreValidAndSorted() {
        #expect(TimerPresets.defaults.count < TimerPresets.limit)
        #expect(TimerPresets.normalized(TimerPresets.defaults.map(\.minutes)) == TimerPresets.defaults)
    }
}

@Suite("battery reading")
struct BatteryReadingTests {
    private func battery(_ current: Int, of maximum: Int = 100, state: String = "Battery Power", type: String = "InternalBattery", present: Bool = true) -> [String: Any] {
        [
            "Type": type,
            "Is Present": present,
            "Current Capacity": current,
            "Max Capacity": maximum,
            "Power Source State": state,
        ]
    }

    @Test func readsTheInternalBattery() {
        #expect(BatteryReading.reading(from: [battery(71)]) == BatteryReading(percent: 71, isOnBattery: true))
        #expect(BatteryReading.reading(from: [battery(71, state: "AC Power")]) == BatteryReading(percent: 71, isOnBattery: false))
    }

    @Test func turnsCapacityIntoAPercentage() {
        #expect(BatteryReading.reading(from: [battery(4500, of: 6000)])?.percent == 75)
        #expect(BatteryReading.reading(from: [battery(120, of: 100)])?.percent == 100)
    }

    @Test func ignoresOtherPowerSources() {
        let ups = battery(5, type: "UPS")
        let missing = battery(5, present: false)

        #expect(BatteryReading.reading(from: []) == nil)
        #expect(BatteryReading.reading(from: [ups, missing]) == nil)
        #expect(BatteryReading.reading(from: [ups, battery(40)])?.percent == 40)
        #expect(BatteryReading.reading(from: [battery(40, of: 0)]) == nil)
    }

    /// Guards the keys the app relies on: IOKit agrees with `pmset -g batt`.
    @Test func matchesPmset() throws {
        let output = try #require(runShell("/usr/bin/pmset -g batt"))
        let reading = BatteryReading.current()

        guard let match = output.firstMatch(of: /InternalBattery-\d+.*?\t(\d+)%/) else {
            #expect(reading == nil)
            return
        }

        #expect(reading?.percent == Int(match.1))
        #expect(reading?.isOnBattery == output.contains("'Battery Power'"))
    }
}

@Suite("low battery guard")
struct LowBatteryGuardTests {
    private func onBattery(_ percent: Int) -> BatteryReading {
        BatteryReading(percent: percent, isOnBattery: true)
    }

    private func pluggedIn(_ percent: Int) -> BatteryReading {
        BatteryReading(percent: percent, isOnBattery: false)
    }

    @Test func allowsSleepOnceWhenTheBatteryReachesTheThreshold() {
        let guardrail = GuardHarness()

        #expect(!guardrail.update(battery: onBattery(21), threshold: 20, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))

        // Prevention back on at the same level, or lower, is left alone.
        #expect(!guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: onBattery(12), threshold: 20, sleepPrevented: true))
    }

    @Test func onlyActsOnBatteryPower() {
        let guardrail = GuardHarness()

        #expect(!guardrail.update(battery: pluggedIn(5), threshold: 20, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(5), threshold: 20, sleepPrevented: true))
    }

    @Test func doesNothingWhenOff() {
        let guardrail = GuardHarness()

        #expect(!guardrail.update(battery: onBattery(5), threshold: nil, sleepPrevented: true))
        #expect(guardrail.isArmed)
    }

    @Test func turningItOnWhileLowActsStraightAway() {
        let guardrail = GuardHarness()

        #expect(!guardrail.update(battery: onBattery(15), threshold: nil, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(15), threshold: 20, sleepPrevented: true))
    }

    @Test func preventingSleepWhileAlreadyLowIsTheUsersChoice() {
        let guardrail = GuardHarness()

        // Seen low while sleep is allowed: prevention turned on later stays on.
        #expect(!guardrail.update(battery: onBattery(15), threshold: 20, sleepPrevented: false))
        #expect(!guardrail.update(battery: onBattery(14), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.isArmed)
    }

    @Test func askingForPreventionWhileLowDisarmsBeforeItIsSeen() {
        let guardrail = GuardHarness()

        guardrail.userPreventedSleep(battery: onBattery(21), threshold: 20)
        #expect(guardrail.isArmed)

        guardrail.userPreventedSleep(battery: onBattery(15), threshold: 20)
        #expect(!guardrail.update(battery: onBattery(15), threshold: 20, sleepPrevented: true))
    }

    @Test func pluggingInReArms() {
        let guardrail = GuardHarness()

        #expect(guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: pluggedIn(20), threshold: 20, sleepPrevented: true))

        // Unplugged while still low, with sleep prevented again.
        #expect(guardrail.update(battery: onBattery(19), threshold: 20, sleepPrevented: true))
    }

    @Test func aWobblingReadingDoesNotActTwice() {
        let guardrail = GuardHarness()

        #expect(guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: onBattery(22), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))

        // Charged well past it on battery power, which happens after recalibration.
        #expect(!guardrail.update(battery: onBattery(20 + LowBatteryGuard.rearmMargin), threshold: 20, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))
    }

    @Test func loweringTheThresholdReArms() {
        let guardrail = GuardHarness()

        #expect(guardrail.update(battery: onBattery(18), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: onBattery(18), threshold: 10, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(10), threshold: 10, sleepPrevented: true))
    }

    @Test func choosingAHigherLevelAfterAnOverrideActs() {
        let guardrail = GuardHarness()

        // Prevention turned on again at 18% after the guard acted at 20%.
        #expect(guardrail.update(battery: onBattery(20), threshold: 20, sleepPrevented: true))
        guardrail.userPreventedSleep(battery: onBattery(18), threshold: 20)
        #expect(!guardrail.update(battery: onBattery(18), threshold: 30, sleepPrevented: true))

        // Choosing 30% is the newer decision.
        guardrail.reset()
        #expect(guardrail.update(battery: onBattery(18), threshold: 30, sleepPrevented: true))
    }

    @Test func choosingALowerLevelAfterAnOverrideWatchesFromHere() {
        let guardrail = GuardHarness()

        guardrail.userPreventedSleep(battery: onBattery(12), threshold: 20)
        #expect(!guardrail.update(battery: onBattery(12), threshold: 20, sleepPrevented: true))

        // 12% is within the margin above 10%, so only choosing the level re-arms it.
        guardrail.reset()
        #expect(!guardrail.update(battery: onBattery(12), threshold: 10, sleepPrevented: true))
        #expect(guardrail.update(battery: onBattery(10), threshold: 10, sleepPrevented: true))
    }

    @Test func unknownStateWaits() {
        let guardrail = GuardHarness()

        // An unreadable setting keeps it armed for the next look.
        #expect(!guardrail.update(battery: onBattery(5), threshold: 20, sleepPrevented: nil))
        #expect(guardrail.isArmed)

        // An unreadable battery neither acts nor re-arms.
        #expect(guardrail.update(battery: onBattery(5), threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: nil, threshold: 20, sleepPrevented: true))
        #expect(!guardrail.update(battery: onBattery(5), threshold: 20, sleepPrevented: true))
    }

    @Test func onlyOfferedThresholdsAreRestored() {
        #expect(LowBatteryGuard.threshold(saved: 20) == 20)
        #expect(LowBatteryGuard.threshold(saved: 0) == nil)
        #expect(LowBatteryGuard.threshold(saved: 17) == nil)
        #expect(LowBatteryGuard.thresholds == LowBatteryGuard.thresholds.sorted())
    }
}

/// Holds a guard so `#expect`, which can't call mutating methods, can drive it.
private final class GuardHarness {
    private var guardrail = LowBatteryGuard()

    var isArmed: Bool {
        guardrail.isArmed
    }

    func update(battery: BatteryReading?, threshold: Int?, sleepPrevented: Bool?) -> Bool {
        guardrail.update(battery: battery, threshold: threshold, sleepPrevented: sleepPrevented)
    }

    func userPreventedSleep(battery: BatteryReading?, threshold: Int?) {
        guardrail.userPreventedSleep(battery: battery, threshold: threshold)
    }

    func reset() {
        guardrail.reset()
    }
}

@Suite("widget build")
struct WidgetBuildTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func appBundleID() throws -> String {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

        return try #require(plist["CFBundleIdentifier"] as? String)
    }

    @Test func kindsAreDistinctAndNamespaced() throws {
        let bundleID = try appBundleID()

        #expect(WidgetKinds.status != WidgetKinds.control)
        #expect(WidgetKinds.status.hasPrefix(bundleID + "."))
        #expect(WidgetKinds.control.hasPrefix(bundleID + "."))
    }

    /// macOS only loads an embedded extension whose bundle ID extends its app's.
    @Test func projectEmbedsTheExtensionUnderTheAppsBundleID() throws {
        let bundleID = try appBundleID()
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)

        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER: \(bundleID)\n"))
        #expect(project.contains("PRODUCT_BUNDLE_IDENTIFIER: \(bundleID).widgets\n"))
    }

    @Test func buildScriptParses() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", root.appendingPathComponent("scripts/build-xcode.sh").path]

        try process.run()
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
    }
}

/// Runs a harmless command line in `/bin/sh` and returns its output.
private func runShell(_ command: String) -> String? {
    let process = Process()
    let pipe = Pipe()

    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardOutput = pipe

    guard (try? process.run()) != nil else {
        return nil
    }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    return String(decoding: data, as: UTF8.self)
}

/// `sh -n` parses without running anything.
private func shellSyntaxIsValid(_ script: String) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-n", "-c", script]

    guard (try? process.run()) != nil else {
        return false
    }

    process.waitUntilExit()
    return process.terminationStatus == 0
}

/// Compiles the AppleScript and returns the shell script string it would pass
/// to `do shell script`, without running it.
private func compiledAppleScriptString(_ source: String) -> String? {
    let prefix = "do shell script "
    let suffix = #" with prompt "Why" with administrator privileges"#

    guard source.hasPrefix(prefix), source.hasSuffix(suffix) else {
        return nil
    }

    let literal = source.dropFirst(prefix.count).dropLast(suffix.count)
    let process = Process()
    let pipe = Pipe()

    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", "return \(literal)"]
    process.standardOutput = pipe

    guard (try? process.run()) != nil else {
        return nil
    }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    var output = String(decoding: data, as: UTF8.self)
    if output.hasSuffix("\n") {
        output.removeLast()
    }

    return output
}
