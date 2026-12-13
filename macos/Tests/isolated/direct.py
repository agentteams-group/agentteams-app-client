"""Run the installed Codex bridge against a disposable Matrix DM and local Responses fixture."""
import json
import os
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from http.server import ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from urllib.parse import urlencode

from agentteams_codex.bridge import Bridge, Journal, actionable_events
from agentteams_codex.config import read_runtime
from matrix_channel import MatrixClient
from native_model_fixture import Model

args = json.load(sys.stdin)
room, action = args["room"], args["action"]
assert room.endswith(":mac-lifecycle.invalid") and action in ("stop", "steer")
agent, human = "@fixture:mac-lifecycle.invalid", "@bob:mac-lifecycle.invalid"
base = "http://127.0.0.1:6167"
matrix = MatrixClient(base, args["token"])
assert matrix.request("GET", "/_matrix/client/v3/account/whoami")["user_id"] == agent


def receive():
    query = {"timeout": 300}
    while True:
        data = matrix.request("GET", "/_matrix/client/v3/sync?" + urlencode(query))
        query["since"] = data["next_batch"]
        for event in actionable_events(data, {room: "personal"}, agent, set(), {human}):
            if event["room_id"] == room:
                yield event


def prepare_manager(_plugin, _role, source):
    return {"role": "manager", "sourceEvent": source["event_id"], "sourceRoom": room, "sources": []}, "", None


with TemporaryDirectory() as temporary:
    root = Path(temporary)
    home, workspace = root / ".codex", root / "workspace"
    home.mkdir()
    workspace.mkdir()
    pidfile, release, marker = (workspace / name for name in ("pid", "release", "finished"))
    Model.tool_command = f"echo $$ > {pidfile}; while [ ! -f {release} ]; do sleep 0.1; done; touch {marker}"
    server = ThreadingHTTPServer(("127.0.0.1", 0), Model)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    gateway = f"http://127.0.0.1:{server.server_port}"
    # Match direct_control_smoke.py inside the throwaway container. Only the fixed command above is served.
    os.environ.update(CODEX_HOME=str(home), CODEX_SANDBOX_MODE="danger-full-access",
                      CODEX_GATEWAY_KEY="local-only", AGENTTEAMS_AGENT_ROLE="manager",
                      AGENTTEAMS_MATRIX_DOMAIN="mac-lifecycle.invalid", AGENTTEAMS_WORKER_NAME="fixture",
                      AGENTTEAMS_WORKER_MATRIX_TOKEN=args["token"], AGENTTEAMS_STORAGE_PREFIX=str(root / "storage"))
    (home / "config.toml").write_text('model = "test-model"\nmodel_provider = "agentteams"\n[model_providers.agentteams]\n'
                                      f'name = "fixture"\nbase_url = "{gateway}"\nenv_key = "CODEX_GATEWAY_KEY"\nwire_api = "responses"\n')
    bridge = Bridge.__new__(Bridge)
    bridge.home, bridge.workspace, bridge.matrix = home, workspace, matrix
    bridge.plugin = Path("/opt/agentteams/plugins/teamharness")
    bridge.name, bridge.user_id, bridge.rooms, bridge.agent_ids = "fixture", agent, {room: "personal"}, set()
    bridge.runtime_path = root / "runtime.yaml"
    bridge.runtime_path.write_text(json.dumps({
        "apiVersion": "agentteams.io/v1beta1", "kind": "MemberRuntimeConfig",
        "member": {"runtime": "codex", "runtimeName": "fixture", "role": "manager",
                   "matrixUserId": agent, "personalRoomId": room},
        "storage": {"memberPrefix": "agents/fixture"},
        "matrix": {"transport": {"homeserver": base, "dm": {"policy": "open"}}},
        "desired": {"model": {"model": "test-model", "gatewayUrl": gateway}},
    }))
    bridge.config = read_runtime(bridge.runtime_path)
    bridge.journal = Journal(root / "journal.json")
    bridge.manager_receipts = bridge.managed = None
    bridge.config_lock, bridge.stop, bridge.room_turns = threading.RLock(), threading.Event(), {}
    events = receive()

    def process(event):
        bridge.journal.ingest([event], "test")
        record = bridge.journal.data["events"][event["event_id"]]
        bridge.process(event["event_id"], record)
        assert record["status"] == "completed" and not record.get("error"), record.get("error")
        return record

    # Keep the disposable config instead of looking for a deployed Controller snapshot.
    with patch("agentteams_codex.bridge.prepare", return_value=("test-model", "Use tools for the request.")), \
         patch("agentteams_codex.bridge.supplement_feedback", return_value=""), \
         patch.object(bridge, "refresh_runtime_config"), \
         patch("agentteams_codex.bridge.prepare_turn", side_effect=prepare_manager), ThreadPoolExecutor(1) as pool:
        original = next(events)
        assert original["body"] == "ORIGINAL_TASK"
        turn = pool.submit(process, original)
        try:
            while not pidfile.exists():
                if turn.done():
                    turn.result()
                    raise RuntimeError("Codex did not start the tool")
                time.sleep(0.03)
            pid = int(pidfile.read_text())
            control = next(events)
            assert control["execution_control"] == {"action": action, "agent_id": agent, "run_id": original["event_id"]}
            assert bridge.handle_control(control)
            if action == "steer":
                record = bridge.journal.data["events"][control["event_id"]]
                while record["status"] != "completed" and not turn.done():
                    time.sleep(0.03)
                assert record["status"] == "completed" and not turn.done()
                os.kill(pid, 0)
                release.touch()
            result = turn.result(timeout=20)
            stat = Path(f"/proc/{pid}/stat")
            assert not stat.exists() or stat.read_text().split()[2] == "Z"
            if action == "steer":
                assert marker.exists()
                assert any(all(text in json.dumps(req) for text in ("ORIGINAL_TASK", "SUPPLEMENT_HANGZHOU"))
                           for req in Model.requests)
            else:
                assert result["stopped"] and not marker.exists()
                followup = next(events)
                assert followup["body"] == "QUEUED_FOLLOWUP" and "execution_control" not in followup
                resumed = process(followup)
                assert resumed["thread_id"] == result["thread_id"] and resumed["turn_id"] != result["turn_id"]
        finally:
            release.touch()
            server.shutdown()
