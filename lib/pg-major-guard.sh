#!/usr/bin/env bash
# PostgreSQL 메이저 변경 보호(1.21.0). 킷의 PostgreSQL 핀이 18 → 19 처럼 메이저가 바뀌어도, 기존 설치의 DB 를 «데이터 변환 없이» 새 메이저 이미지로 올리지 않는다.
#   pg-major-guard.sh status <새 이미지> [이전 compose 이미지]          읽기 전용 — 이번 적용에서 PostgreSQL 이 어떻게 되는지 한 줄(<접두어>-update --check 가 보여 준다)
#   pg-major-guard.sh apply  <배포된 compose.yml> [이전 compose 이미지]  20 단계(배포)가 compose 를 덮어쓴 직후 부른다
# 판단: 컨테이너도 데이터도 없음(새 설치) → 새 핀 · 실행 이미지(없으면 이전 compose 이미지)와 같음 → 그대로
#       같은 메이저 안의 변경(예: 확장 판만 바뀐 이미지) → 진행 · 메이저가 다름(또는 판단 불가) → 보류: 배포된 compose 의 image 줄을 실행 중인 이미지로 되돌린다.
#       PostgreSQL 데이터 디렉터리는 메이저가 다른 서버가 읽지 못한다(기동 거부). 자동 변환(pg_upgrade·덤프 복원)은 이 킷이 하지 않는다 — 수동 절차는 docs/POSTGRES.md.
# 환경: PFX(필수) · 시험용 경로: PG_DATA
set -uo pipefail
CMD=${1:-}; ARG=${2:-}; PREV=${3:-}
: "${PFX:?PFX 가 필요합니다}"
CTR=postgres
DATA=${PG_DATA:-/srv/$PFX/nvme/postgres/main}

img_of(){ sed -nE 's/^[[:space:]]*image:[[:space:]]*["'\'']?([^"'\''[:space:]#]+).*/\1/p' "$1" 2>/dev/null | head -1; }
major(){ local t=${1##*:}; [[ $1 == *:* && $t =~ ^v?([0-9]+)([.-]|$) ]] && echo "${BASH_REMATCH[1]}"; }
case "$CMD" in
  status) NEW=$ARG;;
  apply) F=$ARG; NEW=$(img_of "$F"); [ -n "$NEW" ] || { echo "실패: postgres compose 에서 image 줄을 찾지 못했습니다 — $F"; exit 1; };;
  *) echo "사용: $0 status <새 이미지> [이전 이미지] | apply <compose.yml> [이전 이미지]" >&2; exit 2;;
esac
[ -n "$NEW" ] || exit 0
CUR=$(docker inspect -f '{{.Config.Image}}' "$CTR" 2>/dev/null) || CUR=""
EXISTS=0; { [ -n "$CUR" ] || [ -n "$(ls -A "$DATA" 2>/dev/null)" ]; } && EXISTS=1
[ -n "$CUR" ] || CUR=$PREV
if [ "$EXISTS" = 0 ]; then state=new
elif [ "$CUR" = "$NEW" ]; then state=same
elif [ -n "$(major "$CUR")" ] && [ "$(major "$CUR")" = "$(major "$NEW")" ]; then state=minor
else state=major; fi

if [ "$CMD" = status ]; then
  case $state in
    new) echo "안내: PostgreSQL 새 설치 — $NEW";;
    same) echo "안내: PostgreSQL 변경 없음($NEW)";;
    minor) echo "안내: PostgreSQL ${CUR} → $NEW (같은 메이저) — 적용 전 백업 권장(sudo $PFX-backup-run)";;
    major) echo "경고: PostgreSQL 메이저 변경 보류 — 실행 중 ${CUR:-알 수 없음}, 새 핀 $NEW. 적용해도 PostgreSQL 은 지금 이미지로 둡니다(데이터 변환이 필요). 수동 이행: docs/POSTGRES.md";;
  esac
  exit 0
fi

set_img(){ # <from> <to> — 배포된 compose 의 image 줄만 바꾼다
  python3 - "$F" "$1" "$2" <<'PY'
import re, sys
f, old, new = sys.argv[1:]
t = open(f).read()
n, c = re.subn(r'(?m)^(\s*image:\s*["\']?)' + re.escape(old) + r'(["\']?\s*(#.*)?)$', lambda m: m.group(1) + new + m.group(2), t)
if c: open(f, "w").write(n)
sys.exit(0 if c else 1)
PY
}
case $state in
  new) echo "안내: PostgreSQL 새 설치 — $NEW"; exit 0;;
  same) exit 0;;
  minor) echo "안내: PostgreSQL $CUR → $NEW (같은 메이저) — 진행합니다. 백업이 필요하면 먼저 sudo $PFX-backup-run"; exit 0;;
esac
# 메이저 변경(또는 판단 불가) — 보류
[ -n "$CUR" ] || { echo "실패: PostgreSQL 데이터는 있는데 이전 이미지를 알 수 없어(컨테이너·이전 compose 없음) 보류할 수 없습니다 — 새 핀 $NEW 로 올리면 기동하지 못할 수 있습니다. 먼저 docs/POSTGRES.md 를 확인하세요"; exit 1; }
set_img "$NEW" "$CUR" || { echo "실패: postgres compose 의 image 줄을 $CUR 로 되돌리지 못했습니다 — $F"; exit 1; }
echo "경고: PostgreSQL 메이저 변경 보류 — $NEW 대신 $CUR 를 유지합니다(compose: $F). 새 메이저 이미지는 이전 메이저의 데이터를 읽지 못합니다."
echo "경고: 이행하려면 백업(sudo $PFX-backup-run)과 데이터 변환이 필요합니다 — 수동 절차: docs/POSTGRES.md (이 킷은 자동 변환을 하지 않습니다)"
exit 0
