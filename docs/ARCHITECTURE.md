# Architecture

Kedvio for macOS is a SwiftUI app (macOS 14, Swift 6, with [Sparkle](https://sparkle-project.org) for app updates) over the `kedvio` CLI, which lives in its own repository.

## Who does what

- **The CLI** detects tools, changes client configuration, records savings and keeps the history.
- **The app** shows what the CLI reports and asks it for changes. It never edits a client's configuration itself.
- **The app goes online for one thing: its own updates.** A released build asks GitHub for a new version when it opens and once a day, unless that is turned off in Settings. A build made with `install-local.sh` never does. The CLI goes online when it checks for updates or installs a tool.

The app looks for the CLI at `~/.local/bin`, `~/.cargo/bin`, `/opt/homebrew/bin` and `/usr/local/bin`, in that order. `KEDVIO_CLI` overrides this for test runs. The build also puts a copy of the CLI inside the app when it finds one, so setup can install it.

## Screens

| Group        | Pages                                                            |
| ------------ | ---------------------------------------------------------------- |
| Insights     | Activity: Overview, Events, Clients, Compression, Context window |
| Integrations | Tools, MCP servers, Optimizer                                    |
| Context      | Map, Pack, Outline, Learn, Artifacts                             |
| System       | Diagnostics, Settings                                            |

Setup takes the window's place on first run. The menu bar panel shows the last seven days and each client.

## Source folders

Everything is one Swift module in `Sources/KedvioWorkspace`; the folders only group files.

| Folder          | What's in it                                                  |
| --------------- | ------------------------------------------------------------- |
| `App`           | The window, sidebar, search, shared state and models          |
| `MenuBar`       | The menu bar panel                                            |
| `Setup`         | Onboarding, Get started, and installing or updating the CLI   |
| `CLI`           | Finding and running the CLI, and the catalogue it returns     |
| `Changes`       | The plan, review and command sheets every change goes through |
| `Activity`      | Overview, Events, Clients and Compression                     |
| `ContextWindow` | The Context window page                                       |
| `Integrations`  | Tools, MCP servers and Optimizer                              |
| `ContextTools`  | Map, Pack, Outline, Learn and Artifacts                       |
| `System`        | Diagnostics and Settings                                      |
| `Shared`        | Theme, type, controls, cards and page parts used across pages |

## Reading

Most pages decode the CLI's `--json` output and refuse a schema they don't know. `KedvioCLI.run` runs every page command with a time limit, an output limit and cancellation; `CoreCatalogue` finds the CLI.

The app reads a few files directly:

| What                          | Where                                            | Code                    |
| ----------------------------- | ------------------------------------------------ | ----------------------- |
| Recorded events               | The CLI's `metrics.jsonl`, under its shared lock | `ActivitySources.swift` |
| Compaction and cache settings | Claude Code's and Codex's settings files         | `ContextTuning.swift`   |

A missing value is shown as missing, never as zero. Token savings are estimates and are labelled that way.

## Changing something

1. The app asks the CLI for a plan (`kedvio manage plan`).
2. The review sheet lists every client and file it touches.
3. Turning it on applies that exact plan once, by its ID.
4. If the plan expired or the files changed since, the app gets a new plan and shows it again.
5. The affected pages read their state again.

Two things don't go through a plan. Setup can install the CLI, and setup, Settings, the sidebar and the menu bar panel can update it, at `~/.local/bin/kedvio`, keeping a backup of the old one. Some page actions run a CLI command directly, such as Pack's Copy and Save. Both export exactly the settings that were previewed.

## Updates

`AppUpdater.swift` hands the work to Sparkle, which fetches the list of versions, checks the download's signature, replaces the app and reopens it. A new version only makes an **Update** button appear in the sidebar, the menu bar panel and Settings; the app itself is downloaded only when the person chooses Install.

Each app includes a CLI. When it is newer than the installed one, and that one is Kedvio's own copy at `~/.local/bin/kedvio`, the same button offers to update it. An app update goes first, because it brings its own CLI.

`build-local.sh` reads these for a release. Without `KEDVIO_FEED_URL` the app has no updater.

| Variable             | Meaning                                  |
| -------------------- | ---------------------------------------- |
| `KEDVIO_APP_VERSION` | The app's version                        |
| `KEDVIO_FEED_URL`    | Where Sparkle reads the list of versions |
| `KEDVIO_UPDATE_KEY`  | The public half of the signing key       |

## Preferences

The app's own preferences (appearance, sidebar, chart choices) are in its user defaults.

## Building and testing

| Command                                                      | What it does                                                                        |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------- |
| `sh scripts/test.sh`                                         | Runs the unit tests; `--filter Name` runs some of them                              |
| `sh scripts/build-local.sh <folder>`                         | Builds the app into a folder                                                        |
| `sh scripts/install-local.sh`                                | Tests, builds from scratch, replaces `~/Applications/Kedvio.app` and opens it       |
| `python3 Tests/check-cli-contract.py "$(command -v kedvio)"` | Checks the installed CLI still answers the way the app expects, in a throwaway home |

Tests write only to one temporary folder and stand in for the CLI, the clients and the clipboard.
