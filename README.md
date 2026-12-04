# Sleepless

A native macOS menu bar toggle for `pmset disablesleep`, which keeps your Mac awake even with the lid closed.

Sleepless puts a cup in your menu bar. It steams while sleep is prevented, so you can tell at a glance whether your Mac will sleep in your bag. Click it for a menu laid out like the Wi‑Fi and Bluetooth menus, with a **Prevent Sleep** switch at the top.

| Menu bar | Meaning |
| --- | --- |
| `cup.and.heat.waves.fill` | Sleep is prevented (`SleepDisabled 1`) |
| `cup.and.saucer` | Your Mac sleeps normally (`SleepDisabled 0`) |

## Install

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode isn't required.

```bash
git clone git@github.com:SuhelMakkad/sleepless.git
```

```bash
cd sleepless && make install
```

This builds `Sleepless.app`, signs it ad hoc, copies it to `/Applications` and opens it. Choose **Open at Login** in its menu to keep it running.

## How it changes the setting

`pmset -a disablesleep` needs root, so Sleepless offers two ways to run it:

- **By default**, flipping the switch shows the standard macOS administrator dialog, which runs exactly `/usr/bin/pmset -a disablesleep 1` (or `0`). macOS remembers the authorization for a few minutes.
- **Don’t Ask for Password** (opt-in, in the menu) installs `/etc/sudoers.d/sleepless` after an explanation and one administrator prompt. The file lets your account, and only your account, run those two exact commands without a password:

  ```
  you ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  ```

  The install never replaces an existing file. The rule is written to a hidden staging file that sudo ignores, checked with `visudo`, and linked into place. It is then checked against your full sudo policy and tested by running the command as you with `sudo -n -k`, re-applying the current value so nothing changes. If any step fails, the rule is removed. Choose the menu item again to remove it; Sleepless only deletes a file it wrote. Any app running as you could use the rule to change this one setting, which is why it's off by default, and why Sleepless never uses `sudo` unless you opted in.

Sleepless reads the live value from the `IOPMrootDomain` registry entry (`pmset -g` shows the saved one, which macOS applies a moment later). It rechecks every few seconds and after wake, so changes made in Terminal show up too. The icon only changes once macOS confirms the new value; while a change is pending, only the switch moves.

The setting belongs to macOS, not the app. It survives quitting Sleepless and restarting your Mac, so quitting while sleep is prevented asks whether to allow sleep first.

## Uninstall

Turn **Prevent Sleep** off first if you want normal sleep back, then:

```bash
make uninstall
```

If you turned on **Don’t Ask for Password**, this first removes that sudoers rule after a `sudo` prompt, and stops if it can’t. Then it removes the app.

## Develop

```bash
make test
```

```bash
make run
```

`make icon` regenerates `Resources/AppIcon.icns` from `scripts/make-icon.swift`.

The toggle logic lives in the `SleeplessCore` library, separate from the AppKit UI in `Sleepless`.

## Why a menu bar item and not a widget?

A desktop widget or a Control Center control would need a sandboxed WidgetKit extension. That means building with full Xcode, App Intents metadata, and code signing. A sandboxed extension also can't run `sudo`, so it would still need this app to do the privileged work. The menu bar item works with just the Command Line Tools, and its icon shows the state all the time. A widget or Control Center control can be added later on top of `SleeplessCore`.
