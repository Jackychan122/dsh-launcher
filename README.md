# DSH Launcher

[![CI](https://github.com/Jackychan122/dsh-launcher/actions/workflows/ci.yml/badge.svg)](https://github.com/Jackychan122/dsh-launcher/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Jackychan122/dsh-launcher)](https://github.com/Jackychan122/dsh-launcher/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Run the Node.js version of [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) as a Windows app.**

[繁體中文說明](README.zh-Hant.md)

<img src="docs/splash.png" alt="The DSH Launcher splash window" width="520">

DSH Launcher starts the `dsh` web server from the npm package on your machine, shows it in a
standalone window without an address bar, and stops the server again when you close that window.
Press the Windows key, type its name, press Enter: an app, running on Node.js.

## Why not just use the desktop app?

DeepSeek Harness comes in two forms. The official desktop app wraps the harness in Electron: a
bundled runtime inside an application that carries its own browser engine. And there is the npm
package `@deepseek-ai/dsh`, which runs the same harness straight on Node.js.

This project starts from a preference for the second form, which is, in the maintainers'
experience, the quicker and lighter of the two. Your machine may tell a different story, and no
benchmarks are published here. What does not depend on the machine is this:

| | Official desktop app | DSH Launcher |
|---|---|---|
| What runs the harness | a runtime bundled inside an Electron app | `@deepseek-ai/dsh` from npm, on **your Node.js** |
| Window | Electron | a Chrome or Edge app window |
| What you add to the machine | a desktop application | one `.exe` under 200 KB, compiled on your machine |
| Updates | desktop releases | any npm release, pre-releases included |
| Needs Node.js and npm | no | yes |

- **Nothing comes between the runtime and the app.** The launcher is a single small program. There
  is no Electron shell and no bundled browser engine to download, launch and keep in the picture:
  the window is drawn by a browser that is already installed.
- **You choose the release.** `npm install -g @deepseek-ai/dsh@next` is all it takes to move to a
  pre-release, or back. The launcher always uses whatever `dsh` it finds installed.
- **No release is built in.** The launcher names no version of DeepSeek Harness. It reads the entry
  point and the Node.js requirement from the installed package, takes the address from whatever
  `dsh web` prints, and puts up with options that older releases did not have. A release published
  after this launcher is meant to work without an update; a weekly check against the `latest` and
  `next` releases on npm says whether they still do.
- **It survives your Node.js setup.** The launcher uses the Node.js on your `PATH` when the
  installed `dsh` can run on it, and otherwise the newest installed one that can. It looks through
  nvm-windows, Volta and fnm as well, so switching versions afterwards does not break the app.
- **Nothing is hidden.** The harness lives in `node_modules`, its settings and sessions stay in
  `%USERPROFILE%\.dsh`, and every launch is written to a plain-text log.

The desktop app is the better choice when you do not want to install Node.js and npm, or when you
prefer a conventional installer.

## What one launch does

1. **Start.** Runs `dsh web` with `node` (no console window) and shows a splash until the server
   has announced its address and is serving on it.
2. **Show.** Opens that address in Chrome or Edge in app mode: no address bar, no tabs, its own
   browser profile.
3. **Watch.** When the window is closed, stops the server and everything it started.

A window that is only minimized counts as open: the server keeps running, and starting the launcher
again brings the window back.

Closing the window does not stop the server on the spot; that follows two to four seconds later.
Reopening inside that time reuses the server, and the window is back in about three seconds.

## Requirements

- Windows 10 or 11 on x64. No administrator rights are needed.
- [Node.js](https://nodejs.org) in a version that the installed `dsh` asks for, and the harness itself:

  ```powershell
  npm install -g @deepseek-ai/dsh
  ```

- Google Chrome or Microsoft Edge.

## Install

### Quick

Open PowerShell and run:

```powershell
& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/Jackychan122/dsh-launcher/main/install.ps1').Content))
```

This fetches the sources of the latest release, compiles `DSHLauncher.exe` on your machine with the
C# compiler that ships with Windows, and adds **DSH Launcher** to the Start Menu. Nothing is
installed outside your own user profile. As with anything you run from the web, read
[install.ps1](install.ps1) first if you want to know exactly what it does.

### Options

| Parameter | Default | Meaning |
|---|---|---|
| `-InstallDirectory` | `%LOCALAPPDATA%\Programs\DSH Launcher` | Where the files go. |
| `-AppName` | `DSH Launcher` | The name in the Start Menu, and what Windows search matches. |
| `-IconPath` | the project's icon | Any `.ico` file of your choice. |
| `-NoShortcut` | off | Install without a Start Menu entry. |
| `-Version` | the latest release | The release to install. Only used when the script runs on its own. |
| `-Force` | off | Replace an installation that is running. |

### From a clone

```powershell
git clone https://github.com/Jackychan122/dsh-launcher.git
cd dsh-launcher
.\install.ps1
```

### Portable

```powershell
.\build.ps1        # out\DSHLauncher.exe
```

The `.exe` needs nothing next to it. Copy it anywhere and run it; its data goes into a `data`
folder beside it. [Releases](https://github.com/Jackychan122/dsh-launcher/releases) has a prebuilt
copy as well, for anyone who would rather not build it.

## Use

| | |
|---|---|
| Start | Press the Windows key, type the app's name, press Enter. |
| Start again while it is open | Brings the window to the front. Nothing else. |
| Quit | Close the window. The server stops a few seconds later. |

Command-line options of `DSHLauncher.exe`:

| Option | Meaning |
|---|---|
| `--quit` | Stop the background server and exit. |
| `--no-dialogs` | Never show message boxes; errors go to `data\launcher.log`. |
| `--help` | Show this list. |

The browser window is a real browser, with a profile of its own. Do not treat it as a place to
browse: it runs as you, and without the extensions that protect you elsewhere.

## How it works

- **The server is `dsh` itself.** The launcher runs the script behind the package's `dsh` command
  with `web --port 3080 --no-open`, and watches the output for the address on the line that dsh
  labels `dsh web:`. In current releases that address carries a one-time token, which the browser
  exchanges for a session cookie, so the launcher never handles the cookie itself.
- **Announced is not the same as serving.** Older releases print their address before they have
  finished booting. The launcher opens the window only once the server accepts a connection on that
  address. A server that dies in between, as a release that cannot start on your machine does, is
  reported with its last lines of output rather than opened as an error page.
- **What depends on a release is read, not assumed.** The entry point comes from the package's
  `package.json`. The address line is read leniently: with or without a token, with or without a
  LAN address after it, before or after lines about other entry points. `--no-open` is passed
  because every release for a long time has accepted it, but it is not taken for granted: a server
  that refuses the flag is started once more without it, and the launcher remembers that for that
  release.
- **The window is app mode.** Chrome or Edge is started with `--app=<url>` and a `--user-data-dir` of
  its own. That is what makes the window a bare page, and what lets the launcher tell its processes
  apart from every other browser window on the machine.
- **One lock around the server.** Starting, adopting and stopping the server all happen while
  holding one mutex. That is what makes a quick close-and-reopen safe: a second launch waits, or
  reuses the server that is still running, instead of racing it.
- **A server that is still booting is adopted.** The launcher knows the server by the process it
  recorded, not only by the port, so a launch during the boot of the previous one waits for it
  rather than starting a second server that would die on the port.
- **Node.js is found, not assumed.** What a `node.exe` is, is what it answers to `--version` (a
  version manager may put a shim of its own under that name on the `PATH`). Whether it can run the
  installed `dsh` is decided by the `engines.node` range of its `package.json`, read the way npm
  reads it.

### Settings

Defaults are right for a normal install. These environment variables exist for unusual setups and
for the test-suite:

| Variable | Default | Meaning |
|---|---|---|
| `DSH_LAUNCHER_PORT` | `3080` | Port for the server. |
| `DSH_LAUNCHER_DSH_BIN` | found through npm | The dsh to use: its folder, its `package.json`, or the script behind its `dsh` command. |
| `DSH_LAUNCHER_BROWSER_ARGS` | none | More arguments for the browser window, appended to the launcher's own, for a machine that needs one: `--disable-gpu`, `--force-device-scale-factor=1.25`. |
| `DSH_LAUNCHER_BROWSER` | Chrome, or Edge when Edge is the default | The browser to show the window in: a path, or `chrome` or `edge`. |
| `DSH_LAUNCHER_DATA` | `<exe folder>\data` | Where logs, the pid file and the browser profile live. |
| `DSH_LAUNCHER_BOOT_TIMEOUT` | `240` | Seconds a server may take to come up. For the test-suite. |

## DeepSeek Harness releases

Nothing in the launcher names a release of DeepSeek Harness, so it is tried against the real ones.
This is what [`tests\Invoke-Compatibility.ps1`](tests/Invoke-Compatibility.ps1) found on one
machine, with each release installed fresh and started from an empty home. A
[weekly check](https://github.com/Jackychan122/dsh-launcher/actions/workflows/compat.yml) repeats
it for the `latest` and `next` releases on npm.

| Release | npm tag | Node.js it asks for | Result |
|---|---|---|---|
| 0.3.0-rc.2 | `next` | `^24.22.3 \|\| >=26.13.1` | works |
| 0.3.0-rc.1 | `latest` | `^24.22.3 \|\| >=26.13.1` | works |
| 0.2.2-rc.5 | | `>=24.9.0` | works |
| 0.1.0-rc.2 | | (none) | does not start, with or without the launcher: installed today, a dependency of that release resolves to a version it cannot import |

*Works* means that, from an empty home: the server starts; the address it announces logs the
browser in; the page is served and drawn in the window; and closing the window stops the server.
The launcher reports the last row as "The DeepSeek Harness server stopped during startup", with
what the server said.

What `dsh web` has printed and accepted over its releases is covered by the test-suite as well,
through its [double](tests/mock-dsh/lib/bin.js): the 0.1.0 generation, which prints its address
with a LAN address after it and has no token; the releases from 0.2.3 on, which print a line per
entry point; a release that prints its address before it serves; and one that dies while booting.

A release that changed its output or its options in a way the launcher cannot read ends with "The
DeepSeek Harness server stopped during startup" or "did not become ready", followed by the
server's last lines. Please [report it](https://github.com/Jackychan122/dsh-launcher/issues/new?template=bug_report.yml)
with those lines: the fix is usually one more case in the double and a few lines in the launcher.

## Troubleshooting

Start with the two logs in the data directory: `launcher.log` (what the launcher did, and why it
stopped) and `server.log` (what `dsh` printed).

| Symptom | Cause and fix |
|---|---|
| "The DeepSeek Harness npm package (@deepseek-ai/dsh) was not found" | `dsh` is not installed where npm puts global packages. Run `npm install -g @deepseek-ai/dsh`, or set `DSH_LAUNCHER_DSH_BIN`. |
| "DeepSeek Harness is installed, but its entry point was not found" | The package is broken, or its `package.json` names a script that is not there. Install it again. |
| "Node.js was not found." | There is no `node.exe` on the `PATH` or in a version manager's folder. Install Node.js. |
| "The newest installed Node.js is x.y.z. DeepSeek Harness V asks for Node.js R." | None of the installed Node.js versions satisfies the `engines.node` range in dsh's `package.json`. Install one that does (`nvm install <version>`), or use a `dsh` made for the Node.js you have. |
| "The DeepSeek Harness server stopped during startup." | `dsh` started and died. Its last lines of output are in the message and in `server.log`: read them. That is a problem of the release on your machine (a plugin it cannot load, a Node.js it cannot run on), and `dsh web` in a terminal shows the same. |
| "DeepSeek Harness did not become ready within N seconds." | The server never announced its address, or never served on it. `server.log` says where it stopped. |
| "Port 3080 is already used by another program" | Something else listens on that port. Stop it, or set `DSH_LAUNCHER_PORT`. |
| The window shows "Unauthorized" or "This site can't be reached" | The server went away under the window while you used it. Start the launcher again: it closes the dead window and starts over. |
| Two buttons in the taskbar when pinned | The pinned button is the launcher's; the running window belongs to the browser. This is a limitation of using an existing browser instead of a bundled one. |

To update DeepSeek Harness, use npm. To update the launcher, run `install.ps1` again. To remove it:

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\DSH Launcher\uninstall.ps1"
```

Close the app before you uninstall: while it is open, the script refuses, unless you add `-Force`,
which stops the app, its server and its window first. Uninstalling never touches `dsh` or
`%USERPROFILE%\.dsh`.

## Security notes

- The launcher asks for a port and nothing else, so where the server listens is dsh's decision. The
  releases in the table above listen on `127.0.0.1`, and let a browser in only with the one-time
  token of their launch. Releases up to 0.1.0 had no token and printed a LAN address of their own
  next to the local one: treat those as open to the network.
- `data\server.log` contains the launch token of the running server, and the launcher hands that
  token to the browser on its command line. Either can be read by any program that runs as you. Do
  not share the log while the app is open. `launcher.log` has the token masked.
- `DSHLauncher.exe` is not signed, because it is built on your machine. A prebuilt copy from
  Releases may trigger SmartScreen; building it yourself does not.
- Everything the harness does while you use it, it does as your user. That is true of `dsh` in a
  terminal as well; the window does not change it.
- The quick install runs a script from this repository's `main` branch. Read [install.ps1](install.ps1)
  first, or download a release and build it yourself; the build needs nothing but Windows.

## Contributing

Bug reports and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). The build needs
nothing but Windows itself, and the test-suite runs without DeepSeek Harness installed.

## Trademark and license

DSH Launcher is an unofficial, community project. It is not affiliated with, endorsed by or
supported by DeepSeek. "DeepSeek Harness" and the DeepSeek logo belong to their owner; the project
uses the abbreviation "DSH", as DeepSeek's brand guidelines ask of third-party projects, and ships
none of their artwork. Its icon is original. To give your own install the official look, pass
`-AppName` and `-IconPath` to `install.ps1` with an icon you are entitled to use.

The code is released under the [MIT License](LICENSE).
