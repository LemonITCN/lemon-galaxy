#!/bin/bash
# 开发用：编译 HAP（不重编 Rust 内核）、装到连着的设备、重新打开应用。
set -e
cd "$(dirname "$0")/.."
source scripts/env.sh
export PATH="$NODE_HOME/bin:$PATH"
LOG=$(node "$HVIGORW" --mode module -p module=entry@default -p product=default -p buildMode=debug assembleHap --no-daemon 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
echo "$LOG" | grep -E "ERROR|BUILD|At File|Error Message" || true
echo "$LOG" | grep -q "BUILD SUCCESSFUL" || exit 1
"$HDC" install -r entry/build/default/outputs/default/entry-default-signed.hap | grep -o "successfully\|error.*"
"$HDC" shell aa force-stop cn.lemonit.galaxy >/dev/null
"$HDC" shell aa start -a EntryAbility -b cn.lemonit.galaxy >/dev/null
