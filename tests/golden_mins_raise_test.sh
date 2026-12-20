#!/usr/bin/env bash
# 1.16.0 시험 — 설치 단계 60 의 mins_raise: 기존 mins.conf 의 PASEO_EVALUATED 가 seed 보다 낮을 때만 seed 값으로 올린다.
#   STAGES=<다른 stages 폴더> 로 수정 전 사본을 주면 실패해야 한다(음성 대조).
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); ST=${STAGES:-$H/stages}; P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FN=$(sed -n '/^mins_raise(){/,/; }$/p' "$ST/60-golden.sh")
D=$T; mkdir -p "$D/releases"
run(){ # <seed 값> <현재 값(없으면 -)>
  printf 'MIN_UV=0.13.12\nPASEO_EVALUATED=%s\n' "$1" > "$D/releases/mins.conf.seed"
  if [ "$2" = - ]; then printf 'MIN_UV=0.13.12\n' > "$D/releases/mins.conf"; else printf '# 운영자 주석\nMIN_UV=0.13.99\nPASEO_EVALUATED=%s\n' "$2" > "$D/releases/mins.conf"; fi
  ( D=$D; eval "$FN"; mins_raise ) > "$T/out" 2>&1; }
val(){ sed -n 's/^PASEO_EVALUATED=//p' "$D/releases/mins.conf"; }
chk "함수가 단계 60 에 있다" test -n "$FN"
run 0.21.5 0.21.3; chk "낮은 값(0.21.3) → seed(0.21.5)로 올림" test "$(val)" = 0.21.5
chk "올릴 때 안내를 낸다" grep -q "0.21.3 → 0.21.5" "$T/out"
chk "다른 줄(MIN_UV·주석)은 그대로" grep -qx "MIN_UV=0.13.99" "$D/releases/mins.conf"
run 0.21.5 0.22.0; chk "더 높게 고친 값(0.22.0)은 그대로" test "$(val)" = 0.22.0
run 0.21.5 0.21.5; chk "같은 값이면 그대로·안내 없음" bash -c "test '$(val)' = 0.21.5 && ! test -s '$T/out'"
run 0.21.10 0.21.9; chk "버전 비교는 sort -V(0.21.9 → 0.21.10)" test "$(val)" = 0.21.10
run 0.21.5 -; chk "mins.conf 에 값이 없으면 손대지 않음" bash -c "! grep -q PASEO_EVALUATED '$D/releases/mins.conf'"
echo "== 결과: 성공 $P · 실패 $F"; [ $F = 0 ]
