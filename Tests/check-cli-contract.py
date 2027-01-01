"""Verify the workspace's catalogue and preview contracts without touching real client state."""

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path


def check(executable: Path, root: Path, transaction: bool) -> None:
    codex = root / ".codex"
    codex.mkdir()
    environment = dict(
        os.environ,
        HOME=str(root),
        CODEX_HOME=str(codex),
        KEDVIO_ROOT=str(root / "state"),
        XDG_CONFIG_HOME=str(root / "config"),
        XDG_DATA_HOME=str(root / "data"),
        XDG_CACHE_HOME=str(root / "cache"),
        npm_config_cache=str(root / "npm"),
        npm_config_userconfig=str(root / "npmrc"),
    )

    def core(*arguments: str, expected_exit: int = 0) -> dict:
        result = subprocess.run(
            [executable, "manage", *arguments, "--json"],
            env=environment,
            text=True,
            capture_output=True,
            timeout=120 if transaction else 20,
        )
        assert result.returncode == expected_exit, (arguments, result.returncode)
        response = json.loads(result.stdout)
        assert response["schema"] == 1
        return response

    catalogue = core("query", "--kind", "tools")
    context7 = next(tool for tool in catalogue["data"]["tools"] if tool["id"] == "context7")
    assert "install-tool" in context7["supported_actions"]
    assert "remove-tool" not in context7["supported_actions"]

    native = next(tool for tool in catalogue["data"]["tools"] if tool["id"] == "ponytail")
    assert native["requires_client_executable"] and "install-tool" in native["supported_actions"]
    client_executable = root / "codex"
    marker = root / "client-was-run"
    client_executable.write_text('#!/bin/sh\ntouch "$(dirname "$0")/client-was-run"\nexit 99\n')
    client_executable.chmod(0o700)
    native_preview = core(
        "plan", "--action", "install-tool", "--tool-id", "ponytail",
        "--managed-client", "codex", "--client-executable", str(client_executable),
    )
    assert native_preview["request"]["client_executable"] == str(client_executable)
    assert native_preview["request"]["clients"] == ["codex"]
    assert any(effect["path"] == str(client_executable) for effect in native_preview["effects"])
    assert not marker.exists(), "Preview executed the selected client"

    preview = core(
        "plan", "--action", "install-tool", "--tool-id", "context7", "--managed-client", "codex"
    )
    assert preview["request"]["clients"] == ["codex"]
    assert preview["request"]["tool_id"] == "context7"
    assert preview["effects"]
    for effect in preview["effects"]:
        if effect["path"]:
            assert Path(effect["path"]).resolve().is_relative_to(root)

    configuration = codex / "config.toml"
    assert not configuration.exists(), "Preview changed client configuration"
    concurrent_edit = "# External configuration edit\n"
    configuration.write_text(concurrent_edit)
    rejection = core("apply", "--id", preview["id"], expected_exit=1)
    assert rejection["error"]["code"] == "stale_plan"
    assert configuration.read_text() == concurrent_edit

    def measurements() -> dict:
        response = core("query", "--kind", "measurement-settings")
        assert response["kind"] == "measurement-settings"
        return response["data"]

    original = measurements()
    for enabled in (not original["outputRecording"], original["outputRecording"]):
        plan = core("plan", "--action", "set-output-recording", "--enabled", str(enabled).lower())
        assert plan["request"] == {"action": "set-output-recording", "enabled": enabled}
        before = measurements()
        assert before["outputRecording"] is not enabled
        outcome = core("apply", "--id", plan["id"])
        assert outcome["status"] == "completed"
        after = measurements()
        assert after["outputRecording"] is enabled
        assert after["claude"] == before["claude"] and after["codex"] == before["codex"]

    for action, expected in (("enable-optimizer", "configured"), ("disable-optimizer", "not_configured")):
        optimizer = core("plan", "--action", action, "--client", "codex")
        assert optimizer["request"] == {"action": action, "client": "codex"}
        for effect in optimizer["effects"]:
            if effect["path"]:
                assert Path(effect["path"]).resolve().is_relative_to(root)
        assert core("apply", "--id", optimizer["id"])["status"] == "completed"
        inspection = subprocess.run(
            [executable, "inspect", "--json"], env=environment, capture_output=True,
            text=True, check=True, timeout=20,
        )
        integrations = json.loads(inspection.stdout)["integrations"]
        codex_guidance = next(item for item in integrations if
                              item["client"] == "codex" and item["mechanism"] == "managed_guidance")
        assert codex_guidance["status"] == expected

    # Scoped Kedvio MCP server: the app models these requests in `MCPChange` (ChangePreview.swift).
    workspace = root / "workspace"
    workspace.mkdir()
    connect = core("plan", "--action", "connect-mcp", "--client", "claude", "--workspace-root", str(workspace))
    assert connect["request"]["action"] == "connect-mcp"
    assert connect["request"]["client"] == "claude"
    assert connect["request"]["workspace_roots"] == [str(workspace)]
    assert connect["request"].get("artifact_ids", []) == []
    for effect in connect["effects"]:
        if effect["path"]:
            assert Path(effect["path"]).resolve().is_relative_to(root)
    disconnect = core("plan", "--action", "disconnect-mcp", "--client", "claude")
    assert disconnect["request"] == {"action": "disconnect-mcp", "client": "claude"}

    # Every other ReviewRequest action (ChangePreview.swift): the echo `ChangePreview.matches` reads,
    # and effects that stay inside the scratch home. Plans only; nothing is applied here.
    def plan_only(*arguments: str) -> dict:
        result = subprocess.run(
            [executable, "manage", "plan", *arguments, "--json"],
            env=environment, text=True, capture_output=True, timeout=20,
        )
        response = json.loads(result.stdout)
        assert response["schema"] == 1
        for effect in response.get("effects", []):
            if effect["path"]:
                assert Path(effect["path"]).resolve().is_relative_to(root)
        return response

    # Context7 is not installed for Codex, so changes to an installation are refused with a code.
    for action in ("update-tool", "repair-tool", "rollback-tool", "remove-tool"):
        refusal = plan_only("--action", action, "--tool-id", "context7", "--managed-client", "codex")
        assert refusal["error"]["code"] and refusal["error"]["message"], (action, refusal)

    setup = plan_only("--action", "setup-client", "--client", "codex", "--tools", "context7")
    assert setup["request"]["action"] == "setup-client"
    assert setup["request"]["client"] == "codex" and setup["request"]["tools"] == ["context7"]

    prune = plan_only("--action", "prune-artifacts", "--days", "14", "--max-mb", "512")
    assert prune["request"] == {"action": "prune-artifacts", "days": 14, "max_mb": 512}

    remove_all = plan_only("--action", "remove-all-managed", "--managed-client", "codex")
    assert remove_all["request"] == {"action": "remove-all-managed", "clients": ["codex"]}

    projects = root / ".claude" / "projects"
    projects.mkdir(parents=True)
    transcripts = plan_only(
        "--action", "enable-transcript-accounting", "--client", "claude",
        "--source-root", str(projects), "--history", "existing",
    )
    assert transcripts["request"] == {
        "action": "enable-transcript-accounting", "client": "claude",
        "history": "existing", "source_root": str(projects),
    }
    stop = plan_only("--action", "disable-transcript-accounting", "--client", "claude")
    assert stop["request"] == {"action": "disable-transcript-accounting", "client": "claude"}

    if transaction:
        for action, expected in [("install-tool", "configured"), ("remove-tool", "not-configured")]:
            plan = core("plan", "--action", action, "--tool-id", "context7", "--managed-client", "codex")
            assert plan["request"]["clients"] == ["codex"]
            for effect in plan["effects"]:
                if effect["path"]:
                    assert Path(effect["path"]).resolve().is_relative_to(root)

            outcome = core("apply", "--id", plan["id"])
            assert outcome["status"] == "completed" and outcome["committed"]
            assert concurrent_edit.strip() in configuration.read_text()

            snapshot = core("query", "--kind", "tools")
            context7 = next(tool for tool in snapshot["data"]["tools"] if tool["id"] == "context7")
            registrations = {item["client"]: item["status"] for item in context7["clients"]}
            assert registrations["codex"] == expected
            assert registrations["claude"] == "not-configured"
            assert registrations["opencode"] == "not-configured"


