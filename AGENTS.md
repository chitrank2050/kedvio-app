# Kedvio desktop development

Always finish changes to the macOS app with a clean install. Run `sh scripts/install-local.sh` from the repository root. It builds from scratch in a temporary directory, verifies the signature, replaces the user installation, removes the workspace app bundle and launches the installed app.

Use `~/Applications/Kedvio.app` for manual checks and user-facing links. Verify the running executable comes from that bundle and that `.build/Kedvio.app` is absent before reporting completion. Preserve CLI configuration, activity history and user preferences during reinstall.
