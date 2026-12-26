#!/usr/bin/env bash
# n8n 메이저 변경 보호(1.12.2) 시험 — kit/lib/n8n-major-guard.sh 와 그것을 부르는 20 단계·<접두어>-update --check.
# 가짜 docker(호출 기록·컨테이너 이미지·덤프 성공/실패를 환경변수로 조절)만 쓴다. 실제 Docker·DB 없음. 실행: bash kit/tests/n8n_major_guard_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
G="$H/kit/lib/n8n-major-guard.sh"
mkdir -p "$T/bin"
cat > "$T/bin/docker" <<'D'
#!/bin/bash
# FAKE_IMG: 실행 중 n8n 이미지(비면 컨테이너 없음) · FAKE_RUNNING(true) · DUMP_FAIL=1 · RL_FAIL=1(pg_restore -l 실패)
echo "docker $*" >> "$T/docker.log"
case "$1 $*" in
  inspect*Config.Image*) [ -n "${FAKE_IMG:-}" ] && echo "$FAKE_IMG" || exit 1;;
  inspect*State.Running*) [ -n "${FAKE_IMG:-}" ] && echo "${FAKE_RUNNING:-true}" || exit 1;;
  exec*pg_dump*) [ "${DUMP_FAIL:-}" = 1 ] && { echo "pg_dump: error" >&2; exit 1; }; echo "PGDMP-fake";;
  exec*pg_restore*) cat >/dev/null; [ "${RL_FAIL:-}" = 1 ] && { echo "pg_restore: error: input file does not appear to be a valid archive" >&2; exit 1; }
    printf ';\n; Archive created\n215; 1259 16390 TABLE public workflow_entity n8n\n';;
esac
exit 0
D
chmod +x "$T/bin/docker"
export T PATH="$T/bin:$PATH" PFX=tst DEVMARU_MODULES="postgres n8n" N8N_DATA="$T/srv/n8n/data" N8N_BACKUP_ROOT="$T/backups" N8N_PG_ENV="$T/pg.env" N8N_MAINT_LIB="$T/none"
printf 'N8N_DB_USER=n8n\nN8N_DB_NAME=n8n\n' > "$T/pg.env"
C="$T/compose.yml"
setup(){ # <새 핀> [데이터 있음 1]
  rm -rf "$T/srv" "$T/backups" "$T/docker.log"; mkdir -p "$N8N_DATA"; [ "${2:-}" = 1 ] && echo '{}' > "$N8N_DATA/config"
  printf 'services:\n  n8n:\n    image: %s\n    container_name: n8n\n' "$1" > "$C"; }
img(){ sed -n 's/^ *image: //p' "$C"; }
run(){ bash "$G" apply "$C" "${1:-}" > "$T/out" 2>&1; }

echo "== 1. 새 설치(컨테이너·데이터 없음) → 새 핀"
setup n8nio/n8n:3.5.6; FAKE_IMG= run; rc=$?
chk "rc 0·이미지 3.5.6·새 설치 안내·백업 없음" bash -c "[ $rc = 0 ] && [ '$(img)' = n8nio/n8n:3.5.6 ] && grep -q '새 설치' '$T/out' && [ ! -d '$T/backups' ]"

echo "== 2. 2.47.5 실행 중 → update(옵션 없음): 이전 핀 유지·보류 안내"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 run; rc=$?
chk "rc 0·compose 이미지 2.47.5 로 되돌림" bash -c "[ $rc = 0 ] && [ '$(img)' = n8nio/n8n:2.47.5 ]"
chk "보류 안내와 옵션 이름 출력" bash -c "grep -q '^경고: n8n 메이저 변경 보류' '$T/out' && grep -q -- '--n8n-major-ok' '$T/out' && grep -q 'DEVMARU_N8N_MAJOR_OK=1' '$T/out'"
chk "정지·덤프·백업 없음" bash -c "! grep -qE 'stop|pg_dump' '$T/docker.log' && [ ! -d '$T/backups' ]"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=0 run
chk "DEVMARU_N8N_MAJOR_OK=0 도 보류" [ "$(img)" = n8nio/n8n:2.47.5 ]

