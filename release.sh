#!/usr/bin/env bash
# 릴리스 tarball + sha256 만들기. 사용: ./release.sh [출력 디렉터리]   (담는 항목은 FILES.list)
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; V=$(cat "$H/VERSION"); OUT="${1:-$H}"; N="devmaru-kit-$V"
mkdir -p "$OUT"; W=$(mktemp -d)/$N; mkdir -p "$W"; trap 'rm -rf "$(dirname "$W")"' EXIT
sed '/^#/d;/^$/d' "$H/FILES.list" | while read -r f; do cp -a "$H/$f" "$W/"; done
sed '/^#/d;/^$/d' "$H/PERMS.list" | while read -r m p; do chmod "$m" "$W/tree/$p"; done   # git 은 755/644 만 추적 — 그 밖의 모드는 PERMS.list 로 복원
find "$W" -name __pycache__ -prune -exec rm -rf {} +
tar -C "$(dirname "$W")" --owner=0 --group=0 -czf "$OUT/$N.tar.gz" "$N"; ( cd "$OUT" && sha256sum "$N.tar.gz" > "$N.tar.gz.sha256" )
ls -la "$OUT/$N.tar.gz"*