def check_moved_folders(executable: Path, root: Path) -> None:
    """The app reads where Claude Code and Codex keep their settings from these records."""
    folders = {client: root / "moved" / client for client in ("claude", "codex")}
    environment = dict(
        os.environ,
        HOME=str(root),
        CLAUDE_CONFIG_DIR=str(folders["claude"]),
        CODEX_HOME=str(folders["codex"]),
        KEDVIO_ROOT=str(root / "state"),
        PATH="/usr/bin:/bin",
    )
    for client, folder in folders.items():
        folder.mkdir(parents=True)
        subprocess.run(
            [executable, "optimize", "enable", "--client", client],
            env=environment, check=True, capture_output=True, timeout=20,
        )
        assert (root / "state/receipts" / f"folder-{client}").read_text() == str(folder), client


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("--transaction", action="store_true", help="Download Context7 and verify install and removal")
    arguments = parser.parse_args()
    engine = arguments.executable.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="kedvio-workspace-") as scratch:
        check(engine, Path(scratch).resolve(), arguments.transaction)
    with tempfile.TemporaryDirectory(prefix="kedvio-workspace-") as scratch:
        check_moved_folders(engine, Path(scratch).resolve())
    print("Kedvio catalogue, client scope, moved settings folders, native preview, stale-plan rejection, recording consent, and optimizer checks passed.")
    if arguments.transaction:
        print("Context7 install, verification, and removal passed.")
