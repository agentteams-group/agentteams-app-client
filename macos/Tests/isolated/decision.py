"""Run the checked-out TeamHarness wire handlers with disposable task storage."""
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from unittest.mock import patch

args = json.load(sys.stdin)
base = os.environ["MAC_TEST_MATRIX"]
room = args["room"]
if not re.fullmatch(r"http://127\.0\.0\.1:\d+", base) or not room.endswith(":mac-lifecycle.invalid"):
    raise ValueError("isolated Matrix required")
owner = "@fixture:mac-lifecycle.invalid"
member = "@bob:mac-lifecycle.invalid"
os.environ.update(AGENTTEAMS_MATRIX_URL=base, AGENTTEAMS_MATRIX_USER_ID=owner,
                  AGENTTEAMS_WORKER_MATRIX_TOKEN=args["token"])

import server
from mcp.room.notify import _send_attention_notification
from mcp.hitl_answer import consume
from runtime_hitl import approval_decision

record = {"kind": "decision", "confirmation_id": "attention:check:mac", "requested_of": [member],
          "resolved": False, "options": [{"id": "test", "label": "仅内测"}]}
task = {"task_id": "check", "room_id": room, "status": "in_progress", "attention": [record]}
if "answer" not in args:
    result = _send_attention_notification({}, room_id=room, task_id="check", kind="decision",
                                          question="选择发布范围", leader=owner, humans=[member], record=record)
    if not result["sent"] or result["gaps"]:
        raise ValueError("attention notification did not reach the member")
    sys.exit(0)


def event(key):
    path = "/".join(urllib.parse.quote(part, safe="") for part in ("rooms", room, "event", args[key]))
    req = urllib.request.Request(base + "/_matrix/client/v3/" + path,
                                headers={"Authorization": "Bearer " + args["token"]})
    with urllib.request.urlopen(req, timeout=5) as response:
        message = json.load(response)
    if message["sender"] != member or message["event_id"] != args[key]:
        raise ValueError("wrong decision event")
    return message


def commit(arguments, task_id, mutate, **options):
    if task_id != task["task_id"] or options["action"] != "answer_attention":
        raise ValueError("unexpected mutation")
    mutate(task)


if approval_decision(event("tool")["content"], owner) != ("request", "context", False):
    raise ValueError("runtime did not recognize rejection")
with patch("mcp.artifact.sync._commit_task_guarded", commit):
    result = consume({"room_id": room, "event_id": args["answer"], "source": event("answer")})
if not result["accepted"] or not record["resolved"] or record["answer"]["responses"][0]["selected"] != ["test"]:
    raise ValueError("runtime did not accept task answer")
