# Security

## Report a problem

Please don't open a public issue. [Report it privately](https://github.com/chitrank2050/kedvio-app/security/advisories/new) instead, with the app version from Settings › About and the steps to reproduce it. Only the latest release gets fixes.

A problem in the `kedvio` command itself belongs in [its own repository](https://github.com/chitrank2050/kedvio/security/advisories/new).

## What the app can do

- It never edits an agent's settings itself. It asks the CLI for a plan, shows you the files involved, and applies that exact plan once you agree.
- It reads the CLI's activity history, and Claude Code's and Codex's settings for compaction and caching. It sends none of it anywhere.
- It goes online only to look for a new version of itself, and you can turn that off in Settings. The CLI goes online when it checks for updates or installs a tool.
- An app update must carry a valid signature from the project's update key, and is installed only when you choose to.
- The app isn't notarized by Apple.

The CLI's own safeguards are in [its security page](https://github.com/chitrank2050/kedvio/blob/main/SECURITY.md).