echo "== 3. 옵션 있음 → 정지·pg_dump -Fc·데이터 tar·pg_restore -l 검사 후 새 핀"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=1 run; rc=$?
BK=$(ls -d "$T"/backups/n8n-pre-3.5.6-* 2>/dev/null | head -1)
chk "rc 0·compose 이미지 3.5.6 유지" bash -c "[ $rc = 0 ] && [ '$(img)' = n8nio/n8n:3.5.6 ]"
chk "백업 폴더 n8n-pre-3.5.6-<시각> 0700" bash -c "[ -n '$BK' ] && [ \"\$(stat -c %a '$BK')\" = 700 ]"
chk "n8n.dump·목록·데이터 tar·README 생성(0600)" bash -c "[ -s '$BK/n8n.dump' ] && grep -q workflow_entity '$BK/n8n.dump.list' && tar -tzf '$BK/n8n-data.tar.gz' | grep -q 'data/config' && [ \"\$(stat -c %a '$BK/n8n.dump')\" = 600 ] && [ -s '$BK/README.txt' ]"
chk "docker 호출 순서: stop → pg_dump -Fc → pg_restore -l, start 없음" bash -c "grep -n 'stop n8n\|pg_dump -U postgres -Fc n8n\|pg_restore -l' '$T/docker.log' | cut -d: -f1 | tr '\n' ' ' | grep -qE '^[0-9]+ [0-9]+ [0-9]+ $' && ! grep -q 'start n8n' '$T/docker.log'"
chk "되돌리는 방법 출력(정지·이전 핀·drop/create·pg_restore·데이터·기동)" bash -c "grep -q 'docker compose down' '$T/out' && grep -q 'n8nio/n8n:2.47.5 로 고친다' '$T/out' && grep -q 'drop database n8n' '$T/out' && grep -q 'pg_restore -U postgres -d n8n' '$T/out' && grep -q 'n8n-data.tar.gz' '$T/out' && grep -q 'compose up -d' '$T/out'"

echo "== 4. 옵션 있음 + pg_restore -l 실패 → 중단, 이미지 바꾸지 않음, n8n 다시 켬"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=1 RL_FAIL=1 run; rc=$?
chk "rc 1·compose 이미지 2.47.5·실패 안내·docker start" bash -c "[ $rc = 1 ] && [ '$(img)' = n8nio/n8n:2.47.5 ] && grep -q '^실패: n8n 이행 전 백업 — pg_restore -l' '$T/out' && grep -q 'start n8n' '$T/docker.log'"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=1 DUMP_FAIL=1 run; rc=$?
chk "pg_dump 실패도 rc 1·2.47.5 유지" bash -c "[ $rc = 1 ] && [ '$(img)' = n8nio/n8n:2.47.5 ] && grep -q 'pg_dump 실패' '$T/out'"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 FAKE_RUNNING=false DEVMARU_N8N_MAJOR_OK=1 RL_FAIL=1 run
chk "멈춰 있던 n8n 은 실패 뒤에도 켜지 않음" bash -c "! grep -qE 'stop n8n|start n8n' '$T/docker.log'"

echo "== 5. 같은 메이저(3.5.6 → 3.5.7): 보호 없이 진행·백업 권고"
setup n8nio/n8n:3.5.7 1; FAKE_IMG=n8nio/n8n:3.5.6 run; rc=$?
chk "rc 0·3.5.7·같은 메이저 안내·백업 없음" bash -c "[ $rc = 0 ] && [ '$(img)' = n8nio/n8n:3.5.7 ] && grep -q '같은 메이저' '$T/out' && [ ! -d '$T/backups' ] && ! grep -q pg_dump '$T/docker.log'"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:3.5.6 run; rc=$?
chk "변경 없음: rc 0·출력 없음" bash -c "[ $rc = 0 ] && [ ! -s '$T/out' ]"

echo "== 6. n8n 모듈 없는 서버: 아무 영향 없음"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_MODULES="postgres files" run; rc=$?
chk "rc 0·출력 없음·compose 그대로·docker 호출 없음" bash -c "[ $rc = 0 ] && [ ! -s '$T/out' ] && [ '$(img)' = n8nio/n8n:3.5.6 ] && [ ! -e '$T/docker.log' ]"

echo "== 7. 컨테이너 없이 데이터만 있음"
setup n8nio/n8n:3.5.6 1; FAKE_IMG= run n8nio/n8n:2.47.5; rc=$?
chk "이전 compose 핀(2.47.5)으로 보류" bash -c "[ $rc = 0 ] && [ '$(img)' = n8nio/n8n:2.47.5 ] && grep -q '보류' '$T/out'"
setup n8nio/n8n:3.5.6 1; FAKE_IMG= run; rc=$?
chk "이전 핀도 모르면 실패(rc 1)·이미지 줄 그대로" bash -c "[ $rc = 1 ] && grep -q '이전 이미지를 알 수 없어' '$T/out'"
setup n8nio/n8n:3.5.6 1; FAKE_IMG=n8nio/n8n:latest run
chk "숫자 태그가 아니면(latest) 메이저 변경으로 보고 보류" [ "$(img)" = n8nio/n8n:latest ]

