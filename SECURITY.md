# Security policy

## Supported versions

| Version | Supported |
|---|---|
| The latest release | yes |
| Older releases | no |

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's private vulnerability
reporting instead: **Report a vulnerability** on the
[security page](https://github.com/Jackychan122/dsh-launcher/security/advisories/new). It reaches
the maintainers only. You can expect an acknowledgement within a week, and a fix, or an explanation
of why there will be none, in a release after that. If a week has passed without an answer, say so
in an issue that does not tell what the problem is.

Please include the file version of `DSHLauncher.exe` (under Properties, Details), the version of
Windows, and the steps that show the problem.

## Scope

In scope: `DSHLauncher.exe`, `install.ps1`, `uninstall.ps1`, and the workflows under `.github\`.

Out of scope, and where it belongs instead:

- **DeepSeek Harness itself**, to
  [DeepSeek](https://github.com/deepseek-ai/deepseek-harness/security). The launcher starts the
  harness and shows its page; what the harness does with the files and commands it is given is its
  behaviour, the same as `dsh` in a terminal.
- Chrome, Edge, Node.js, npm and Windows, to their makers.

## What is known, and by design

So that nobody spends an evening on these:

- **The launch token is on disk and on a command line.** `data\server.log` holds what `dsh` printed,
  including the one-time token of the launch, and the launcher hands that token to the browser in
  its command line. Any program running as the same user can read both, as it could read anything
  else that user owns. The launcher listens on no port of its own and raises no privileges.
- **Where the server listens is dsh's decision.** The launcher passes a port, and `--no-open`. It
  neither opens the server to the network nor closes it.
- **The window is a browser.** It has a profile of its own, without the extensions of the user's
  usual profile, and it runs as the user. It is not a sandbox around the harness.
- **`DSHLauncher.exe` is not signed.** It is built on the user's machine. The copies in Releases
  are built by GitHub Actions from the tagged commit; this project has no code-signing
  certificate.
- **The quick install runs a script from the `main` branch.** Whoever can push to `main`, or takes
  over a maintainer's account, can run code on every machine that runs the one-liner. Read
  [install.ps1](install.ps1) first, or download a release and build it yourself; the build needs
  nothing but Windows.
