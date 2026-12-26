#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tsc --strict --target ES2021 --module commonjs --outDir build/tests entry/src/main/ets/Client.ts entry/src/main/ets/Demo.ts
cp entry/src/main/ets/Voice.ets build/tests/Voice.ts
tsc --noCheck --target ES2021 --module commonjs build/tests/Voice.ts
node --test tests/client.test.cjs tests/voice.test.cjs
sh lite/bridge/build.sh
node --test lite/bridge/check.mjs tests/coverage.test.mjs
