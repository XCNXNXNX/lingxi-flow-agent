#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")/.."
if ! command -v hvigorw >/dev/null 2>&1; then
    echo 'DevEco Studio / Hvigor 未安装。请用含 HarmonyOS SDK API 24 的 DevEco Studio 打开工程，或将 hvigorw 加入 PATH。' >&2
    exit 2
fi
hvigorw assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon
