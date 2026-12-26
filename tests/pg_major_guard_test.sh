#!/usr/bin/env bash
# PostgreSQL 메이저 변경 보호(1.21.0) 시험 — kit/lib/pg-major-guard.sh 와 그것을 부르는 20 단계·<접두어>-update --check·새 설치 핀.
# 가짜 docker(실행 중 이미지만 환경변수로 조절)만 쓴다. 실제 Docker·DB 없음. 실행: bash kit/tests/pg_major_guard_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
G="$H/kit/lib/pg-major-guard.sh"
mkdir -p "$T/bin"
cat > "$T/bin/docker" <<'D'
#!/bin/bash
# FAKE_IMG: 실행 중 postgres 이미지(비면 컨테이너 없음)
echo "docker $*" >> "$T/docker.log"
case "$*" in
  *inspect*Config.Image*) [ -n "${FAKE_IMG:-}" ] && echo "$FAKE_IMG" || exit 1;;
esac
exit 0
D
chmod +x "$T/bin/docker"
export T PATH="$T/bin:$PATH" PFX=tst PG_DATA="$T/srv/pg/main"
C="$T/compose.yml"; OLD18=tst-postgres:18-pgvector087-bigm; NEW19=tst-postgres:19-pgvector100-bigm
setup(){ # <새 핀> [데이터 있음 1]
  rm -rf "$T/srv" "$T/docker.log"; mkdir -p "$PG_DATA"; [ "${2:-}" = 1 ] && echo 18 > "$PG_DATA/PG_VERSION"
  printf 'services:\n  postgres:\n    image: %s\n    container_name: postgres\n' "$1" > "$C"; }
img(){ sed -n 's/^ *image: //p' "$C"; }
run(){ bash "$G" apply "$C" "${1:-}" > "$T/out" 2>&1; }

echo "== 1. 새 설치(컨테이너·데이터 없음) → 새 핀"
setup $NEW19; FAKE_IMG= run; rc=$?
chk "rc 0·이미지 19·새 설치 안내" bash -c "[ $rc = 0 ] && [ '$(img)' = $NEW19 ] && grep -q '새 설치' '$T/out'"

echo "== 2. 18 실행 중 → 새 핀 19: 보류(compose 를 18 로 되돌림), 아무것도 정지·변환하지 않음"
setup $NEW19 1; FAKE_IMG=$OLD18 run; rc=$?
chk "rc 0·compose 이미지 18 로 되돌림" bash -c "[ $rc = 0 ] && [ '$(img)' = $OLD18 ]"
chk "보류 안내와 수동 절차 문서 이름 출력" bash -c "grep -q '^경고: PostgreSQL 메이저 변경 보류' '$T/out' && grep -q 'docs/POSTGRES.md' '$T/out'"
chk "docker 는 inspect 만(정지·덤프·실행 없음)" bash -c "! grep -qvE '^docker (inspect|ps)' '$T/docker.log'"

echo "== 3. 컨테이너는 없고 데이터만: 이전 compose 이미지(18)로 보류"
setup $NEW19 1; FAKE_IMG= run $OLD18; rc=$?
chk "rc 0·compose 이미지 18" bash -c "[ $rc = 0 ] && [ '$(img)' = $OLD18 ]"
setup $NEW19 1; FAKE_IMG= run ""; rc=$?
chk "이전 이미지를 알 수 없으면 rc 1·compose 는 그대로" bash -c "[ $rc = 1 ] && [ '$(img)' = $NEW19 ] && grep -q '^실패: PostgreSQL 데이터는 있는데' '$T/out'"

echo "== 4. 이미 19 이고 새 핀도 19: 그대로"
setup $NEW19 1; FAKE_IMG=$NEW19 run; rc=$?
chk "rc 0·변경 없음" bash -c "[ $rc = 0 ] && [ '$(img)' = $NEW19 ] && [ ! -s '$T/out' ]"

echo "== 5. 같은 메이저(18) 안의 이미지 변경: 진행·백업 권고"
setup tst-postgres:18-pgvector088-bigm 1; FAKE_IMG=$OLD18 run; rc=$?
chk "rc 0·새 핀 유지·같은 메이저 안내" bash -c "[ $rc = 0 ] && [ '$(img)' = tst-postgres:18-pgvector088-bigm ] && grep -q '같은 메이저' '$T/out'"

echo "== 6. 숫자로 시작하지 않는 태그(latest)는 메이저 변경으로 보고 보류"
setup tst-postgres:latest 1; FAKE_IMG=$OLD18 run
chk "compose 이미지 18 유지" [ "$(img)" = $OLD18 ]

echo "== 7. status(읽기 전용)"
setup $NEW19 1
o=$(FAKE_IMG=$OLD18 bash "$G" status $NEW19)
chk "보류 표시" bash -c "grep -q '^경고: PostgreSQL 메이저 변경 보류 — 실행 중 $OLD18, 새 핀 $NEW19' <<<'$o'"
o=$(FAKE_IMG=$NEW19 bash "$G" status $NEW19); chk "같음 표시" grep -q '변경 없음' <<<"$o"
rm -rf "$PG_DATA"; o=$(FAKE_IMG= bash "$G" status $NEW19); chk "새 설치 표시" grep -q '새 설치' <<<"$o"
chk "status 는 compose 를 바꾸지 않음" bash -c "[ '$(img)' = $NEW19 ]"

echo "== 8. 연결: 20 단계 · update --check · 새 설치 핀·Dockerfile"
S20="$H/kit/stages/20-deploy.sh"
chk "20 단계: 덮어쓰기 전 이전 핀(PGP)을 읽고 compose 배포 뒤 apply·실패 시 중단" bash -c "grep -q '^PGP=' '$S20' && grep -q 'pg-major-guard.sh\" apply \"\$O/compose/postgres/compose.yml\" \"\$PGP\" || exit 1' '$S20' && [ \$(grep -n '^PGP=' '$S20' | head -1 | cut -d: -f1) -lt \$(grep -n 'cp_tree images/postgres' '$S20' | head -1 | cut -d: -f1) ]"
chk "<접두어>-update: 판단 한 줄(pg-major-guard status)" grep -q "pg-major-guard status" "$H/kit/tree/host/sbin/@@PFX@@-update"
chk "compose 새 핀 = 19-pgvector100-bigm" grep -q "image: @@PFX@@-postgres:19-pgvector100-bigm" "$H/kit/tree/compose/postgres/compose.yml"
chk "설치기 빌드 태그·설정 env 도 19" bash -c "grep -q '19-pgvector100-bigm' '$H/kit/stages/40-services.sh' && grep -q 'POSTGRES_IMAGE=\$PFX-postgres:19-pgvector100-bigm' '$H/kit/stages/30-config.sh' && ! grep -q '18-pgvector087' '$H/kit/stages/40-services.sh' '$H/kit/stages/30-config.sh'"
DF="$H/kit/tree/images/postgres/Dockerfile"
chk "Dockerfile: 19.0-bookworm digest 고정 · pgvector v1.0.0 SHA" bash -c "grep -q '^ARG PG_BASE=postgres:19.0-bookworm@sha256:[0-9a-f]\{64\}' '$DF' && grep -q 'ARG PGVECTOR_REF=v1.0.0' '$DF' && grep -q 'ARG PGVECTOR_SHA=5ffa949c3f286ec8fe3b37ec4c17dd24d2522afc' '$DF'"
chk "문서 docs/POSTGRES.md 존재" test -s "$H/kit/docs/POSTGRES.md"
finish
