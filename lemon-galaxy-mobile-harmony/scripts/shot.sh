#!/bin/bash
# 平板（或手机）截屏到本机：scripts/shot.sh <输出.jpeg> [缩放到的长边像素]
source "$(dirname "$0")/env.sh"
OUT="${1:?输出文件}"
"$HDC" shell snapshot_display -f /data/local/tmp/lg_shot.jpeg >/dev/null 2>&1
"$HDC" file recv /data/local/tmp/lg_shot.jpeg "$OUT" >/dev/null 2>&1
if [ -n "$2" ]; then sips -Z "$2" "$OUT" >/dev/null; fi
echo "$OUT"
