#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tsc --strict --target ES2021 --module commonjs --outDir build/core ../entry/src/main/ets/Client.ts ../entry/src/main/ets/Demo.ts
