import Foundation

/// The optional sudoers rule that lets the current user run exactly
/// `pmset -a disablesleep 0` and `pmset -a disablesleep 1` without a password.
public enum SudoersRule {
    /// Where the rule lives. The name must not contain a dot or end in `~`,
    /// otherwise sudo's `includedir` skips it.
    public static let path = "/private/etc/sudoers.d/sleepless"

    static let directory = "/private/etc/sudoers.d"

    /// Whether anything is at the rule path. Listing `/etc/sudoers.d` needs no privileges.
    /// Presence alone isn't consent: the app also records that the user set it up.
    public static var exists: Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    /// Short macOS account names: lowercase, so they can't collide with the
    /// sudoers keyword `ALL` or with alias names, which must start uppercase.
    public static func isValidUsername(_ name: String) -> Bool {
        name.range(of: #"\A[a-z_][a-z0-9_.-]{0,63}\z"#, options: .regularExpression) != nil
    }

    /// The rule file's exact lines, or `nil` if the username is unsafe.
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

    /// A `/bin/sh` script, run as root, that installs the rule as one transaction.
    ///
    /// It refuses an unprotected `/etc/sudoers.d` and never replaces an existing
    /// entry. The rule is staged under a name sudo ignores, validated, and linked
    /// into place with `link(2)`. Then the whole sudo policy is validated and the
    /// user's permission for both commands is checked with `sudo -l`, which never
    /// runs them, so setup can't change the sleep setting. Until those checks pass,
    /// the exit trap removes the published rule. Returns `nil` if the username is unsafe.
    public static func installScript(for username: String) -> String? {
        guard let lines = lines(for: username) else {
            return nil
        }

        let pmset = PmsetCommand.executable

        return """
            set -eu
            umask 077
            dir=\(directory)
            rule=\(path)
            tmp=
            published=0
            verified=0
            fail() { echo "$1" >&2; exit 1; }
            cleanup() {
              set +e
              if [ "$published" = 1 ] && [ "$verified" != 1 ] && [ "$rule" -ef "$tmp" ]; then /bin/rm -f "$rule"; fi
              if [ -n "$tmp" ]; then /bin/rm -f "$tmp"; fi
            }
            trap cleanup EXIT
            [ -d "$dir" ] && [ ! -L "$dir" ] || fail '/etc/sudoers.d is missing, so nothing was changed.'
            owner=$(/usr/bin/stat -f %u "$dir")
            mode=$(/usr/bin/stat -f %Lp "$dir")
            case "$mode" in [0-7][0-7][0-7]) ;; *) fail 'Couldn’t read the permissions of /etc/sudoers.d, so nothing was changed.' ;; esac
            [ "$owner" = 0 ] && [ $(( 0$mode & 022 )) = 0 ] || fail '/etc/sudoers.d isn’t protected, so nothing was changed.'
            [ -z "$(/bin/ls -lde "$dir" | /usr/bin/sed 1d)" ] || fail '/etc/sudoers.d has extra access rules, so nothing was changed.'
            [ ! -e "$rule" ] && [ ! -L "$rule" ] || fail '/etc/sudoers.d/sleepless already exists, so nothing was changed.'
            tmp=$(/usr/bin/mktemp "$dir/.sleepless.XXXXXX")
            printf '%s\\n' \(quoted(lines)) > "$tmp"
            /usr/sbin/chown root:wheel "$tmp"
            /bin/chmod 0440 "$tmp"
            /usr/sbin/visudo -csqf "$tmp" > /dev/null
            /bin/link "$tmp" "$rule"
            published=1
            /usr/sbin/visudo -cq > /dev/null || fail 'Your sudo configuration didn’t validate with the new rule, so it was removed.'
            for value in 0 1; do
              /usr/bin/sudo -u '\(username)' /usr/bin/sudo -n -k -l \(pmset) -a disablesleep "$value" > /dev/null || fail 'macOS didn’t accept the password-free rule, so it was removed. Your sudo configuration may override /etc/sudoers.d.'
            done
            verified=1
            """
    }

    /// A `/bin/sh` script, run as root, that removes the rule only if it is a
    /// root-owned regular file whose contents are exactly what Sleepless writes
    /// for `username`. Anything else is left alone. Returns `nil` if the username is unsafe.
    public static func removalScript(for username: String) -> String? {
        guard let lines = lines(for: username) else {
            return nil
        }

        return """
            set -eu
            rule=\(path)
            if [ ! -e "$rule" ] && [ ! -L "$rule" ]; then exit 0; fi
            owner=$(/usr/bin/stat -f %u "$rule")
            if [ -L "$rule" ] || [ ! -f "$rule" ] || [ "$owner" != 0 ] || ! printf '%s\\n' \(quoted(lines)) | /usr/bin/cmp -s - "$rule"; then
              echo '/etc/sudoers.d/sleepless was changed or wasn’t written by Sleepless, so it was left alone. Remove it yourself if you no longer need it.' >&2
              exit 1
            fi
            /bin/rm -f "$rule"
            """
    }

    /// Single-quotes each line for `printf`. Safe because `lines(for:)` only embeds
    /// a validated username, so no line contains a single quote.
    static func quoted(_ lines: [String]) -> String {
        lines.map { "'\($0)'" }.joined(separator: " ")
    }
}
