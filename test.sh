#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$(mktemp -d /private/tmp/quit-test.XXXXXX)
cache="${TMPDIR:-/private/tmp}/repair-ghub-cache"
swiftc -module-cache-path "$cache" Sources/*.swift Tests/Logic.swift -o "$d/testlogic"
"$d/testlogic"
swiftc -module-cache-path "$cache" -D FIXTURE Sources/Hub.swift main.swift -o "$d/test"
mkdir "$d/hub"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
for name in hub/lghub_system_tray hub/lghub_agent.app/Contents/MacOS/lghub_agent hub/lghub_ui.app/Contents/MacOS/lghub_ui hub/lghub_updater.app/Contents/MacOS/lghub_updater lghub_agent; do
 mkdir -p "$d/$(dirname "$name")"
 cp /bin/sleep "$d/$name"
 "$d/$name" 30 &
 pids+=($!)
done
sleep 0.3
kill -0 "${pids[@]}"
"$d/test" "$d/hub" | grep '已退出 G HUB'
for pid in "${pids[@]:0:3}"; do if kill -0 "$pid" 2>/dev/null; then exit 1; fi; done
kill -0 "${pids[3]}" "${pids[4]}"
"$d/test" "$d/hub" | grep '已处于退出状态'
swiftc -module-cache-path "$cache" Sources/Channel.swift Tests/ChannelTests.swift -o "$d/channel"
"$d/channel"
