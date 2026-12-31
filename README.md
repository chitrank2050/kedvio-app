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

You need a Mac with Apple Silicon and macOS 14 or newer. Paste this into Terminal:

```sh
curl -fsSL https://github.com/chitrank2050/kedvio-app/raw/main/scripts/install.sh | sh
```

It downloads the [latest release](https://github.com/chitrank2050/kedvio-app/releases/latest), checks it, puts Kedvio in the Applications folder in your home folder and opens it. If you already have it in the main Applications folder, it is updated there. You also need Claude Code, Codex or OpenCode. In setup, choose the agents to use. **Continue** installs the `kedvio` command in `~/.local/bin` if you don't have it, then shows you each change to your agents' settings before it's made.

An **Update** button appears in the app when there is a new version.

To remove Kedvio, run `~/.local/bin/kedvio uninstall` in Terminal (or `kedvio uninstall`, if you installed the command another way), then quit the app and move it from Applications to the Trash. [Undo and uninstall](https://github.com/chitrank2050/kedvio/blob/main/docs/content/getting-started/undo.md) lists what that removes and what stays.

<details>
<summary>Download it yourself instead</summary>

1. Download `Kedvio.dmg` from the [latest release](https://github.com/chitrank2050/kedvio-app/releases/latest), open it and drag Kedvio to Applications.
2. Open Kedvio. macOS says it can't check the app, because Kedvio isn't registered with Apple. Close that message.
3. Go to **System Settings › Privacy & Security**, scroll down and choose **Open Anyway**. Confirm, and enter your Mac's password if it asks. If the button isn't there, open Kedvio once more and look again.

You can also [build it from source](docs/DEVELOPMENT.md).

</details>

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

Your agents' settings stay as they are until you agree. Before the app turns something on or off for an agent, it lists the files involved. The `kedvio` command then makes exactly that change. If a file was edited in the meantime, you get a new list to look at first.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/review-dark.webp">
  <img src="docs/images/review-light.webp" width="740" alt="The Review changes screen, listing the two files that setting up Codex changes">
</picture>

## What it reads

The app reads Kedvio's own records on your Mac, and two settings files that belong to Claude Code and Codex. If you allow it, it also reads the token counts in your conversation logs, but not what was said. There is no account and no telemetry.

The app asks GitHub for a new version when it opens and once a day, and you can turn that off in **Settings › Updates**. A copy you build with `install-local.sh` never asks. The `kedvio` command goes online when it downloads a tool or checks for a new version. [Storage and privacy](https://github.com/chitrank2050/kedvio/blob/main/docs/content/concepts/storage-and-privacy.md) has the details.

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
