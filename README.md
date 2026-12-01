# IVOL Bar

**Keep the menu bar useful. Hide the middle, keep both sides visible.**

[Русская документация](README.ru.md) · [Download](https://github.com/oiv-an/IVOLBar/releases/latest) · [Report an issue](https://github.com/oiv-an/IVOLBar/issues) · [MIT license](LICENSE)

IVOL Bar is a small, open-source macOS menu bar utility written in Swift and Objective-C with AppKit. Arrange icons using the standard Command-drag gesture: whatever you collect between the two markers stays visible, everything else is hidden.

```text
Hidden icons    │    Always visible    ‹    Hidden icons
```

> **Experimental — macOS 27, Apple Silicon.** Tested on macOS 27.0.1 (arm64). IVOL Bar uses an undocumented Apple framework. macOS updates can break it. The first release is ad-hoc signed, **not Developer ID signed or notarized**. It is not an App Store application.

## Reset

Right-click the arrow → **«Сбросить настройки и расстановку IVOL Bar…»** → **«Сбросить»**. Cancel leaves preferences unchanged.

Reset releases hiding, clears IVOL Bar preferences and historical lists, and recreates the divider and arrow under fresh internal names so macOS places them as far left as it allows, as on a first launch. Icons of other applications are arranged by macOS and are not moved; permissions, the login item and diagnostic logs are kept.

Then Command-drag the icons you want to keep between the divider │ and the arrow. Choose **«Закончить расстановку»** when done. Auto-hide stays paused across restarts until arrangement is finished or explicitly cancelled; afterward it is enabled with a five-second delay.

## Features

- Keep the icons between the divider and the arrow; hide everything outside that zone. The submenu **«Между │ и стрелкой»** can invert this, so the zone becomes the hidden group instead.
- Click the arrow to collapse or expand.
- Optional auto-hide after the pointer leaves the menu bar: 3, 5, 10 or 30 seconds.
- Native menu bar icons: no separate replacement panel.
- No account, network service, analytics or external package dependencies.
- Local diagnostics and safe release of the visibility restriction when the application quits.

## Requirements

|                      | Requirement                                                                                  |
| -------------------- | -------------------------------------------------------------------------------------------- |
| Runtime              | macOS 27 or later; only 27.0.1 has been verified                                             |
| Release architecture | Apple Silicon / arm64; Intel is not tested or shipped                                        |
| Permission           | Accessibility access to read menu bar icon positions                                         |
| Build                | Xcode Command Line Tools with the macOS 27 SDK, Swift 6.4 toolchain, Clang, Python 3 and zsh |

Older macOS versions are not supported. Availability of the private framework is checked at runtime, but that does not guarantee compatibility with future macOS releases.

## Install the release

1. Download `IVOL-Bar-0.1.5-macOS-arm64.zip` and its `.sha256` file from [Releases](https://github.com/oiv-an/IVOLBar/releases/latest).
2. Optionally verify the archive in the download folder:

   ```sh
   shasum -a 256 -c IVOL-Bar-0.1.5-macOS-arm64.zip.sha256
   ```

3. Unzip it and move **IVOL Bar.app** into **Applications**. Do not run it directly inside the downloaded archive or keep multiple running copies.
4. Open the app. Releases from 0.1.5 on are signed with a Developer ID and notarized, so macOS opens them without extra confirmation.
5. Grant **IVOL Bar** access in **System Settings → Privacy & Security → Accessibility**. The menu item **Разрешить управление интерфейсом…** opens that pane directly. The permission is bound to the app's signature: when you replace an older ad-hoc build, remove its stale entry with **−** and add `/Applications/IVOL Bar.app` again with **+**.
6. Arrange the markers and icons as described below. **Auto-hide is off for a new profile**, so you can arrange icons first; turn it on in the menu when ready.

The app installs a user LaunchAgent `pro.ivol.bar` that starts it at login and restarts it after a crash, so it keeps working after a macOS update reboot. Turn this off with **Запускать при входе** in the menu, or remove it manually:

```sh
launchctl bootout gui/$(id -u)/pro.ivol.bar
rm ~/Library/LaunchAgents/pro.ivol.bar.plist
```

## Build from source

Install Apple's Command Line Tools if needed:

```sh
xcode-select --install
```

Check that your selected toolchain provides the macOS 27 SDK and Swift 6.4:

```sh
xcrun --show-sdk-version
xcrun swiftc --version
```

Then clone and build:

```sh
git clone https://github.com/oiv-an/IVOLBar.git
cd IVOLBar
/bin/zsh build.sh
```

The output is `build/IVOL Bar.app`. The script compiles the sources, creates the application bundle, applies an **ad-hoc signature by default**, and verifies it. It does not install, launch, modify preferences, or request permissions. No Homebrew, Swift packages or Xcode project is needed.

### Install your build

Quit any running IVOL Bar through its menu before replacing it. Then, from the project directory:

```sh
ditto 'build/IVOL Bar.app' '/Applications/IVOL Bar.app'
open '/Applications/IVOL Bar.app'
```

If your account cannot write to Applications, use Finder's normal authorization prompt rather than changing directory permissions.

### Signing and output directory

For a stable local signing identity already present in your Keychain:

```sh
IVOL_SIGN_IDENTITY='Your Code Signing Identity' /bin/zsh build.sh
```

To build into a separate directory:

```sh
IVOL_BUILD_DIR="$PWD/build/custom" /bin/zsh build.sh
```

A self-signed development certificate does **not** make downloads trusted on other Macs. Never commit private keys or certificates. Changing signing identity, or replacing an ad-hoc build, can require granting Accessibility permission again. Use the same identity for local builds and releases so the permission survives in-app updates.

### Package a release locally

On an Apple Silicon Mac with the required toolchain:

```sh
/bin/zsh scripts/package-release.sh   # ad-hoc ZIP + SHA-256 in dist/0.1.5/, nothing installed
/bin/zsh scripts/release.sh           # Developer ID + notarized ZIP for the in-app updater
```

`scripts/release.sh` needs your own Developer ID identity (`IDENTITY`) and a `notarytool` keychain profile (`NOTARY_PROFILE`). Publishing is a separate manual step. See [release checklist](docs/RELEASING.md).

## Usage

**Between │ and the arrow: keep visible. Outside: hide.** Both markers are boundaries and their order does not matter. No membership list needs saving. To invert the rule, use **«Между │ и стрелкой» → «Скрывать»**: then the zone holds the icons you want hidden and everything outside stays visible.

1. Expand using the arrow. For timer-free arrangement, choose **Настроить группу по расположению…**.
2. Hold **⌘ Command** and drag important icons **between │ and the arrow**.
3. Move the icons you want hidden outside that zone. Both markers can be dragged with Command too.
4. Click the arrow, or **Закончить расстановку** (Finish arranging) if configuring. Identified third-party applications on the left are hidden; system items and IVOL Bar remain allowed.
5. Click the divider, or right-click the arrow, to open the menu:
   - **Показать всё** — Show all.
   - **Автоскрытие после ухода мыши** — Auto-hide after the pointer leaves.
   - **Задержка** — Delay: 3, 5, 10 or 30 seconds; default 5.
   - **Между │ и стрелкой** — What the zone means: **«Оставлять видимыми»** (default) or **«Скрывать»**.
   - **Запускать при входе** — Start at login (LaunchAgent `pro.ivol.bar`); on by default.
   - **Проверить обновления…** / **Обновить до x.y.z…** — Check for updates, or open the release notes of the version already found.
   - **Разрешить управление интерфейсом…** — Open the Accessibility pane; shown only while the permission is missing.
   - **Как пользоваться** — Instructions.
   - **Открыть диагностику** — Open local diagnostics.
   - **Перезапустить IVOL Bar** — Restart.
   - **Завершить IVOL Bar** — Quit.

The application UI currently uses Russian labels; this guide includes their English equivalents.

Auto-hide waits while the pointer is in a menu bar, a mouse button or Command is held, or IVOL Bar's own menu is open. Hovering does not expand the group. If hiding fails, the preference stays enabled and automatic retry waits at least 30 seconds. Manual retry remains available.

Exiting or relaunching a known application does not expand the group. A new application, sleep/wake or display change releases the restriction for safety. After displays settle, membership is recalculated from expanded positions; historical membership is not applied. Diagnostic mode deliberately expands after five seconds and is not intended for normal use.

## How it works and limitations

IVOL Bar reads hosted geometry from MenuBarAgent using Accessibility, identifies the divider and the arrow by their different widths, and uses private MenuBarClientCore to restrict applications whose icons fall outside the zone between them.

Important limitations:

- **Apps must run from /Applications.** macOS 27 matches allowed apps by their LaunchServices registration. An app running from another location (a VS Code extension folder, Xcode DerivedData, a build directory) is hidden even when its icon sits inside the zone. IVOL Bar lists such apps in its menu. Copy the app to /Applications and launch it from there.
- **Per application, not per individual icon.** If any icon is inside the zone, the whole application remains visible.
- System menu items are requested to remain visible; private system behavior may still differ between macOS versions.
- Membership is calculated before each collapse from marker positions, without installation-path bindings. Old membership preferences are retained but ignored. The private macOS mechanism can still hide a conflicting application copy outside the group; expand to access it. Moving icons does not resolve system duplicate-copy conflicts.
- Compatibility is not universal. Unexpected disappearing icons have been observed with some third-party utilities, including noTunes. Do not depend on IVOL Bar to keep a critical control visible without checking it yourself.
- Independent per-display hiding is not supported. Membership comes only from the menu bar with the most detected items. Other displays do not veto selection, but the system restriction applies globally. Unknown geometry on the selected display excludes an application. IVOL Bar does not restore other applications' physical icon order.
- IVOL Bar protects its own open menu from auto-hide; arbitrary third-party menus are not guaranteed to be protected.
- Private API success and retained Accessibility nodes do not prove what is visible. Always visually inspect your layout after installation or a macOS update.

Use **Show all** or quit IVOL Bar to release its visibility restriction. Do not run multiple menu bar hiding utilities simultaneously while diagnosing an issue.

## Troubleshooting

| Symptom                                 | What to check                                                                                                         |
| --------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| Nothing hides                           | Accessibility permission; third-party icons present outside the zone between │ and the arrow; last error in the menu  |
| Auto-hide does not run                  | Enable it in the menu; move the pointer away; release mouse/Command; close the app's menu; allow the configured delay |
| Icons unexpectedly disappear            | Is the app running from /Applications? Check the warning in IVOL Bar's menu; then duplicate installations             |
| Permission stopped working after update | Keep the same app path and signing identity where possible; re-enable Accessibility in System Settings if necessary   |
| Build fails after moving the project    | Select the correct SDK/toolchain and use a fresh output directory; compiler caches can contain absolute paths         |
| A download is blocked                   | Review the unnotarized-release warning; use macOS's per-app Open Anyway only if you trust it, or build locally        |

Local logs are in **Library/Logs/IVOLBar.log inside your user folder**. Preferences use the domain `pro.ivol.bar`; icon placement is managed by macOS and the owning applications. Logs may include application names, paths and icon coordinates. **Redact personal data before attaching diagnostics to an issue.** IVOL Bar does not upload them.

## Update and uninstall

**Update:** IVOL Bar checks [Releases](https://github.com/oiv-an/IVOLBar/releases/latest) once a day and shows the release notes. **Обновить и перезапустить** downloads the archive, verifies its bundle identifier and version, replaces the app in place and relaunches it. **Проверить обновления…** checks on demand. Preferences and icon arrangement are kept. Manual updates still work: quit IVOL Bar, replace the app in Applications, open it again.

**Uninstall:** quit IVOL Bar, remove its LaunchAgent (`launchctl bootout gui/$(id -u)/pro.ivol.bar` and `rm ~/Library/LaunchAgents/pro.ivol.bar.plist`), then move the app from Applications to Trash. Existing preferences and local logs are intentionally retained; uninstalling does not reset other applications' icon positions.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Small, focused fixes and compatibility reports are welcome. This is an experimental utility, not a promise of support for every macOS configuration.

## License and references

[MIT](LICENSE) © 2026 Ivan Olyansky. Apple frameworks are system components and are not redistributed.

Related research into macOS 27 menu bar behavior: [Pelmet FAQ](https://github.com/fif7y/pelmet/blob/main/docs/FAQ.md), [Stash design notes](https://github.com/brentc22/stash/blob/main/docs/superpowers/specs/2026-09-22-stash-design.md), and [Ice-2 prototype](https://github.com/teddychan/ice-2/blob/main/scripts/macos27-prototype.m). These links are references, not endorsements or compatibility guarantees.
