#!/bin/bash
# 测试仅使用模拟数据，不连接服务器。
set -euo pipefail
umask 077
cd "$(dirname "$0")"
work=$(mktemp -d /private/tmp/serverlens-check.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
python3 -B Tests/test_collector.py
python3 -B Tools/embed.py "$work/Embedded.swift"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
  Sources/{Format,Model,Transport,Design,Monitor,TrendChart,Profiles,Examples,Fleet}.swift "$work/Embedded.swift" Tests/CoreTests.swift -o "$work/check"
"$work/check"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -typecheck Sources/*.swift "$work/Embedded.swift"
