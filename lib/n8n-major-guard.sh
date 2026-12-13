#!/usr/bin/env bash
# n8n 메이저 변경 보호(1.12.2). 킷의 n8n 핀이 바뀌어도 기존 설치의 n8n 을 백업·확인 없이 다른 메이저로 올리지 않는다.
#   n8n-major-guard.sh status <새 이미지> [이전 compose 이미지]          읽기 전용 — 이번 적용에서 n8n 이 어떻게 되는지 한 줄(<접두어>-update --check · devmaru-install --plan)
#   n8n-major-guard.sh apply  <배포된 compose.yml> [이전 compose 이미지]  20 단계(배포)가 compose 를 덮어쓴 직후 부른다
# 판단: n8n 모듈 없음 → 아무것도 안 함 · 컨테이너도 데이터도 없음(새 설치) → 새 핀 · 실행 이미지(없으면 이전 compose 이미지)와 같은 메이저 → 새 핀(백업 권장 안내)
#       메이저가 다름(또는 숫자 태그가 아님) → 기본은 보류: 배포된 compose 의 image 줄을 실행 중인 이미지로 되돌린다
#       DEVMARU_N8N_MAJOR_OK=1(update·설치기의 --n8n-major-ok)이면 n8n 정지 → pg_dump -Fc + 데이터 tar → pg_restore -l 검사 → 새 핀. 백업이 실패하면 이미지 줄을 되돌리고 n8n 을 다시 켠 뒤 실패(1)
# 환경: PFX(필수) · DEVMARU_MODULES(없으면 site.env 의 MODULES). 시험용 경로: N8N_DATA · N8N_BACKUP_ROOT · N8N_PG_ENV · N8N_MAINT_LIB · N8N_SITE
set -uo pipefail
CMD=${1:-}; ARG=${2:-}; PREV=${3:-}
: "${PFX:?PFX 가 필요합니다}"
CTR=n8n; PG=postgres
DATA=${N8N_DATA:-/srv/$PFX/services/n8n/data}
BROOT=${N8N_BACKUP_ROOT:-/var/backups/$PFX}
PGENV=${N8N_PG_ENV:-/opt/$PFX/config/env/postgres.env}
MLIB=${N8N_MAINT_LIB:-/opt/$PFX/scripts/$PFX-maint-lib.sh}
MODS=${DEVMARU_MODULES-$(sed -n 's/^MODULES=//p' "${N8N_SITE:-/etc/$PFX/site.env}" 2>/dev/null | tail -1 | tr -d "\"'")}
case " $MODS " in *" n8n "*) ;; *) exit 0;; esac   # n8n 모듈이 없는 서버: 아무 영향 없음

img_of(){ sed -nE 's/^[[:space:]]*image:[[:space:]]*["'\'']?([^"'\''[:space:]#]+).*/\1/p' "$1" 2>/dev/null | head -1; }
major(){ local t=${1##*:}; [[ $1 == *:* && $t =~ ^v?([0-9]+)\. ]] && echo "${BASH_REMATCH[1]}"; }
case "$CMD" in
  status) NEW=$ARG;;
  apply) F=$ARG; NEW=$(img_of "$F"); [ -n "$NEW" ] || { echo "실패: n8n compose 에서 image 줄을 찾지 못했습니다 — $F"; exit 1; };;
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
OK=${DEVMARU_N8N_MAJOR_OK:-0}
HOW="sudo $PFX-update --force --n8n-major-ok (1.12.1 이하에서 올릴 때는 sudo DEVMARU_N8N_MAJOR_OK=1 $PFX-update)"

if [ "$CMD" = status ]; then
  case $state in
    new) echo "안내: n8n 새 설치 — $NEW";;
    same) echo "안내: n8n 변경 없음($NEW)";;
    minor) echo "안내: n8n ${CUR} → $NEW (같은 메이저) — 적용 전 백업 권장(sudo $PFX-backup-run)";;
    major) if [ "$OK" = 1 ]; then echo "안내: n8n 메이저 변경 허용됨(--n8n-major-ok) — 적용 때 백업 뒤 ${CUR:-알 수 없음} → $NEW"
           else echo "경고: n8n 메이저 변경 보류 — 실행 중 ${CUR:-알 수 없음}, 새 핀 $NEW. 적용해도 n8n 은 지금 이미지로 둡니다. 이행하려면: $HOW"; fi;;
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
  new) echo "안내: n8n 새 설치 — $NEW"; exit 0;;
  same) exit 0;;
  minor) echo "안내: n8n $CUR → $NEW (같은 메이저) — 진행합니다. 백업이 필요하면 먼저 sudo $PFX-backup-run"; exit 0;;
