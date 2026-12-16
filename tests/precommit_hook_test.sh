#!/usr/bin/env bash
# dev/hooks/pre-commit 시험 — 임시 git 저장소에서 «깨끗함 통과 · 토큰 차단 · 개인키 차단 · denylist 차단 · denylist 없으면 통과» 를 확인한다.  실행: bash kit/tests/precommit_hook_test.sh
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd)"; HOOK="$(cd "$K/.." && pwd)/dev/hooks/pre-commit"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; P=0; F=0
ok(){ P=$((P+1)); echo "  성공: $*"; }; ng(){ F=$((F+1)); echo "  실패: $*"; }
command -v git >/dev/null || { echo "건너뜀: git 없음"; exit 0; }
git init -q "$T/r"; cd "$T/r"; git config user.name t; git config user.email t@example.org
try(){ git add -A; bash "$HOOK" > "$T/o" 2>&1; echo $?; git reset -q; }
echo 'echo hello' > a.sh; [ "$(try)" = 0 ] && ok "깨끗한 변경은 통과" || ng "깨끗한 변경"
printf 'T=gh%s_%s\n' p "$(printf 'a%.0s' $(seq 36))" > b.txt; r=$(try); [ "$r" = 1 ] && grep -q '비밀 패턴' "$T/o" && ! grep -q 'aaaaaaaa' "$T/o" && ok "토큰 차단(값은 출력 안 함)" || ng "토큰 차단"
rm b.txt; printf -- '-----BEGIN %s PRIVATE KEY-----\n' OPENSSH > c.txt; [ "$(try)" = 1 ] && ok "개인키 헤더 차단" || ng "개인키"
rm c.txt; printf 'badword\n' > .devmaru-denylist; echo 'x badword y' > d.txt; r=$(try); [ "$r" = 1 ] && grep -q 'denylist' "$T/o" && ok "denylist 단어 차단" || ng "denylist"
rm d.txt .devmaru-denylist; echo 'x badword y' > d.txt; [ "$(try)" = 0 ] && ok "denylist 파일이 없으면 통과" || ng "denylist 없음"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
