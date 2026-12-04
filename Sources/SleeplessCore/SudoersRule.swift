import Foundation

/// The optional sudoers rule that lets the current user run exactly
/// `pmset -a disablesleep 0` and `pmset -a disablesleep 1` without a password.
public enum SudoersRule {
    /// Where the rule lives. The name must not contain a dot or end in `~`,
    /// otherwise sudo's `includedir` skips it.
    public static let path = "/private/etc/sudoers.d/sleepless"

    static let directory = "/private/etc/sudoers.d"

    /// The first line of every rule Sleepless writes. Removal refuses files without it.
    public static let marker = "# Managed by Sleepless (https://github.com/SuhelMakkad/sleepless)."

    /// Whether the rule file is present. Listing `/etc/sudoers.d` needs no privileges.
    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Short macOS account names: lowercase, so they can't collide with the
    /// sudoers keyword `ALL` or with alias names, which must start uppercase.
    public static func isValidUsername(_ name: String) -> Bool {
        name.range(of: #"\A[a-z_][a-z0-9_.-]{0,63}\z"#, options: .regularExpression) != nil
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
            marker,
            "# Lets \(username) turn sleep on and off without a password. Delete this file to revoke.",
            "\(username) ALL=(root) NOPASSWD: \(commands)",
        ]
    }

    /// A `/bin/sh` script, run as root, that installs the rule as one transaction.
    ///
    /// It only creates a new file, never replaces one. The rule is staged under a
    /// name sudo ignores, validated, linked into place atomically, then checked
    /// against the whole sudo policy and proven by running the command as the user
    /// with `sudo -n -k`. That proof re-applies the current saved value, so it never
    /// changes the setting. Until the proof passes, the exit trap removes the rule.
    /// Returns `nil` if the username is unsafe.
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
            tmp=
            published=0
            verified=0
            cleanup() {
              if [ -n "$tmp" ]; then /bin/rm -f "$tmp"; fi
              if [ "$published" = 1 ] && [ "$verified" != 1 ]; then /bin/rm -f "$rule"; fi
            }
            trap cleanup EXIT
            if [ -L "$dir" ] || [ ! -d "$dir" ] || [ "$(/usr/bin/stat -f %u "$dir")" != 0 ] || [ $(( 0$(/usr/bin/stat -f %Lp "$dir") & 022 )) != 0 ]; then
              echo '/etc/sudoers.d isn’t a protected, root-owned folder, so nothing was changed.' >&2
              exit 1
            fi
            if [ -e "$rule" ] || [ -L "$rule" ]; then
              echo '/etc/sudoers.d/sleepless already exists, so nothing was changed.' >&2
              exit 1
            fi
            current=$(\(pmset) -g | /usr/bin/awk '$1 == "SleepDisabled" { print $2 }')
            case "$current" in
              0|1) ;;
              *) echo 'Couldn’t read the current sleep setting, so nothing was changed.' >&2; exit 1 ;;
            esac
            tmp=$(/usr/bin/mktemp "$dir/.sleepless.XXXXXX")
            printf '%s\\n' \(quotedLines) > "$tmp"
            /usr/sbin/chown root:wheel "$tmp"
            /bin/chmod 0440 "$tmp"
            /usr/sbin/visudo -csqf "$tmp" > /dev/null
            /bin/ln "$tmp" "$rule"
            published=1
            if ! /usr/sbin/visudo -cq > /dev/null || ! /usr/bin/sudo -u '\(username)' /usr/bin/sudo -n -k \(pmset) -a disablesleep "$current"; then
              echo 'macOS didn’t accept the password-free rule, so it was removed. Your sudo configuration may override /etc/sudoers.d.' >&2
              exit 1
            fi
            verified=1
            """
    }

    /// A `/bin/sh` script, run as root, that removes the rule, but only if it is
    /// a root-owned regular file that Sleepless wrote.
    public static func removalScript() -> String {
        """
        set -eu
        rule=\(path)
        if [ ! -e "$rule" ] && [ ! -L "$rule" ]; then exit 0; fi
        if [ -L "$rule" ] || [ ! -f "$rule" ] || [ "$(/usr/bin/stat -f %u "$rule")" != 0 ] || ! /usr/bin/grep -qxF '\(marker)' "$rule"; then
          echo '/etc/sudoers.d/sleepless wasn’t written by Sleepless, so it was left alone.' >&2
          exit 1
        fi
        /bin/rm -f "$rule"
        """
    }
}
