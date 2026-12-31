# Contributing

Thanks for helping. For anything larger than a small fix, open an issue first so we can agree on the approach.

## Set up

You need macOS 14 or newer, a Swift 6 toolchain, [Homebrew](https://brew.sh) and the [`kedvio` command](https://github.com/chitrank2050/kedvio#quickstart).

```sh
sh scripts/setup.sh
sh scripts/install-local.sh
```

The first command installs the linters and turns on the Git hooks. The second runs the tests, builds the app and opens it. [Development](docs/DEVELOPMENT.md) has the details, [Architecture](docs/ARCHITECTURE.md) explains how the app is put together, and [Design](DESIGN.md) how it should look.

## Before a pull request

```sh
sh scripts/lint.sh --fix
sh scripts/test.sh
```

The hooks cover the same ground: a commit formats and checks the files in it, and a push runs the tests.

- Add a test for a bug you fix.
- For a visible change, add a picture. Check light and dark, and use the page with the keyboard.
- Change an agent's settings only through the CLI's plan and review.
- Show a missing figure as missing, never as zero.

## Commits and branches

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/), such as `fix(app): keep the last list when a refresh fails`. Name branches `feat/…`, `fix/…`, `docs/…` or `chore/…`.

## License

By contributing, you agree that your work is licensed under both the [MIT License](LICENSE-MIT) and the [Apache License 2.0](LICENSE-APACHE).
