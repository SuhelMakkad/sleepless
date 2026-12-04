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
