# Changelog

What changed for people who use the app. The part for a version is shown on its release page and in the app's update window.

## 0.1.2

Fixes for setting Kedvio up for the first time. The `kedvio` command is still version 0.5.12.

- Setup finds agents you installed from the command line but haven't opened yet. Before, they could show as "Not on this Mac".
- If Terminal can't find `kedvio` after setup, Kedvio shows a line you can copy to fix it.

## 0.1.1

The app itself is the same. It comes with version 0.5.12 of the `kedvio` command, which you can install from the app.

- If a tool doesn't run after an update, Kedvio goes back to the version that worked.
- Activity from sandboxed agents is counted once, even if Kedvio stopped halfway through saving it.
- OpenCode keeps running if you deleted the `kedvio` command by hand.

## 0.1.0

The first release of Kedvio for Mac.

- See how much your tools shortened for Claude Code, Codex and OpenCode, by day, tool and agent.
- Turn tools, MCP servers and the Optimizer on or off, and look at the files involved before anything changes.
- See how large your sessions get, and outline, map or pack your code.
- Update the app and the `kedvio` command with a button.
