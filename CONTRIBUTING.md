# Contributing

Thanks for helping. For anything larger than a small fix, open an issue first so we can agree on the approach.

## Set up

You need macOS 14 or newer and a Swift 6 toolchain. [Architecture](docs/ARCHITECTURE.md) explains how the app is put together, and [Design](DESIGN.md) how it should look.

```sh
brew install swiftlint shellcheck gitleaks lefthook
lefthook install
sh scripts/install-local.sh
```

The last command runs the tests, builds the app and opens it. The hooks also use Node.js for the Markdown and commit message checks.

## Before a pull request

```sh
xcrun swift-format format -i -r -p Sources Tests Package.swift
swiftlint lint --strict
sh scripts/test.sh
python3 Tests/check-cli-contract.py "$(command -v kedvio)"
```

- Add a test for a bug you fix.
- For a visible change, add a picture. Check light and dark, and use the page with the keyboard.
- Change an agent's settings only through the CLI's plan and review.
- Show a missing figure as missing, never as zero.

## Commits and branches

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/), such as `fix(app): keep the last list when a refresh fails`. Name branches `feat/…`, `fix/…`, `docs/…` or `chore/…`.

## License

By contributing, you agree that your work is licensed under both the [MIT License](LICENSE-MIT) and the [Apache License 2.0](LICENSE-APACHE).
