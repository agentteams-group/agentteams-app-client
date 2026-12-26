#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tsc --strict --target ES2021 --module commonjs --outDir build/tests entry/src/main/ets/Client.ts entry/src/main/ets/Demo.ts
node --test tests/client.test.cjs
sh lite/bridge/build.sh
node --test lite/bridge/check.mjs tests/coverage.test.mjs
