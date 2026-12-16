# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- A minimized window is no longer taken for a closed one. Windows reports a minimized window with the
  size of its taskbar button, which the window check did not count as the app window, so the launcher
  stopped the server, and with it whatever the app was running, a few seconds after the window was
  minimized. The behaviour suite now minimizes the window and starts the launcher again.
- A launcher-managed server that is serving is reused however long it has been up. Once it was older
  than the boot timeout it was stopped as one that "never became ready", which is what happened when
  the launcher was started again while its window was minimized. `DSH_LAUNCHER_BOOT_TIMEOUT` lets the
  behaviour suite try this without waiting four minutes.
- A process list that could not be read is no longer taken for "no app window": the launcher looks
  again on its next poll instead of stopping the server.
- A window closed the moment the launcher begins watching it no longer leaves the server running
  as a hidden one. The launcher had seen the window before it began, but did not start from that
  fact: a window gone before the watch's first look was taken for one that never appeared, and two
  minutes later the server was left running. The compatibility check closes the window once the
  launcher says it is watching, and the behaviour suite closes it at that moment.

## [1.0.2] - 2026-12-15

### Added

- `DSH_LAUNCHER_BROWSER` names the browser to show the window in (a path, or `chrome` or `edge`), so
  a machine with both installed can be tried with the other one. The behaviour suite takes a
  `-Browser` for the same reason.

### Fixed

- Closing the app window closes the browser as well. Edge otherwise keeps a background process with
  the app's profile alive, which a relaunch then meets with a window that sometimes never appears.
- Starting the app again while its window is still closing no longer leaves nothing behind. The
  launch adopts the open window only once it has settled, and opens a window of its own when the
  adopted one closes after all. The behaviour suite waits for the settled state, and prints the
  launcher's log and what is still running when a scenario fails.
- The installer test reads the version it expects from `src\AssemblyInfo.cs` instead of naming one.

## [1.0.1] - 2026-12-15

### Fixed

- The scripts run under PowerShell 7 as well as Windows PowerShell. The window probe and the icon
  drawing named a drawing assembly that only Windows PowerShell has; they now take the assemblies
  from the runtime that is there. Found by CI, which runs both.
- The window is given two minutes to appear instead of one: on a busy machine the browser's first
  window took just over a minute. The behaviour suite prints the launcher's log when a scenario
  fails, so that the next such case shows why.

## [1.0.0] - 2026-12-14

### Added

- `DSHLauncher.exe`: starts the `dsh` of the npm package `@deepseek-ai/dsh` as a server, shows it
  in a Chrome or Edge app window, and stops the server when the window is closed. A quick reopen
  reuses the server that is still running; a second start brings the open window to the front.
- Works with any release of DeepSeek Harness without naming one. The entry point and the Node.js
  requirement are read from the installed package; the address is taken from whatever `dsh web`
  prints; an option a release does not know (`--no-open`) is dropped after one refused start; the
  window opens only once the server serves on the address it announced. Verified against
  0.2.2-rc.5, 0.3.0-rc.1 and 0.3.0-rc.2.
- Node.js is taken from the `PATH` when it can run the installed `dsh`, otherwise from the folders
  of nvm-windows, Volta or fnm: the newest one that satisfies `engines.node`.
- `install.ps1` with a Start Menu entry, an optional name and icon, and a build on the machine;
  `uninstall.ps1`, which takes a running app with it when given `-Force`; the options `--quit`,
  `--no-dialogs` and `--help`; and `DSH_LAUNCHER_BROWSER_ARGS`, for a machine whose browser
  window needs an argument of its own.
- Tests: unit tests, a behaviour suite against a double of `dsh web`, a check of the installer and
  the uninstaller, and a compatibility check against real releases. GitHub Actions: CI on every
  push, a weekly check against the `latest` and `next` releases on npm, and releases built from
  `v*` tags.

[Unreleased]: https://github.com/Jackychan122/dsh-launcher/compare/v1.0.2...HEAD
[1.0.2]: https://github.com/Jackychan122/dsh-launcher/releases/tag/v1.0.2
[1.0.1]: https://github.com/Jackychan122/dsh-launcher/releases/tag/v1.0.1
[1.0.0]: https://github.com/Jackychan122/dsh-launcher/releases/tag/v1.0.0
