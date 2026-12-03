#!/bin/bash
# 交叉编译鸿蒙端的内核适配层 libgalaxy.so（Rust，aarch64-unknown-linux-ohos），放到 entry/libs/arm64-v8a/。
# 需要：rustup target add aarch64-unknown-linux-ohos；DevEco Studio（或设 OHOS_NDK_HOME 指向 OpenHarmony SDK 的 native 上一级目录）。
#   scripts/build-native.sh [--debug]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
PROFILE=release
[ "${1:-}" = "--debug" ] && PROFILE=debug
FLAGS=()
[ "$PROFILE" = release ] && FLAGS+=(--release)
( cd native/galaxy-ohos && cargo build "${FLAGS[@]}" --target aarch64-unknown-linux-ohos --target-dir ../target )
mkdir -p entry/libs/arm64-v8a
cp "native/target/aarch64-unknown-linux-ohos/$PROFILE/libgalaxy.so" entry/libs/arm64-v8a/libgalaxy.so
ls -la entry/libs/arm64-v8a/libgalaxy.so
