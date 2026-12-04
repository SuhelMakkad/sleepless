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

        let trap = try index("trap cleanup EXIT")
        let refuseExisting = try index(#"if [ -e "$rule" ] || [ -L "$rule" ]; then"#)
        let readCurrent = try index("current=$(/usr/bin/pmset -g")
        let stage = try index(#"tmp=$(/usr/bin/mktemp "$dir/.sleepless."#)
        let validate = try index(#"/usr/sbin/visudo -csqf "$tmp""#)
        let publish = try index(#"/bin/ln "$tmp" "$rule""#)
        let published = try index("published=1")
        let verify = try index("if ! /usr/sbin/visudo -cq > /dev/null || ! /usr/bin/sudo -u 'suhel' /usr/bin/sudo -n -k /usr/bin/pmset -a disablesleep \"$current\"; then")
        let verified = try index("verified=1")

        #expect(lines.first == "set -eu")
        #expect([trap, refuseExisting, readCurrent, stage, validate, publish, published, verify, verified] == [trap, refuseExisting, readCurrent, stage, validate, publish, published, verify, verified].sorted())
        #expect(lines.last == "verified=1")
    }

    @Test func installNeverReplacesOrGuessesTheSetting() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))

        #expect(!script.contains("mv "))
        #expect(!script.contains("current=0"))
        #expect(script.contains(#"if [ "$published" = 1 ] && [ "$verified" != 1 ]; then /bin/rm -f "$rule"; fi"#))
    }

    @Test func removalOnlyDeletesItsOwnRule() {
        let script = SudoersRule.removalScript()

        #expect(script.contains("/usr/bin/grep -qxF '\(SudoersRule.marker)' \"$rule\""))
        #expect(script.contains(#"[ "$(/usr/bin/stat -f %u "$rule")" != 0 ]"#))
        #expect(SudoersRule.lines(for: "suhel")?.first == SudoersRule.marker)
    }

    @Test func makefileRemovesTheSameRule() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let makefile = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)

        #expect(makefile.contains("RULE := \(SudoersRule.path)"))
        #expect(makefile.contains("RULE_MARKER := \\\(SudoersRule.marker)"))
    }

    @Test func scriptsParse() throws {
        let script = try #require(SudoersRule.installScript(for: "suhel"))

        #expect(shellSyntaxIsValid(script))
        #expect(shellSyntaxIsValid(SudoersRule.removalScript()))
    }
}

@Suite("pmset command")
struct PmsetCommandTests {
    @Test func matchesTheSudoersRule() {
        #expect(PmsetCommand.commandLine(sleepDisabled: true) == "/usr/bin/pmset -a disablesleep 1")
        #expect(PmsetCommand.commandLine(sleepDisabled: false) == "/usr/bin/pmset -a disablesleep 0")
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
        let script = install ? try #require(SudoersRule.installScript(for: "suhel")) : SudoersRule.removalScript()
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
