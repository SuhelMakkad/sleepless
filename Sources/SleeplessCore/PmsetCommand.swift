import Foundation

/// The two `pmset` invocations Sleepless runs, and nothing else.
public enum PmsetCommand {
    public static let executable = "/usr/bin/pmset"

    public static func arguments(sleepDisabled: Bool) -> [String] {
        ["-a", "disablesleep", sleepDisabled ? "1" : "0"]
    }

    /// The command as one line, exactly as it appears in the sudoers rule.
    public static func commandLine(sleepDisabled: Bool) -> String {
        ([executable] + arguments(sleepDisabled: sleepDisabled)).joined(separator: " ")
    }

    /// Runs the command through `sudo -n -k`, which never prompts and ignores cached
    /// sudo credentials, so only a `NOPASSWD` rule lets it through. Returns `false`
    /// when sudo wants a password, the command fails, or the task is cancelled.
    public static func runWithoutPassword(sleepDisabled: Bool) async -> Bool {
        await launch("/usr/bin/sudo", ["-n", "-k", executable] + arguments(sleepDisabled: sleepDisabled))
    }

    /// Runs `path` and returns whether it exited with status 0. A cancelled task
    /// launches nothing: the check comes after the hop off the caller's actor, and
    /// nothing suspends between it and the launch.
    static func launch(_ path: String, _ arguments: [String]) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }

        let process = Process()

        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        return await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                continuation.resume(returning: finished.terminationStatus == 0)
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
    }
}

/// Builds AppleScript that runs a shell script as root through the system
/// authentication dialog.
public enum AdministratorAppleScript {
    public static func source(running script: String, prompt: String) -> String {
        "do shell script \(literal(script)) with prompt \(literal(prompt)) with administrator privileges"
    }

    /// Quotes `text` as an AppleScript string literal.
    static func literal(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        return "\"\(escaped)\""
    }
}
