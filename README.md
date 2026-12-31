<div align="center">
  <img src="docs/images/icon.svg" width="112" height="112" alt="Kedvio">
  <h1>Kedvio for Mac</h1>
  <p><strong>See what your coding agents read, and give them less of it.</strong></p>
  <p>A window and a menu bar panel for Claude Code, Codex and OpenCode.</p>

[Install](#install) · [What you can do](#what-you-can-do) · [Changes](#what-it-changes) · [Privacy](#what-it-reads) · [Docs](docs/README.md)

[![The kedvio command](https://img.shields.io/badge/Command_line-27272a?style=for-the-badge&logo=gnubash&logoColor=white)](https://github.com/chitrank2050/kedvio) [![Support Kedvio on Ko-fi](https://img.shields.io/badge/Support-ff5e5b?style=for-the-badge&logo=kofi&logoColor=white)](https://ko-fi.com/D1D71U581P)

![Platform: macOS 14 on Apple Silicon](https://img.shields.io/badge/platform-macOS%2014%2B%20Apple%20Silicon-52525b?style=flat-square&labelColor=27272a) [![License: MIT or Apache-2.0](https://img.shields.io/badge/license-MIT%20or%20Apache--2.0-52525b?style=flat-square&labelColor=27272a)](#license)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.webp">
  <img src="docs/images/window-light.webp" alt="The Kedvio app, with a week of sample savings on its Overview page">
</picture>

<p align="center"><sub>The Overview page, with sample data.</sub></p>

Agents often read far more than they need: whole files, long logs, the same line over and over. The [`kedvio` command](https://github.com/chitrank2050/kedvio) gives them something shorter. This app sets it up for you, and shows how much was shortened, which tool did it and which agent it was for.

## Install

You need a Mac with Apple Silicon, macOS 14 or newer, and Xcode's Command Line Tools (`xcode-select --install`). There is no download yet, so you build the app yourself.

### 1. Install the command

```sh
curl -fsSL https://github.com/chitrank2050/kedvio/raw/main/scripts/install.sh | sh
```

### 2. Build the app

```sh
git clone https://github.com/chitrank2050/kedvio-app.git
cd kedvio-app
sh scripts/install-local.sh
```

This runs the tests, installs the app at `~/Applications/Kedvio.app` and opens it. Setup then asks which agents to use, and shows you every change before it's made.

To update, run `git pull` and the last line again. Your settings and history stay. To remove it, see [Undo and uninstall](https://github.com/chitrank2050/kedvio/blob/main/docs/content/getting-started/undo.md).

## What you can do

| I want to                                                         | Page                                                                                                                                                                                                                                                                             |
| :---------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| See what was shortened, when and by how much                      | [Activity](https://github.com/chitrank2050/kedvio/blob/main/docs/content/app/activity.mdx)                                                                                                                                                                                       |
| See how large my sessions get                                     | [Context window](https://github.com/chitrank2050/kedvio/blob/main/docs/content/app/context-window.md)                                                                                                                                                                            |
| Turn a tool or MCP server on or off for one agent                 | [Tools, MCP servers and Optimizer](https://github.com/chitrank2050/kedvio/blob/main/docs/content/app/agent-setup.md)                                                                                                                                                             |
| Outline a file, map a repository, or pack files into one document | [Outlines](https://github.com/chitrank2050/kedvio/blob/main/docs/content/guides/outlines.mdx), [maps](https://github.com/chitrank2050/kedvio/blob/main/docs/content/guides/maps.mdx) and [packs](https://github.com/chitrank2050/kedvio/blob/main/docs/content/guides/packs.mdx) |
| Read the full version of a shortened output                       | [Artifacts](https://github.com/chitrank2050/kedvio/blob/main/docs/content/guides/shorter-output.mdx#get-the-original-back)                                                                                                                                                       |
| Find out why something isn't working                              | [Diagnostics](https://github.com/chitrank2050/kedvio/blob/main/docs/content/troubleshooting.md)                                                                                                                                                                                  |

Savings are estimates of text your agents didn't have to read. They [aren't a measure of your bill](https://github.com/chitrank2050/kedvio/blob/main/docs/content/concepts/measurements.md).

## What it changes

Nothing, until you agree. Before the app turns something on or off for an agent, it lists the files involved. The `kedvio` command then makes exactly that change. If a file was edited in the meantime, you get a new list to look at first.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.webp">
  <img src="docs/images/review-light.webp" width="740" alt="The Review changes screen, listing the two files that setting up Codex changes">
</picture>

## What it reads

The app reads Kedvio's own records on your Mac, and two settings files that belong to Claude Code and Codex. If you allow it, it also reads the token counts in your conversation logs, but not what was said. There is no account and no telemetry.

An app you build yourself doesn't go online. The `kedvio` command does when it downloads a tool or checks for a new version. [Storage and privacy](https://github.com/chitrank2050/kedvio/blob/main/docs/content/concepts/storage-and-privacy.md) has the details.

## If something doesn't work

Open **Diagnostics** in the app. It checks the command, your agents and each tool, and names the step that fixes a problem. [Troubleshooting](https://github.com/chitrank2050/kedvio/blob/main/docs/content/troubleshooting.md) covers the common ones. Still stuck? [Open an issue](https://github.com/chitrank2050/kedvio-app/issues).

## Contributing

The app is written in Swift and SwiftUI. To work on it, install [Homebrew](https://brew.sh), then run:

```sh
sh scripts/setup.sh
sh scripts/install-local.sh
```

The first line installs the linters and turns on the Git hooks. [Contributing](CONTRIBUTING.md) has the rest, and [Development](docs/DEVELOPMENT.md) covers building, testing and debugging. To report a security problem, follow the [security page](SECURITY.md) instead of opening an issue.

If Kedvio is useful to you, you can [support its maintenance on Ko-fi](https://ko-fi.com/D1D71U581P).

## License

[MIT](LICENSE-MIT) or [Apache 2.0](LICENSE-APACHE), whichever you prefer. App updates use [Sparkle](https://sparkle-project.org).

Kedvio is an independent project. It isn't affiliated with Anthropic, OpenAI or the makers of the agents and tools it works with.

<p align="center">❤️ Developed by <strong><a href="https://www.chitrankagnihotri.com">Chitrank Agnihotri</a></strong></p>
