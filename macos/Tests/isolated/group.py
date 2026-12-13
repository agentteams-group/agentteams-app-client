"""Replay controls through the checkout's GroupRun. Only config and the ledger are local fixtures."""
import json
import os
import re
import sys
import urllib.parse
from unittest.mock import Mock, patch

from group_matrix import GroupRun

args = json.load(sys.stdin)
base = os.environ["MAC_TEST_MATRIX"]
room = args["room"]
if not re.fullmatch(r"http://127\.0\.0\.1:\d+", base) or not room.endswith(":mac-lifecycle.invalid"):
    raise ValueError("isolated Matrix required")
user = "@bob:mac-lifecycle.invalid"
for name in ("fixture", "peer"):
    agent = f"@{name}:mac-lifecycle.invalid"
    config = {"member": {"matrixUserId": agent}, "matrix": {"transport": {"homeserver": base}}}
    scope = {"room": room, "sender": user, "agent": agent, "controllers": [user],
             "run_id": "a" * 32, "message_run": name + "-message", "steer_media": True}
    ledger = Mock()
    ledger.input.return_value = None
    ledger.group_control.side_effect = lambda key, action, **fields: {"apply": True} if action == "claim" else fields
    run = GroupRun("codex", scope, ledger=ledger)
    with patch("group_matrix._config", return_value=config), patch.dict(os.environ, AGENTTEAMS_WORKER_MATRIX_TOKEN=args[name]):
        if args["step"] == "start":
            run.status("running")
            continue
        if args["step"] == "end":
            if name == "fixture":
                run.status("stopped")
            continue
        for action in ("steer", "stop"):
            if action not in args:
                continue
            event = run.request("GET", run.room_path + "/event/" + urllib.parse.quote(args[action], safe=""))
            control = run.claim(event)
            if name == "peer":
                if control is not None or ledger.accept.called:
                    raise ValueError("another Agent claimed the same request")
                continue
            if not control or control["action"] != action or control["sender"] != user:
                raise ValueError("control was not admitted")
            if action == "steer":
                if control.get("kind") != "image" or "check caption" not in control["body"]:
                    raise ValueError("media or caption missing")
                run.settle(control, "accepted")
            elif args["step"] == "refuse":
                run.settle(control, "rejected", "not_accepted")
            else:
                run.settle(control, "stopped")
            if run.results:
                raise ValueError("receipt not sent")
