#!/usr/bin/env bash
# git 은 755/644 밖의 모드(0700 스크립트·0604 포털)를 기억하지 못한다 — clone 한 사본으로 tarball 을 만들어도 원본 사본과 내용·모드가 같은지 확인한다(PERMS.list 복원).
# 실행: bash kit/tests/perms_clone_test.sh   (git 필요)
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd -P)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; F=0
ok(){ echo "  성공: $*"; }; ng(){ echo "  실패: $*"; F=1; }
command -v git >/dev/null || { echo "건너뜀: git 없음"; exit 0; }
B=make-kit.sh; [ -x "$K/$B" ] || [ -f "$K/$B" ] || B=release.sh          # 공개 저장소에는 make-kit.sh 대신 release.sh 가 있다
mkdir -p "$T/ref" "$T/cl" "$T/src"
cp -a "$K/." "$T/src/"; find "$T/src" -name __pycache__ -prune -exec rm -rf {} +; rm -rf "$T/src/.git"
bash "$K/$B" "$T/ref" >/dev/null 2>&1 || { ng "원본 사본 빌드"; exit 1; }
( cd "$T/src" && git init -q . && git add -Af && git -c user.name=t -c user.email=t@example.org commit -q -m t && git clone -q "$T/src" "$T/clone" ) || { ng "git clone 사본 만들기"; exit 1; }
n=$(cd "$T/clone" && find tree -type f -printf '%m\n' | grep -vc '^\(755\|644\)$'); [ "$n" = 0 ] && ok "clone 사본은 모드를 잃었다(755/644 밖 0개 — 시험 전제)" || ng "clone 사본에 특수 모드가 남아 있다($n) — 시험이 의미 없음"
bash "$T/clone/$B" "$T/cl" >/dev/null 2>&1 || { ng "clone 사본 빌드"; exit 1; }
for d in ref cl; do mkdir "$T/x-$d"; tar -xzf "$T/$d"/devmaru-kit-*.tar.gz -C "$T/x-$d"; ( cd "$T/x-$d"/* && find . -printf '%m %P\n' | sort ) > "$T/m-$d"; done
diff -r "$T/x-ref" "$T/x-cl" >/dev/null && ok "내용 diff -r 0" || ng "내용이 다르다"
diff "$T/m-ref" "$T/m-cl" >/dev/null && ok "모드 목록 동일($(wc -l < "$T/m-cl")줄)" || { ng "모드 목록이 다르다"; diff "$T/m-ref" "$T/m-cl" | head -5; }
[ "$(grep -c '^700 ' "$T/m-cl")" = 6 ] && [ "$(grep -c '^604 ' "$T/m-cl")" = 8 ] && ok "0700 6개·0604 8개 복원" || ng "0700/0604 개수"
[ "$F" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
