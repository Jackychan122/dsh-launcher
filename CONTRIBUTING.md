# Contributing

Thanks for helping. This document is about getting a change built and tested, and about what a
pull request needs to be merged. Questions and bug reports are welcome in
[issues](https://github.com/Jackychan122/dsh-launcher/issues) as well. By taking part you agree to
the [code of conduct](CODE_OF_CONDUCT.md).

## What shapes every change

DSH Launcher is a small Windows program that starts the `dsh` of the npm package
`@deepseek-ai/dsh` as a server and shows it in a browser window. Two rules follow from that:

- **Nothing to install.** The launcher is built with the C# compiler that ships with Windows, from
  source files that need no package, SDK or download, and the rest is PowerShell in the syntax of
  Windows PowerShell 5.1. A dependency is a last resort, and a binary one is not an option: the
  installer builds on any Windows 10/11 machine precisely because there is nothing to fetch.
- **No release of DeepSeek Harness is special.** The launcher runs whatever `dsh` it finds, and it
  has to keep running releases that do not exist yet. So nothing may assume a path, an option or a
  line of output of one version. Read it from the installed package instead, or accept every shape
  it has had, and cover what the code relies on with a test.

## Getting started

You need Windows 10 or 11 on x64. Node.js is needed by the test-suite only; DeepSeek Harness
itself only by the compatibility check.

```powershell
git clone https://github.com/Jackychan122/dsh-launcher.git
cd dsh-launcher
.\build.ps1                               # out\DSHLauncher.exe
.\tests\Invoke-UnitTests.ps1              # a second
.\tests\Invoke-LauncherTests.ps1          # about five minutes; opens and closes real browser windows
.\tests\Invoke-InstallTests.ps1           # about two minutes; the installer and the uninstaller
```

| | |
|---|---|
| `src\` | The launcher, one `.cs` file per concern. `SemVer.cs` and `ServerOutput.cs` are pure logic and are unit-tested. |
| `build.ps1`, `install.ps1`, `uninstall.ps1` | Build; install for the current user; remove it again. |
| `tests\` | The four suites described below. `tests\mock-dsh` is the test double of `dsh web`. |
| `tools\` | `Invoke-Lint.ps1` (PSScriptAnalyzer over every script), `New-Icon.ps1` (draws the icon), and the two scripts the release workflow runs. |

## The four suites

1. **Unit tests**, `tests\Invoke-UnitTests.ps1`. The Node.js range check and the reading of the
   server's output. They compile those two source files together with the tests and take a second.
2. **Behaviour tests**, `tests\Invoke-LauncherTests.ps1`. They run the built `DSHLauncher.exe`
   against the double, on a free port and with a private data directory, so they need no DeepSeek
   Harness and never touch an installation. Real browser windows appear on the desktop while they
   run. `-Scenarios` picks a few.
3. **Installer tests**, `tests\Invoke-InstallTests.ps1`. `install.ps1` and `uninstall.ps1` on a
   scratch installation with Start Menu names of their own: the files and the shortcut, what
   `-Force` does while the app is open, and that uninstalling leaves nothing behind. A real app
   window is opened for that.
4. **Compatibility check**, `tests\Invoke-Compatibility.ps1`. The built launcher against real
   releases, each started from a private `DSH_HOME`: the server boots, the announced address logs
   in, the page is served and drawn in the window, and closing the window stops the server.
   `-Versions latest,next` installs them with npm into a scratch directory; without arguments it
   takes the `dsh` of the machine. Run it when you change `src\ServerLifecycle.cs`,
   `src\Discovery.cs` or `src\ServerOutput.cs`. A weekly workflow runs it against `latest` and
   `next`, so a change in dsh that the launcher cannot read shows up there.

`tools\Invoke-Lint.ps1` runs PSScriptAnalyzer with the repository's rules
(`Install-Module PSScriptAnalyzer -Scope CurrentUser`, once).

## When a release of dsh changes something

`tests\mock-dsh\lib\bin.js` acts as `dsh web`: it prints and accepts what the launcher relies on, as
one of several generations of the real server, chosen with `MOCK_DSH_STYLE`. When a release prints
or accepts something new:

1. Add it as a case to the double.
2. For what is read from the server's output or from `package.json`, add the case to
   `tests\UnitTests.cs`.
3. Add a scenario to `tests\Invoke-LauncherTests.ps1` that fails without your change.
4. Say so in `CHANGELOG.md`, and in the table of releases in both READMEs.

## Conventions

- **C# 5.** The compiler is the one in `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319`, and it
  stops at C# 5: no string interpolation, no `?.`, no `nameof`, no expression-bodied members.
  Warnings are errors.
- **PowerShell 5.1 and 7.** Every script must run under both: no `??`, no ternary operator, no
  `ForEach-Object -Parallel`. `tools\Invoke-Lint.ps1` must pass.
- **Messages are for the person at the screen.** Say what happened, why when it can be known, and
  what to do next. When the server is to blame, quote it: the token in its output is masked.
- **Comments say why**, and what was found to be true of dsh that the code relies on.

## Pull requests

- Fork, work on a branch, and send the change together with its tests. Run the suites the change
  touches, and the lint. A change to `install.ps1` or `uninstall.ps1` needs
  `tests\Invoke-InstallTests.ps1`: they run under `Set-StrictMode`, which finds less by reading
  than by running.
- Write the title as a [Conventional Commit](https://www.conventionalcommits.org) (`fix: …`,
  `feat: …`, `docs: …`, `test: …`, `ci: …`).
- Add a line under `Unreleased` in [CHANGELOG.md](CHANGELOG.md) for a change a user would notice.
- `README.md` and `README.zh-Hant.md` say the same thing in two languages. Change both, or say in
  the pull request that you could not.
- By sending a pull request you agree that your contribution is licensed under the
  [MIT License](LICENSE).