echo "== 8. status(읽기 전용)"
setup n8nio/n8n:3.5.6 1
o=$(FAKE_IMG=n8nio/n8n:2.47.5 bash "$G" status n8nio/n8n:3.5.6)
chk "보류 표시" bash -c "grep -q '^경고: n8n 메이저 변경 보류 — 실행 중 n8nio/n8n:2.47.5, 새 핀 n8nio/n8n:3.5.6' <<<'$o'"
o=$(FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=1 bash "$G" status n8nio/n8n:3.5.6)
chk "옵션 있으면 «허용됨»" grep -q '허용됨' <<<"$o"
rm -rf "$N8N_DATA"; o=$(FAKE_IMG= bash "$G" status n8nio/n8n:3.5.6)
chk "새 설치 표시" grep -q '새 설치' <<<"$o"
o=$(FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_MODULES="postgres" bash "$G" status n8nio/n8n:3.5.6)
chk "n8n 모듈 없음: 출력 없음" [ -z "$o" ]
chk "status 는 아무것도 바꾸지 않음(stop·pg_dump 없음)" bash -c "! grep -qE 'stop|pg_dump' '$T/docker.log'"
unset DEVMARU_MODULES; mkdir -p "$T/etc"; echo "MODULES='postgres n8n'" > "$T/etc/site.env"
o=$(N8N_SITE="$T/etc/site.env" FAKE_IMG=n8nio/n8n:2.47.5 bash "$G" status n8nio/n8n:3.5.6)
chk "DEVMARU_MODULES 없으면 site.env 의 MODULES 를 읽음" grep -q '보류' <<<"$o"
export DEVMARU_MODULES="postgres n8n"

