#!/usr/bin/env bash
# 문구 일관성 시험(1.10.2): «.private 는 어떤 정책에서도 열리지 않음» 단정 대신 «관리자 계정에도 열리지 않음(root 는 예외)» 로 쓴다.
# 실행: bash kit/tests/docs_private_wording_test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; P=0; F=0
chk(){ local n="$1"; shift; if "$@" >/dev/null 2>&1; then P=$((P+1)); echo "  성공: $n"; else F=$((F+1)); echo "  실패: $n"; fi; }
chk "ACCESS.md: 관리자 계정에도 열리지 않음(root 예외)" grep -q '\.private` 폴더는 어떤 정책에서도, 관리자 계정에도 열리지 않습니다(서버 최고 권한 root 는 예외)' "$H/kit/docs/ACCESS.md"
chk "ACCESS.md: 옛 단정 문구 없음" bash -c "! grep -q '어떤 정책에서도 열리지 않습니다' '$H/kit/docs/ACCESS.md'"
chk "OPS 안내: 같은 취지" grep -q '<code>.private/</code> 는 관리자 계정에도 닫힘(서버 최고 권한 root 는 예외)' "$H/kit/tree/ops/index.html"
chk "OPS 안내: 옛 «항상 닫힘» 없음" bash -c "! grep -q '.private/</code> 는 항상 닫힘' '$H/kit/tree/ops/index.html'"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ]