esac
# 메이저 변경(또는 판단 불가)
if [ "$OK" != 1 ]; then
  [ -n "$CUR" ] || { echo "실패: n8n 데이터는 있는데 이전 이미지를 알 수 없어(컨테이너·이전 compose 없음) 보류할 수 없습니다 — 새 핀 $NEW 로 바뀌면 메이저 이행일 수 있습니다. 확인 뒤 진행하려면: $HOW"; exit 1; }
  set_img "$NEW" "$CUR" || { echo "실패: n8n compose 의 image 줄을 $CUR 로 되돌리지 못했습니다 — $F"; exit 1; }
  echo "경고: n8n 메이저 변경 보류 — $NEW 대신 $CUR 를 유지합니다(compose: $F). 3.x 는 첫 기동 때 자격증명을 다시 암호화해 백업 복원 없이는 되돌릴 수 없습니다."
  echo "경고: 백업을 만든 뒤 이행하려면: $HOW"
  exit 0
fi
# 허용: 정지 → 백업 → 검사. 실패하면 이미지를 바꾸지 않는다
[ -r "$MLIB" ] && { . "$MLIB"; maint_lock n8n-major; }   # update 안에서는 이미 잡혀 있다(재진입)
TAG=${NEW##*:}; [[ $NEW == *:* ]] || TAG=unknown
BK=$BROOT/n8n-pre-$TAG-$(date +%Y%m%d-%H%M%S)
DB=$(sed -n 's/^N8N_DB_NAME=//p' "$PGENV" 2>/dev/null | tail -1); DB=${DB:-n8n}
DBU=$(sed -n 's/^N8N_DB_USER=//p' "$PGENV" 2>/dev/null | tail -1); DBU=${DBU:-n8n}
was=$(docker inspect -f '{{.State.Running}}' "$CTR" 2>/dev/null || echo false)
bail(){ echo "실패: n8n 이행 전 백업 — $* (이미지는 바꾸지 않았습니다. 백업 폴더: $BK)"
  [ -n "$CUR" ] && set_img "$NEW" "$CUR" >/dev/null 2>&1 && echo "  > compose 의 n8n 이미지를 $CUR 로 유지"
  [ "$was" = true ] && docker start "$CTR" >/dev/null 2>&1 && echo "  > n8n 을 다시 켰습니다"
  exit 1; }
install -d -m 0700 "$BROOT" "$BK" || bail "폴더를 만들지 못함"
echo "안내: n8n 메이저 변경 허용됨 — ${CUR:-알 수 없음} → $NEW. 백업: $BK"
[ "$was" = true ] && { docker stop "$CTR" >/dev/null 2>&1 || bail "n8n 정지 실패"; echo "  > n8n 정지(백업 일관성)"; }
docker exec "$PG" pg_dump -U postgres -Fc "$DB" > "$BK/n8n.dump" 2>"$BK/pg_dump.err" && [ -s "$BK/n8n.dump" ] || bail "pg_dump 실패 — $BK/pg_dump.err"
docker exec -i "$PG" pg_restore -l < "$BK/n8n.dump" > "$BK/n8n.dump.list" 2>>"$BK/pg_dump.err" && grep -qv '^;' "$BK/n8n.dump.list" || bail "pg_restore -l 검사 실패(덤프를 읽을 수 없음) — $BK/pg_dump.err"
echo "  > DB $DB 덤프 $(du -h "$BK/n8n.dump" | cut -f1) · pg_restore -l 항목 $(grep -cv '^;' "$BK/n8n.dump.list")개"
if [ -d "$DATA" ]; then
  tar --numeric-owner -C "$(dirname "$DATA")" -czf "$BK/n8n-data.tar.gz" "$(basename "$DATA")" && tar -tzf "$BK/n8n-data.tar.gz" >/dev/null || bail "데이터 tar 실패 — $DATA"
  echo "  > 데이터 $DATA → n8n-data.tar.gz ($(du -h "$BK/n8n-data.tar.gz" | cut -f1))"
else echo "  > 데이터 폴더 없음($DATA) — DB 만 백업"; fi
chmod 0600 "$BK"/* 2>/dev/null
D=$(dirname "$F"); P=$(dirname "$DATA")
{ echo "n8n 이행 전 백업 ($(date -Is)) — 이전 ${CUR:-알 수 없음} · 새 $NEW · DB $DB"
  echo "되돌리기(root):"
  echo "  1) cd $D && docker compose down"
  echo "  2) $D/compose.yml 의 image 를 ${CUR:-<이전 이미지>} 로 고친다"
  echo "  3) docker exec postgres psql -U postgres -c 'drop database $DB' -c 'create database $DB owner $DBU'"
  echo "     docker exec -i postgres pg_restore -U postgres -d $DB < $BK/n8n.dump"
  echo "  4) rm -rf $DATA && tar --numeric-owner -C $P -xzf $BK/n8n-data.tar.gz"
  echo "  5) cd $D && docker compose up -d"
  echo "  되돌린 뒤의 update 는 (--n8n-major-ok 없이) 이전 메이저를 유지합니다."
} | tee "$BK/README.txt"
chmod 0600 "$BK/README.txt"
echo "성공: n8n 이행 전 백업 검사 통과 — 40 단계에서 $NEW 로 올립니다"
