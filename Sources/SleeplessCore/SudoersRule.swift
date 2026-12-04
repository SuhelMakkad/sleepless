import Foundation

/// The optional sudoers rule that lets the current user run exactly
/// `pmset -a disablesleep 0` and `pmset -a disablesleep 1` without a password.
public enum SudoersRule {
    /// Where the rule lives. The name must not contain a dot or end in `~`,
    /// otherwise sudo's `includedir` skips it.
    public static let path = "/private/etc/sudoers.d/sleepless"

    static let directory = "/private/etc/sudoers.d"

    /// Whether the rule file is present. Listing `/etc/sudoers.d` needs no privileges.
    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Short macOS account names: lowercase, so they can't collide with the
    /// sudoers keyword `ALL` or with alias names, which must start uppercase.
    public static func isValidUsername(_ name: String) -> Bool {
        name.range(of: "^[a-z_][a-z0-9_.-]{0,63}$", options: .regularExpression) != nil
    }

    /// The rule file's lines, or `nil` if the username is unsafe.
    public static func lines(for username: String) -> [String]? {
        guard isValidUsername(username) else {
            return nil
        }

        let commands = [false, true]
            .map { PmsetCommand.commandLine(sleepDisabled: $0) }
            .joined(separator: ", ")

        return [
            "# Managed by Sleepless (https://github.com/SuhelMakkad/sleepless).",
            "# Lets \(username) turn sleep on and off without a password. Delete this file to revoke.",
            "\(username) ALL=(root) NOPASSWD: \(commands)",
        ]
    }

    /// A `/bin/sh` script, run as root, that installs the rule as one transaction:
    /// stage it under a name sudo ignores, validate it, move it into place, then
    /// prove it works for the user without a password. If anything fails after the
    /// move, the rule is removed again. Returns `nil` if the username is unsafe.
    public static func installScript(for username: String) -> String? {
        guard let lines = lines(for: username) else {
            return nil
        }

        let quotedLines = lines.map { "'\($0)'" }.joined(separator: " ")
        let pmset = PmsetCommand.executable

        return """
            set -eu
            umask 077
            dir=\(directory)
            rule=\(path)
            if [ ! -d "$dir" ] || [ -L "$dir" ] || [ -L "$rule" ]; then
              echo 'Unexpected files in /etc/sudoers.d, so nothing was changed.' >&2
              exit 1
            fi
            tmp=$(/usr/bin/mktemp "$dir/.sleepless.XXXXXX")
            trap '/bin/rm -f "$tmp"' EXIT
            printf '%s\\n' \(quotedLines) > "$tmp"
            /usr/sbin/chown root:wheel "$tmp"
            /bin/chmod 0440 "$tmp"
            /usr/sbin/visudo -csqf "$tmp" > /dev/null
            /bin/mv -f "$tmp" "$rule"
            current=$(\(pmset) -g | /usr/bin/awk '$1 == "SleepDisabled" { print $2 }')
            [ "$current" = 1 ] || current=0
            if ! /usr/sbin/visudo -cq > /dev/null || ! /usr/bin/sudo -u '\(username)' /usr/bin/sudo -n -k \(pmset) -a disablesleep "$current"; then
              /bin/rm -f "$rule"
              echo 'macOS didn’t accept the password-free rule, so it was removed. Your sudo configuration may override /etc/sudoers.d.' >&2
              exit 1
            fi
            """
    }

    /// A `/bin/sh` script, run as root, that removes the rule.
    public static func removalScript() -> String {
        "/bin/rm -f \(path)"
    }
}
