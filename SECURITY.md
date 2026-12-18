# Security Policy

Molarchy deletes files on users' machines and runs a small privileged helper
(`cli/lib/molarchy-root`) via `sudo` or `pkexec`, so we treat security and
data-loss bugs seriously.

## Reporting a vulnerability

**Please do not open a public GitHub issue for security vulnerabilities.**

Instead, report them privately using GitHub's
[Private Vulnerability Reporting](https://github.com/guzhane/molarchy/security/advisories/new)
for this repository.

Please include:
- A clear description of the issue and its impact (e.g., privilege escalation,
  symlink traversal, whitelist bypass, unintended deletion).
- Steps to reproduce, ideally with `--dry-run` or a throwaway `$HOME`.
- Your `molarchy version` and Arch / Omarchy environment details.

## Scope

Issues of particular interest include:
- Privilege escalation or argument/environment injection in `cli/lib/molarchy-root`.
- Bypasses of path checks, symlink handling, or whitelist enforcement in `cli/lib/safety.sh`.
- Unintended deletion of user data, package-owned files, or protected paths.
- Command injection via untrusted filenames, package names, or config files.
