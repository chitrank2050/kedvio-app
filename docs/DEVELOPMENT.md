# Development

## Set up

You need macOS 14 or newer, a Swift 6 toolchain, [Homebrew](https://brew.sh) and the [`kedvio` command](https://github.com/chitrank2050/kedvio#quickstart). Xcode isn't required; its Command Line Tools are enough (`xcode-select --install`).

```sh
sh scripts/setup.sh
sh scripts/install-local.sh
```

`setup.sh` installs the linters you don't have yet and turns on the Git hooks. `install-local.sh` runs the tests, builds the app from scratch, replaces `~/Applications/Kedvio.app` and opens it. Your settings and history stay.

The build copies the one on your `PATH` into the app, so first run can install it; set `KEDVIO_CLI` to use another.

## Scripts

| Command                                                      | What it does                                                        |
| :----------------------------------------------------------- | :------------------------------------------------------------------ |
| `sh scripts/setup.sh`                                        | Installs the missing tools and the Git hooks                        |
| `sh scripts/install-local.sh`                                | Tests, builds, installs and opens the app                           |
| `sh scripts/build-local.sh <folder>`                         | Builds the app into a folder and leaves the installed one           |
| `sh scripts/test.sh`                                         | Tests the app and `install.sh`; `--filter Name` runs some app tests |
| `sh scripts/lint.sh`                                         | Runs every formatting and lint check                                |
| `sh scripts/lint.sh --fix`                                   | Formats every file, then checks                                     |
| `sh scripts/release.sh <version>`                            | Makes the files of a [release](RELEASING.md), and publishes nothing |
| `python3 Tests/check-cli-contract.py "$(command -v kedvio)"` | Checks the command still answers the way the app expects            |

## Formatting and lint

You shouldn't have to think about layout. A commit formats the files in it and adds the result:

| Files                   | Formatted by                           | Checked by                |
| :---------------------- | :------------------------------------- | :------------------------ |
| Swift                   | swift-format, 4 spaces and 140 columns | swift-format, SwiftLint   |
| Markdown, JSON and YAML | Prettier                               | markdownlint for Markdown |
| Shell scripts           | Nothing                                | shellcheck                |
| GitHub workflows        | Prettier                               | actionlint and zizmor     |

A commit also looks for secrets and checks its message. A push runs the tests and checks the branch name. On a public pull request, GitHub runs the tests, the contract check, a build, the linters and the secret scan.

SwiftLint looks for likely mistakes and leaves layout to swift-format. Its rules are in [`.swiftlint.yml`](../.swiftlint.yml). To allow one exception, use `// swiftlint:disable:next <rule>` and say why.

## Test

Tests use [Swift Testing](https://developer.apple.com/documentation/testing). They stand in for the command, the agents and the clipboard, and keep their files and preferences apart from yours, so running them doesn't touch your setup.

- Give every bug you fix a test that fails without the fix.
- Put logic in plain functions and test those. Few tests here open a window.

The contract check is the one test that runs the real command. It works in a throwaway home folder, so it's safe too. Run it after updating the command.

## Debug

Run the app from Terminal to see what it prints:

```sh
~/Applications/Kedvio.app/Contents/MacOS/Kedvio
```

| Variable      | Meaning                                                           |
| :------------ | :---------------------------------------------------------------- |
| `KEDVIO_CLI`  | The `kedvio` file to run                                          |
| `KEDVIO_ROOT` | The folder with Kedvio's records, instead of the one in `Library` |

`KEDVIO_ROOT` changes only where Kedvio keeps its own records. Turning something on still changes your real agents, and the app still saves its preferences in the usual place.

## Common problems

**The build says no CLI was found.** Install the command, or point `KEDVIO_CLI` at one. The app still builds without it, but setup can't install it.

**A commit is stopped.** The output names the check that failed. For a lint error it also gives the rule and the line. A refused message needs the form `fix: what changed`.

**`lefthook: command not found`.** Run `sh scripts/setup.sh`.
