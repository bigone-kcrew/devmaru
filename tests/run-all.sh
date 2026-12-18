#!/usr/bin/env bash
# 시험 일괄 실행: kit/tests/*_test.sh · *_test.py (시험마다 별도 프로세스 그룹·타임아웃, 끝나면 남은 프로세스 점검).
#   사용: run-all.sh [--fast] [--timeout 초(기본 300)] [--list] [패턴...]     패턴: 시험 파일 이름에 들어 있는 글자(여러 개면 OR)
#   --fast   SLOW.list 의 장시간 시험을 건너뛴다(CI·`devmaru-dev check` 용). 전체는 옵션 없이.
#   건너뜀: NOT-STANDALONE.list(단독 시험이 아닌 짝 파일) · PRIVATE.list(공개 저장소에서 빠진 시험 — 있어도 파일이 없으면 자연히 빠짐)
#   종료 코드: 실패·타임아웃이 하나라도 있으면 1. 로그: $RUN_ALL_LOG(기본 임시 폴더 — 실패한 시험의 끝 20줄은 바로 출력).
set -uo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; FAST=0; TMO=300; LIST=0; PATS=()
while [ $# -gt 0 ]; do case "$1" in
  --fast) FAST=1;; --list) LIST=1;; --timeout) TMO="${2:?--timeout 초}"; shift;;
  -h|--help) sed -n '2,7p' "$0"; exit 0;; -*) echo "알 수 없는 옵션: $1" >&2; exit 2;; *) PATS+=("$1");; esac; shift; done
names(){ sed 's/#.*//;/^[[:space:]]*$/d' "$D/$1" 2>/dev/null | awk '{print $1}'; }
SKIP=$(names NOT-STANDALONE.list); SLOW=""; [ "$FAST" = 1 ] && SLOW=$(names SLOW.list)
LOGD="${RUN_ALL_LOG:-$(mktemp -d)}"; mkdir -p "$LOGD"
has(){ printf '%s\n' "$1" | grep -qxF -- "$2"; }
HAVE_SETSID=0; command -v setsid >/dev/null && HAVE_SETSID=1
rows=(); P=0; Fl=0; S=0; T0=$SECONDS; leaks=0
for f in "$D"/*_test.sh "$D"/*_test.py; do
  [ -e "$f" ] || continue; n=$(basename "$f")
  if [ ${#PATS[@]} -gt 0 ]; then m=0; for p in "${PATS[@]}"; do case "$n" in *"$p"*) m=1;; esac; done; [ $m = 1 ] || continue; fi
  if [ "$LIST" = 1 ]; then echo "$n"; continue; fi
  if has "$SKIP" "$n"; then rows+=("$(printf '%-44s %-8s %5s  %s' "$n" 건너뜀 - "단독 시험이 아님")"); S=$((S+1)); continue; fi
  if has "$SLOW" "$n"; then rows+=("$(printf '%-44s %-8s %5s  %s' "$n" 건너뜀 - "--fast")"); S=$((S+1)); continue; fi
  case "$n" in *.py) cmd=(python3 -I "$f");; *) cmd=(bash "$f");; esac
  PF="$LOGD/$n.pid"; t=$SECONDS
  if [ $HAVE_SETSID = 1 ]; then setsid -w bash -c 'echo $$ > "$1"; shift; exec timeout -k 10 "$@"' _ "$PF" "$TMO" "${cmd[@]}" > "$LOGD/$n.log" 2>&1 < /dev/null
  else timeout -k 10 "$TMO" "${cmd[@]}" > "$LOGD/$n.log" 2>&1 < /dev/null; fi
  rc=$?; el=$((SECONDS-t))
  if [ $rc = 0 ]; then st=통과; P=$((P+1)); elif [ $rc = 124 ] || [ $rc = 137 ]; then st=타임아웃; Fl=$((Fl+1)); else st=실패; Fl=$((Fl+1)); fi
  rows+=("$(printf '%-44s %-8s %5ss' "$n" "$st" "$el")")
  [ "$st" = 통과 ] || { echo "---- $st: $n (rc=$rc) 끝 20줄 ----"; grep -E "^  실패|^FAIL|Traceback" "$LOGD/$n.log" | head -20; tail -20 "$LOGD/$n.log"; }   # 실패한 항목 이름은 20줄 밖이어도 먼저 보인다(CI 에서 진단용)
  if [ $HAVE_SETSID = 1 ] && [ -s "$PF" ]; then   # 이 시험의 세션에 남은 프로세스
    sid=$(cat "$PF"); left=$(ps -eo sid=,pid=,args= | awk -v s="$sid" '$1==s{print}')
    [ -z "$left" ] || { echo "경고: $n 이 띄운 프로세스가 남았습니다(정리함):"; echo "$left" | cut -c1-160; leaks=$((leaks+1)); ps -eo sid=,pid= | awk -v s="$sid" '$1==s{print $2}' | xargs -r kill -9 2>/dev/null; }
  fi
done
[ "$LIST" = 1 ] && exit 0
echo; echo "== 시험 결과(run-all$([ $FAST = 1 ] && echo ' --fast'))"; printf '%-44s %-8s %6s\n' 시험 결과 소요; printf '%s\n' "${rows[@]}"
echo "-- 통과 $P · 실패 $Fl · 건너뜀 $S · 총 $((SECONDS-T0))초 · 로그 $LOGD"
[ $leaks = 0 ] || echo "경고: 남은 프로세스가 있던 시험 $leaks 개(위 목록)"
[ "$Fl" = 0 ] && { echo "결과: 통과"; exit 0; } || { echo "결과: 실패"; exit 1; }