echo "== 9. 연결: 20 단계 · update --check · 설치기 · 렌더 트리 핀"
S20="$H/kit/stages/20-deploy.sh"
chk "20 단계: compose 덮어쓰기 전 이전 핀을 읽고, 덮어쓴 뒤 apply·실패 시 중단" bash -c "grep -n 'N8P=' '$S20' | head -1 | cut -d: -f1 > '$T/a'; grep -n 'cp_tree compose' '$S20' | cut -d: -f1 > '$T/b'; grep -n 'n8n-major-guard.sh\" apply' '$S20' | cut -d: -f1 > '$T/c'; [ \$(cat '$T/a') -lt \$(cat '$T/b') ] && [ \$(cat '$T/b') -le \$(cat '$T/c') ] && grep -q 'n8n-major-guard.sh\" apply .*|| exit 1' '$S20'"
# 20 단계의 해당 구간을 잘라 실제로 돌린다(cp_tree 의 rsync 는 cp -a 로 대신 — 시험 환경에 rsync 가 없을 수 있다): 옛 compose(2.47.5)가 배포된 상태에서 새 트리(3.5.6)로 덮어쓴 뒤 보류되는지
sed -n '/^N8P=/,/n8n-major-guard.sh" apply/p' "$S20" > "$T/s20.sh"
mkdir -p "$T/d/R/compose/n8n" "$T/d/R/images/postgres" "$T/d/O/compose/n8n"; printf 'services:\n  n8n:\n    image: n8nio/n8n:3.5.6\n' > "$T/d/R/compose/n8n/compose.yml"
printf 'services:\n  n8n:\n    image: n8nio/n8n:2.47.5\n' > "$T/d/O/compose/n8n/compose.yml"; rm -rf "$N8N_DATA"
o=$(FAKE_IMG= KIT="$H/kit" bash -ec 'R=$1; O=$2; cp_tree(){ [ -e "$R/$1" ] && { mkdir -p "$2"; cp -a "$R/$1/." "$2/"; }; }; . "$3"' _ "$T/d/R" "$T/d/O" "$T/s20.sh" 2>&1); rc=$?
chk "20 단계 구간 실행: 컨테이너는 없지만 이전 compose(2.47.5)만 있고 데이터 없음 → 새 설치로 보고 3.5.6" bash -c "[ $rc = 0 ] && grep -q 'n8nio/n8n:3.5.6' '$T/d/O/compose/n8n/compose.yml'"
printf 'services:\n  n8n:\n    image: n8nio/n8n:2.47.5\n' > "$T/d/O/compose/n8n/compose.yml"
o=$(FAKE_IMG=n8nio/n8n:2.47.5 KIT="$H/kit" bash -ec 'R=$1; O=$2; cp_tree(){ [ -e "$R/$1" ] && { mkdir -p "$2"; cp -a "$R/$1/." "$2/"; }; }; . "$3"' _ "$T/d/R" "$T/d/O" "$T/s20.sh" 2>&1); rc=$?
chk "20 단계 구간 실행: 2.47.5 실행 중 → 배포된 compose 는 2.47.5 로 보류" bash -c "[ $rc = 0 ] && grep -q 'n8nio/n8n:2.47.5' '$T/d/O/compose/n8n/compose.yml' && grep -q '보류' <<<'$o'"
o=$(FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_N8N_MAJOR_OK=1 RL_FAIL=1 KIT="$H/kit" bash -ec 'R=$1; O=$2; cp_tree(){ [ -e "$R/$1" ] && { mkdir -p "$2"; cp -a "$R/$1/." "$2/"; }; }; . "$3"; echo NOT-REACHED' _ "$T/d/R" "$T/d/O" "$T/s20.sh" 2>&1); rc=$?
chk "20 단계 구간 실행: 백업 검사 실패 → 단계 중단(rc≠0)·2.47.5 유지" bash -c "[ $rc != 0 ] && ! grep -q NOT-REACHED <<<'$o' && grep -q 'n8nio/n8n:2.47.5' '$T/d/O/compose/n8n/compose.yml'"
chk "설치기: --n8n-major-ok · --plan 에 상태" bash -c "grep -q -- '--n8n-major-ok' '$H/kit/bin/devmaru-install' && grep -q 'n8n-major-guard.sh' '$H/kit/bin/devmaru-install'"
TREEC="$H/kit/tree/compose/n8n/compose.yml"
chk "tree 핀 3.8.2" bash -c "grep -q 'image: n8nio/n8n:3.8.2' '$TREEC'"
# update --check: 가짜 릴리스 tarball(file://)과 가짜 root 로 실제 스크립트를 돌린다
build_render "$T/r"; R="$T/r"; FR="$T/fr"; mkdir -p "$FR/etc/tst" "$FR/opt/tst/compose/n8n" "$FR/kit"
fakeify host/sbin/tst-update "$FR/upd"
sed -i -e "s#/opt/devmaru-kit#$FR/kit#g" -e 's/\[ "\$(id -u)" = 0 \]/true/' "$FR/upd"
echo "PFX=tst" > "$FR/etc/tst/site.env"; echo "MODULES='postgres n8n'" >> "$FR/etc/tst/site.env"; echo 1.12.1 > "$FR/kit/VERSION"
printf 'services:\n  n8n:\n    image: n8nio/n8n:2.47.5\n' > "$FR/opt/tst/compose/n8n/compose.yml"
K="$T/pkg/devmaru-kit-1.12.2"; mkdir -p "$K/lib" "$K/tree/compose/n8n"; echo 1.12.2 > "$K/VERSION"; printf '## 1.12.2\n- 시험\n' > "$K/CHANGELOG.md"
cp "$G" "$K/lib/"; cp "$TREEC" "$K/tree/compose/n8n/"
tar -C "$T/pkg" -czf "$T/pkg/k.tar.gz" devmaru-kit-1.12.2; ( cd "$T/pkg" && sha256sum k.tar.gz > k.tar.gz.sha256 )
mkdir -p "$N8N_DATA"; echo x > "$N8N_DATA/config"
unset DEVMARU_MODULES
o=$(N8N_SITE="$FR/etc/tst/site.env" FAKE_IMG=n8nio/n8n:2.47.5 bash "$FR/upd" --check "file://$T/pkg/k.tar.gz" 2>&1); rc=$?
chk "update --check: rc 0·변경 내역 구역 안에 보류 표시" bash -c "[ $rc = 0 ] && sed -n '/변경 내역/,/^=====/p' <<<'$o' | grep -q '경고: n8n 메이저 변경 보류'"
o=$(N8N_SITE="$FR/etc/tst/site.env" FAKE_IMG=n8nio/n8n:2.47.5 bash "$FR/upd" --check --n8n-major-ok "file://$T/pkg/k.tar.gz" 2>&1)
chk "update --check --n8n-major-ok: «허용됨»" grep -q '허용됨' <<<"$o"
o=$(N8N_SITE="$FR/etc/tst/site.env" FAKE_IMG=n8nio/n8n:2.47.5 DEVMARU_MODULES=postgres bash "$FR/upd" --check "file://$T/pkg/k.tar.gz" 2>&1); rc=$?
chk "update --check, n8n 모듈 없음: n8n 줄 없음" bash -c "[ $rc = 0 ] && ! grep -q n8n <<<'$o'"
finish
