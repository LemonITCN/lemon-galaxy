#!/bin/bash
# 一键出包：Rust 内核 → 文案资源 → 依赖 → HAP（签名用 signing.local.json，见 hvigorfile.ts）→ out/。
#   scripts/build.sh [debug|release] [--install]   默认 release；--install 装到 hdc 连着的设备并打开
#
# 签名：用 DevEco Studio 打开本目录，File > Project Structure > Signing Configs 勾选「Automatically generate signature」，
# 把写进 build-profile.json5 的 material 挪到 signing.local.json（{"type":"HarmonyOS","material":{...}}），build-profile.json5 恢复成空数组。
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-release}"
INSTALL=0
for a in "$@"; do [ "$a" = "--install" ] && INSTALL=1; done
source scripts/env.sh
export PATH="$NODE_HOME/bin:$PATH"

echo "== 内核（Rust）"
scripts/build-native.sh
echo "== 文案"
python3 scripts/sync-strings.py
echo "== 依赖"
"$OHPM" install
echo "== HAP（$MODE）"
node "$HVIGORW" --mode module -p module=entry@default -p product=default -p buildMode="$MODE" assembleHap --no-daemon 2>&1 \
  | sed 's/\x1b\[[0-9;]*m//g' | grep -E "ERROR|WARN: No signing|BUILD|At File|Error Message"
HAP=entry/build/default/outputs/default/entry-default-signed.hap
[ -f "$HAP" ] || { echo "没有签名的 HAP：检查 signing.local.json"; exit 1; }
VERSION=$(python3 -c "import re;print(re.search(r'\"versionName\":\s*\"([^\"]+)\"', open('AppScope/app.json5').read()).group(1))")
mkdir -p out
cp "$HAP" "out/LemonGalaxy-harmony-$VERSION-$MODE.hap"
ls -la "out/LemonGalaxy-harmony-$VERSION-$MODE.hap"
if [ "$INSTALL" = 1 ]; then
  "$HDC" install -r "$HAP"
  "$HDC" shell aa force-stop cn.lemonit.galaxy >/dev/null
  "$HDC" shell aa start -a EntryAbility -b cn.lemonit.galaxy
fi
