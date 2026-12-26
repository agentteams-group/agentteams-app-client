#!/bin/sh
set -eu
cd "$(dirname "$0")"
root=entry/src/main/resources/rawfile/voice
mkdir -p "$root"
url=https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23/resolve/204ad334e2e683fd295359930cc16fc0432a23ac
fetch() {
  file="$root/$1"
  if [ -f "$file" ] && [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" = "$2" ]; then return; fi
  tmp=$(mktemp "$root/.download.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 300 "$url/$1" -o "$tmp"
  echo "$2  $tmp" | shasum -a 256 -c -
  mv "$tmp" "$file"
  trap - EXIT
}
fetch encoder-epoch-99-avg-1.int8.onnx 1c556ea57cec304e55ec4b72e52c1cc098bb01476ed7d90f3de939fe126487b1
fetch decoder-epoch-99-avg-1.int8.onnx 22f123bb8cba9b38974b3df18a3f45e7081f4985ebb2e075d9f21f618c468bbf
fetch joiner-epoch-99-avg-1.int8.onnx a7cf9d82757bdcf786059454495a9ca95e4bd7347f72473fc08d794475c36169
fetch tokens.txt 8b294db9045d6e5f94647f4c1eec1af4da143a75053c399611444b378ff966ac
