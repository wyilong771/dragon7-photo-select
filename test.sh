#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ "$#" -ne 0 ]; then
  printf '测试使用运行时创建的合成素材，不接收素材目录。\n' >&2
  exit 2
fi
mkdir -p build/module-cache
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos13.0" \
  -module-cache-path "$PWD/build/module-cache" \
  -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
  Sources/Core.swift Sources/SelectionModel.swift Tests/CoreTests.swift -o build/CoreTests
build/CoreTests
