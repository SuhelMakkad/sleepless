# Sleepless

A native macOS menu bar toggle for `pmset disablesleep`, which keeps your Mac awake even with the lid closed.

Sleepless puts a cup in your menu bar. It steams while sleep is prevented, so you can tell at a glance whether your Mac will sleep in your bag. Click it for a menu laid out like the Wi‑Fi and Bluetooth menus, with a **Prevent Sleep** switch at the top, and timers and a low-battery setting that let your Mac sleep again on their own.

| Menu bar | Meaning |
| --- | --- |
| `cup.and.heat.waves.fill` | Sleep is prevented (`SleepDisabled 1`) |
| `cup.and.saucer` | Your Mac sleeps normally (`SleepDisabled 0`) |

## Install

Download [sleepless.dmg](https://sleepless.hostleaf.cloud/downloads/sleepless.dmg) for macOS 14 or later on Apple silicon or Intel. Open the disk image, drag **Sleepless** into **Applications**, then open it from there. The cup appears in your menu bar.

The bundled menu bar build is ad hoc signed. If macOS can’t verify the app on first launch, see [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).

### Build from source

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode isn't required.

```bash
git clone git@github.com:SuhelMakkad/sleepless.git
```

```bash
cd sleepless && make install
```

This builds `Sleepless.app`, signs it ad hoc, copies it to `/Applications` and opens it. Choose **Open at Login** in its menu to keep it running.

On macOS 27 or later you can build it with a desktop widget and a Control Center control instead; see [Widget and Control Center](#widget-and-control-center).

## Timers

Under **Keep Awake For**, choose how long to keep your Mac awake. Sleepless turns **Prevent Sleep** on if it’s off, and the timer starts once macOS confirms it. When the timer ends, Sleepless allows sleep again. The switch on its own still means until you turn it off.

While a timer runs, the menu says when it ends (“Stays awake until 3:45 PM.”), and so does the tooltip. Choosing another duration resets the timer from now, which is why the section reads **Reset Timer For**. **Keep Awake Without a Timer** cancels the timer and leaves sleep prevented.

- **Custom…** takes any duration from 1 minute to 24 hours.
- **Edit Timer Presets…** opens a window with the menu’s durations. Remove one with its − button, or add your own of up to 24 hours; the menu holds up to eight. **Restore Defaults** brings back 30 minutes and 1, 2, 4 and 8 hours. Changes apply straight away.

A timer usually ends while you’re away with the lid closed, so nobody is there to type a password. That’s why timers need **Don’t Ask for Password**, and only ever change the setting through it. The first timer explains this and offers to turn it on, with the same single administrator prompt as the menu item. If the rule doesn’t work when the timer ends, for example because another sudo rule overrides it, the timer can’t allow sleep. Sleepless never leaves a password prompt waiting for you; the menu says “Timer ended. Sleep is still prevented.” instead, and the switch turns it off as usual.

While Sleepless is running, a timer counts the time that passes, so changing the clock moves its end time rather than shortening or stretching it. Whenever Sleepless sees prevention turned off, the timer is cancelled, whether that was the switch, the widget, Control Center or Terminal. Turning off **Don’t Ask for Password** during a timer cancels it too, after asking. The end time is saved, so a timer carries on if Sleepless crashes or is killed, or your Mac restarts. At the next launch, Sleepless picks it up again by the clock, or allows sleep straight away if it has already ended. Quitting Sleepless cancels the timer, and the quit alert says so.

## Low battery

A Mac kept awake in a bag can run its battery flat. **Allow Sleep on Low Battery** lets it sleep again first: choose the level, from 10% to 50%, and when your Mac is on battery power and the battery reaches it while sleep is prevented, Sleepless turns **Prevent Sleep** off and cancels any timer. It's off by default, and it never acts while your Mac is plugged in. The bottom of the submenu shows the battery level and whether your Mac is on battery power or a power adapter. Macs without a battery don't show the menu item.

While it's watching, the menu says so: “Stays awake until the battery reaches 20%.” Once it has allowed sleep, the menu says “Battery ran low. Sleeps normally.” until you turn **Prevent Sleep** on again.

It acts once each time the battery runs low. If you turn **Prevent Sleep** on, or start a timer, while the battery is already at or below the level, Sleepless takes that as your choice and leaves it on, and the menu says “Stays awake, though the battery is low.” It watches again once you plug in, or once the battery charges a few percent past the level. Choosing a level that the battery has already reached allows sleep straight away. If Sleepless was relaunched while the battery was low and sleep prevented, it allows sleep too.

Like a timer, it usually acts while you’re away with the lid closed, so it needs **Don’t Ask for Password** and offers to turn it on the first time, with the same explanation and single administrator prompt. It never shows a password prompt or an alert; if the rule doesn’t work when the battery runs low, the menu says “Battery ran low. Sleep is still prevented.” Turning off **Don’t Ask for Password** turns this off too, after asking. Nothing watches the battery once Sleepless has quit, and the quit alert says so.

## How it changes the setting

`pmset -a disablesleep` needs root, so Sleepless offers two ways to run it:

- **By default**, flipping the switch shows the standard macOS administrator dialog, which runs exactly `/usr/bin/pmset -a disablesleep 1` (or `0`). macOS remembers the authorization for a few minutes.
- **Don’t Ask for Password** (opt-in, in the menu) installs `/etc/sudoers.d/sleepless` after an explanation and one administrator prompt. The file lets your account, and only your account, run those two exact commands without a password:

  ```
  you ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  ```

  The install never replaces an existing file and refuses an unprotected `/etc/sudoers.d`. The rule is written to a hidden staging file that sudo ignores, checked with `visudo`, and linked into place. Then your whole sudo policy is checked, and `sudo -l` must list the rule for your account, which proves sudo loaded it. Nothing runs `pmset` during setup, so it doesn’t change sleep. If a later sudoers rule overrides it, Sleepless just falls back to asking for your password. If any step fails, the rule is removed. Choose the menu item again to remove it; Sleepless only deletes the file if it’s exactly what it wrote. Any app running as you could use the rule to change this one setting, which is why it’s off by default, and why Sleepless only uses `sudo` after you’ve turned this on.

Sleepless reads the live value from the `IOPMrootDomain` registry entry (`pmset -g` shows the saved one, which macOS applies a moment later). It rechecks every few seconds and after wake, so changes made in Terminal show up too. The icon only changes once macOS confirms the new value; while a change is pending, only the switch moves.

The setting belongs to macOS, not the app. It survives quitting Sleepless and restarting your Mac, so quitting while sleep is prevented asks whether to allow sleep first, however you quit. Logging out, restarting and shutting down aren't held up.

## Widget and Control Center

The widget build adds a **Prevent Sleep** widget for the desktop and Notification Center, and a **Prevent Sleep** control for Control Center and the menu bar. Both show whether sleep is prevented and flip it with a click. It needs macOS 27 or later, and more than the Command Line Tools:

- Full Xcode 27, with its license accepted and its first-launch setup done.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which generates the Xcode project from `project.yml`.
- An Apple ID signed in to Xcode (**Settings › Apple Accounts**). A free Personal Team is enough. macOS only runs App Intents, which the widget and control use, for apps signed with a Team ID, so the ad hoc build can't include them.

If `xcode-select` points at the Command Line Tools, use Xcode's own `xcodebuild` for the one-time setup:

```bash
sudo /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -license accept
```

```bash
/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -runFirstLaunch
```

```bash
brew install xcodegen
```

Pick your team once so Xcode creates your signing certificate: run `make xcode-project`, open `Sleepless.xcodeproj`, select the **Sleepless** target, and choose your team under **Signing & Capabilities**. From then on the build reads the Team ID from that signing certificate. If you have valid certificates for more than one team, set `DEVELOPMENT_TEAM` to the Team ID to sign with. Then:

```bash
make install-widgets
```

This builds with Xcode, replaces `/Applications/Sleepless.app`, stops the old widget extension, and opens the app. The menu bar item works the same as in the default build.

To add them:

- **Widget:** Control-click the desktop, choose **Edit Widgets…**, search for Sleepless, and add **Prevent Sleep** to the desktop or Notification Center.
- **Control:** open Control Center, click **Edit Controls**, search for Sleepless, and add **Prevent Sleep**. You can drag it into the menu bar from there too.

### How they work

The widget extension is sandboxed, so it can't run `pmset` or `sudo`. It only reads the live value from `IOPMrootDomain`, like the menu bar item. Clicking the widget or the control runs an App Intent that macOS delivers to the Sleepless app itself (`allowedExecutionTargets = .main`), and the app changes the setting exactly as its menu does: with the administrator dialog, or without a prompt if **Don’t Ask for Password** is on. As with the menu, macOS may remember the administrator authorization for a few minutes. The intent isn't listed in Shortcuts or Spotlight, and macOS only runs it while your Mac is unlocked.

If Sleepless isn't running, macOS starts it in the background to run the intent. Afterwards macOS asks the app to quit once it's idle; Sleepless declines that request and stays in the menu bar, but any other quit works as before.

Whenever the setting changes, whether from the widget, the control, the menu or Terminal, the running app reloads the widget and the control, so all three stay in step. Without the app running, the widget asks to refresh after 15 minutes, though macOS decides when it actually does.

## Uninstall

In the Sleepless menu, turn **Prevent Sleep** off if you want normal sleep back, and turn **Don’t Ask for Password** off if it’s on. Quit Sleepless, then move the app from Applications to the Trash.

From a source checkout, you can use the uninstall command. It checks that Sleepless has quit and its password-free rule is gone before removing the app.

```bash
make uninstall
```

Removing the app also removes its widget and control.

## Develop

```bash
make test
```

```bash
make run
```

`make icon` regenerates `Resources/AppIcon.icns` from `scripts/make-icon.swift`.

The toggle logic lives in the `SleeplessCore` library, separate from the AppKit UI in `Sleepless`.

The widget build is an Xcode project generated from `project.yml` (`make xcode-project`); it isn't checked in, so regenerate it after adding files. It compiles the same `Sleepless` sources with the `WIDGETS` flag, plus `Sources/SleeplessIntents` (the App Intent, shared by the app and the extension) and `Sources/SleeplessWidgets` (the extension), and links `SleeplessCore` from the Swift package. `make build-widgets` builds it into `build/Widgets/Sleepless.app` without installing. `make build` and `make test` don't touch any of it and still need only the Command Line Tools.

## Website

The [public website](https://sleepless.hostleaf.cloud/) and interactive demo live in [website](website/). To preview them locally with Bun:

```bash
cd website
bun install
bun run dev
```

Cloudflare Pages builds and deploys every push to `main`, including merged pull requests. Branch pushes get a preview deployment and a GitHub check. Pages runs `bun run build` in `website/`, which tests the download handler before building Astro into `dist/`.

Both macOS download buttons use `/downloads/sleepless.dmg`. Cloudflare checks the latest stable GitHub release and streams its uploaded `sleepless.dmg` (or its only DMG if it has a versioned filename). Release lookups are cached for one minute. Attach the distributable installer to a draft release before publishing it. The buttons pick it up without a website deployment.

The site falls back to the bundled universal menu bar app when a release installer is unavailable. To refresh that fallback, run `make download` from the repository root on macOS. The optional desktop widget requires the separate [widget build](#widget-and-control-center).

### Website analytics

The [Sleepless GA4 property](https://analytics.google.com/analytics/web/#/a392586452p569383373/reports/intelligenthome) receives events from the production site after a visitor allows analytics. Visitors can change their choice under **Analytics settings** in the footer. The site sends the six standard `utm_*` campaign fields when their values use letters, digits, dots, underscores, or hyphens. Use campaign labels without personal information.

The Google tag’s destination has `send_page_view` set to `false` because the site sends page views explicitly. Automatic event detection and user-provided data collection are off.

| Journey stage | Events and reporting dimensions |
| --- | --- |
| Arrive from search, a link, a campaign, or directly | `page_view` on the homepage, Guide, and Changelog. Use landing page and session source/medium to compare acquisition paths. |
| Explore features, find install instructions, or read docs | `section_view` when a section heading comes into view, `navigation_click` for links within the site, and `faq_open` for expanded answers. Use Content section, Link placement, and Link target. |
| Try the app controls | `demo_action` for actions in the hero widget, playground, Guide, and Changelog. Use Demo surface, Demo control, and Demo value to see which controls people try. |
| Leave for GitHub or Apple documentation | `outbound_click` with Link placement and Link target. |
| Request the macOS installer | `download_click` from the hero or install section. GA4 counts this key event once per session. |
| Receive the full DMG | `download_complete` counts each full response served by Cloudflare, including direct URLs, in GA4 for browsers that opted in and have an Analytics cookie. Use Link placement to distinguish `hero`, `install`, `site`, and `direct`. |

The [Sleepless website journey exploration](https://analytics.google.com/analytics/web/#/analysis/a392586452p569383373/edit/w88m_YrXSn6ewXqJJ1X63w) has three funnels. **Visit to download** is open so someone arriving at the DMG URL can enter at **DMG transfer completed**. **Demo-assisted download** includes demo use, and **Docs-assisted download** begins with a Guide or Changelog page view. All three end with the completed transfer. The routes can overlap.

Cloudflare’s `sleepless_downloads` Analytics Engine dataset counts full responses even when analytics cookies are absent or declined. Each record contains the link placement, installer source, and byte count. The data contains no browser identifiers. Query the totals with `SELECT blob1 AS placement, SUM(_sample_interval) AS downloads FROM sleepless_downloads GROUP BY placement`. The completion measure covers a single HTTP response that sends the full file. HEAD requests, partial responses, and canceled transfers do not count. Files fetched straight from GitHub fall outside the Cloudflare route. Use the release asset’s GitHub download count for those requests.

To send server-side events to GA4, production needs the encrypted `GA_MEASUREMENT_PROTOCOL_SECRET` binding in Cloudflare Pages. The site never needs the key in a build variable or client-side code.

Add user-facing changes to [CHANGELOG.md](CHANGELOG.md), newest first. The website renders that file at `/changelog/` on every build.
