# Working on Kedvio for macOS

Rules for coding agents and people. [Development](docs/DEVELOPMENT.md) explains the commands, and [Architecture](docs/ARCHITECTURE.md) where things are.

## Finish with a clean install

Always finish changes to the macOS app with a clean install. Run `sh scripts/install-local.sh` from the repository root. It builds from scratch in a temporary directory, verifies the signature, replaces the user installation, removes the workspace app bundle and launches the installed app.

Use `~/Applications/Kedvio.app` for manual checks and user-facing links. Verify the running executable comes from that bundle and that `.build/Kedvio.app` is absent before reporting completion. Preserve CLI configuration, activity history and user preferences during reinstall.

## Checks

- Run `sh scripts/lint.sh --fix` and `sh scripts/test.sh` before a commit. The Git hooks check the files in each commit and run the tests on push; never skip them.
- Give a bug fix a test that fails without it.
- After changing how the app calls the CLI, run `python3 Tests/check-cli-contract.py "$(command -v kedvio)"`.

## Rules for the code

- Change an agent's settings only through the CLI's plan and review. The app never writes those files itself.
- Run the CLI through `KedvioCLI`, which has the time limit, output limit and cancellation.
- Show a missing figure as missing, never as zero, and label estimates as estimates.
- Use the shared colors, type and controls in `Sources/KedvioWorkspace/Shared`. [Design](DESIGN.md) says how they fit together.
- Every control works with the keyboard and has a VoiceOver label. Motion respects Reduce Motion.
- Never put real activity, prompts or paths in tests, docs or pictures. Use invented data.
