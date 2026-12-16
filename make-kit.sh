#!/usr/bin/env bash
# 릴리스 tarball 만들기: FILES.list 의 항목(bin lib stages … tree) → devmaru-kit-<VERSION>.tar.gz. 사용: make-kit.sh [출력 디렉터리](공개 저장소에서는 bash kit/make-kit.sh [출력 디렉터리])
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; if [ -f "$H/make-repo.sh" ]; then D="$H/../out"; else D="$H/out"; fi   # 소유자 폴더는 <루트>/out, 공개 저장소(kit -> . 링크)는 ./out
OUT="${1:-$D}"; mkdir -p "$OUT"; V=$(cat "$H/VERSION")
W=$(mktemp -d)/devmaru-kit-$V; mkdir -p "$W"; trap 'rm -rf "$(dirname "$W")"' EXIT
sed '/^#/d;/^$/d' "$H/FILES.list" | while read -r f; do cp -a "$H/$f" "$W/"; done
sed '/^#/d;/^$/d' "$H/PERMS.list" | while read -r m p; do chmod "$m" "$W/tree/$p"; done   # git 은 755/644 만 추적 — 그 밖의 모드는 PERMS.list 로 복원
find "$W" -name __pycache__ -prune -exec rm -rf {} +   # 시험이 tree·lib 에서 import 하며 만든 .pyc 는 담지 않는다
sed -i "s/@@VERSION@@/$V/g" "$W/install.sh" "$W/README.md"; bash -n "$W/install.sh"; bash -n "$W/install-mac.sh"; for f in "$W"/stages/*.sh; do bash -n "$f"; done
! grep -rlP --include='*.html' '\{\{[A-Z_]+\}\}' "$W/tree" || { echo "실패: 조립 안 된 포털 조각({{…}})이 남은 .html — tarball 을 만들지 않음"; exit 1; }
tar -C "$(dirname "$W")" --owner=0 --group=0 -czf "$OUT/devmaru-kit-$V.tar.gz" "devmaru-kit-$V"
( cd "$OUT" && sha256sum "devmaru-kit-$V.tar.gz" > "devmaru-kit-$V.tar.gz.sha256" ); ls -la "$OUT"/devmaru-kit-$V.tar.gz*
