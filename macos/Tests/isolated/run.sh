#!/bin/bash
# Run only against a throwaway Matrix server. No existing data directories are mounted.
set -euo pipefail
core=$(cd "${1:?Pass the AgentTeams core checkout path}" && pwd)
cd "$(dirname "$0")/../.."
here="$PWD"
image="${2:-agentteams/agentteams-embedded:main-dev}"
env -u AT_TEST_LOCAL -u AT_TEST_VAULT ./build.sh test
folder=$(mktemp -d "$here/../output/macos/isolated.XXXXXX")
container=""
cleanup() {
  if [[ -n "$container" ]]; then docker rm -fv "$container" >/dev/null; fi
  rm -f "$folder/overlay.json"
  rmdir "$folder"
}
trap cleanup EXIT
export CONDUWUIT_REGISTRATION_TOKEN="$(openssl rand -hex 32)"
container=$(docker run -d --pull=never --tmpfs /data -p 127.0.0.1::6167 \
  -e CONDUWUIT_SERVER_NAME=mac-lifecycle.invalid -e CONDUWUIT_DATABASE_PATH=/data/matrix \
  -e CONDUWUIT_ADDRESS=0.0.0.0 -e CONDUWUIT_PORT=6167 -e CONDUWUIT_ALLOW_FEDERATION=false \
  -e CONDUWUIT_ALLOW_REGISTRATION=true -e CONDUWUIT_REGISTRATION_TOKEN \
  -e 'CONDUWUIT_DEFAULT_ROOM_VERSION="10"' -e CONDUWUIT_DATABASE__POOL__AFFINITY=false \
  --entrypoint /usr/local/bin/tuwunel "$image")
export MAC_TEST_MATRIX="http://$(docker port "$container" 6167/tcp)"
if [[ -n "${MAC_TEST_CODEX_IMAGE:-}" ]]; then
  export MAC_TEST_MATRIX_CONTAINER="$container"
  export MAC_TEST_MODEL="${MAC_TEST_CODEX_TESTS:?Pass the matching codex-harness/tests directory}/native_model_fixture.py"
  test -f "$MAC_TEST_MODEL"
fi
curl -fs --retry 10 --retry-all-errors --retry-delay 1 --max-time 3 "$MAC_TEST_MATRIX/_matrix/client/versions" >/dev/null || {
  echo "Test homeserver did not become ready" >&2
  exit 1
}
export MAC_TEST_CHECKS="$here/../output/macos/Checks"
export MAC_TEST_HANDLERS="$here/Tests/isolated"
export PYTHONPATH="$core/plugins/teamharness:$core/plugins/teamharness/mcp:$core/shared/lib"
export PYTHONDONTWRITEBYTECODE=1
cd "$core/agentteams-controller"
python3 - "$here" > "$folder/overlay.json" <<'PY'
import json, os, sys
print(json.dumps({"Replace": {os.path.abspath("internal/server/mac_lifecycle_test.go"):
    os.path.join(sys.argv[1], "Tests/isolated/mac_lifecycle_test.go")}}))
PY
go test -overlay="$folder/overlay.json" -count=1 -v -run '^TestMacLifecycle$' ./internal/server
