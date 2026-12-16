#!/usr/bin/env bash
# CI·로컬 공용 정적 점검: bash-n(모든 셸 스크립트 문법) · shellcheck(경고는 비차단, 요약만) · pyast(모든 파이썬 ast.parse).
#   사용: dev/ci-lint.sh bash-n|shellcheck|pyast   (저장소 루트에서)
set -uo pipefail
cd "$(dirname "$0")/.."
list(){   # 점검 대상: 첫 줄(shebang)이 $1 에 맞는 파일(.git·fixtures·__pycache__ 제외)
  find . \( -path ./.git -o -path '*/fixtures' -o -name __pycache__ -o -path ./out -o -path ./archive \) -prune -o -type f -print0 |
    while IFS= read -r -d '' f; do l=""; IFS= read -r l < "$f" 2>/dev/null || true; [[ "$l" =~ $1 ]] && printf '%s\n' "$f"; done | LC_ALL=C sort
}
SH_RX='^#!.*(/|env )(ba)?sh([[:space:]]|$)'; PY_RX='^#!.*python3?([[:space:]]|$)'
case "${1:-}" in
  bash-n) n=0; bad=0
    while IFS= read -r f; do n=$((n+1)); bash -n "$f" 2>/tmp/bashn.err || { echo "문법 오류: $f"; head -3 /tmp/bashn.err; bad=$((bad+1)); }; done < <(list "$SH_RX")
    echo "bash -n: $n 개 점검, 오류 $bad"; [ "$n" -gt 0 ] && [ "$bad" = 0 ];;
  shellcheck)
    if ! command -v shellcheck >/dev/null; then echo "도구 없음: shellcheck 가 설치돼 있지 않아 건너뜀(비차단)"; exit 0; fi
    list "$SH_RX" | xargs -r shellcheck -S warning -f gcc > /tmp/shellcheck.out 2>&1; n=$(wc -l < /tmp/shellcheck.out)
    echo "shellcheck(경고 이상): $n 건 — 비차단, 요약만"; cut -d: -f1 /tmp/shellcheck.out | sort | uniq -c | sort -rn | head -10; exit 0;;
  pyast) n=0; bad=0
    while IFS= read -r f; do n=$((n+1)); python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$f" 2>/tmp/pyast.err || { echo "문법 오류: $f"; tail -2 /tmp/pyast.err; bad=$((bad+1)); }; done < <({ list "$PY_RX"; find . \( -path ./.git -o -path '*/fixtures' -o -name __pycache__ -o -path ./out -o -path ./archive \) -prune -o -type f -name '*.py' -print; } | LC_ALL=C sort -u)
    echo "ast.parse: $n 개 점검, 오류 $bad"; [ "$n" -gt 0 ] && [ "$bad" = 0 ];;
  *) echo "사용: $0 bash-n|shellcheck|pyast" >&2; exit 2;;
esac
