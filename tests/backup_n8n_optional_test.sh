#!/usr/bin/env bash
# DR 스냅샷의 PostgreSQL 덤프 단계 시험 — n8n 데이터베이스가 없는 설치에서도 통과하고, 있으면 지금처럼 덤프(비면 실패)한다.
# 가짜 docker 로 «데이터베이스 존재 여부»만 흉내 낸다(실제 Docker·DB 없음). 실행: bash kit/tests/backup_n8n_optional_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
S="$T/r/host/sbin/tst-dr-backup-create"
# 스크립트의 [2/8] 구간만 잘라 시험한다
sed -n "/^echo '\[2\/8\]/,/^echo '\[3\/8\]/p" "$S" | sed '$d' > "$T/sec.sh"
chk "2/8 구간을 잘라냄" [ -s "$T/sec.sh" ]
mkdir -p "$T/bin"
cat > "$T/bin/docker" <<'D'
#!/bin/bash
# HAS_N8N=1 이면 n8n DB 가 있는 것처럼, N8N_EMPTY=1 이면 n8n 덤프가 빈 출력
case "$*" in
  *psql*pg_database*) [ "${HAS_N8N:-}" = 1 ] && echo 1 ;;
  *pg_dumpall*) echo "-- globals" ;;
  *pg_dump*) db="${@: -1}"; [ "$db" = n8n ] && [ "${HAS_N8N:-}" != 1 ] && { echo "pg_dump: error: FATAL: database \"n8n\" does not exist" >&2; exit 1; }; [ "$db" = n8n ] && [ "${N8N_EMPTY:-}" = 1 ] && exit 0; echo "dump $db" ;;
esac
exit 0
D
chmod +x "$T/bin/docker"
run(){ STAGE="$T/stage"; rm -rf "$STAGE"; ( set -e; export STAGE PATH="$T/bin:$PATH"; fail(){ echo "FAIL: $*"; exit 1; }; pass(){ echo "PASS: $*"; }; source "$T/sec.sh" ) > "$T/out" 2>&1; }
run; rc=$?
chk "n8n DB 없음: 성공" [ $rc = 0 ]
chk "n8n DB 없음: SKIP 메시지" grep -q 'SKIP: n8n 데이터베이스가 없어 건너뜀' "$T/out"
chk "n8n DB 없음: n8n.dump 안 만들고 postgres 만 덤프" bash -c "[ ! -e '$T/stage/postgres/n8n.dump' ] && [ -s '$T/stage/postgres/postgres.dump' ] && [ -s '$T/stage/postgres/globals.sql' ]"
HAS_N8N=1 run; rc=$?
chk "n8n DB 있음: 성공·n8n.dump 생성·SKIP 없음" bash -c "[ $rc = 0 ] && [ -s '$T/stage/postgres/n8n.dump' ] && ! grep -q SKIP '$T/out'"
HAS_N8N=1 N8N_EMPTY=1 run; rc=$?
chk "n8n DB 있는데 덤프가 비면 실패(기존 동작)" bash -c "[ $rc != 0 ] && grep -q 'n8n.dump empty' '$T/out'"
finish
