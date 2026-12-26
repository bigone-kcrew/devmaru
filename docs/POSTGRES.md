# PostgreSQL — 버전과 메이저 이행

> 관련: [PINS](PINS.md) · [N8N](N8N.md) · [OPERATIONS](OPERATIONS.md)

## 1. 킷이 쓰는 PostgreSQL

| 구분 | 값 |
|---|---|
| 새 설치(1.21.0 부터) | **PostgreSQL 19.0** + pgvector 1.0.0 + pg_bigm v1.2-20261118 — 이미지 `<접두어>-postgres:19-pgvector100-bigm` |
| 1.20.0 까지 | PostgreSQL 18.7 + pgvector 0.8.7 — 이미지 `<접두어>-postgres:18-pgvector087-bigm` |
| 베이스 | 공식 `postgres:19.0-bookworm`(digest 고정). **bookworm 유지**: 태그 없는 이미지는 더 새 glibc 라 텍스트 정렬 규칙이 바뀌어 인덱스를 다시 만들어야 합니다 |
| 데이터 위치 | `/srv/<접두어>/nvme/postgres/main`(컨테이너 안 `/var/lib/postgresql/data`) — 메이저가 바뀌어도 같음 |

## 2. 왜 `update` 가 PostgreSQL 만 «보류» 하나

PostgreSQL 은 **데이터 디렉터리가 메이저 버전에 묶여** 있어, 19 서버는 18 데이터를 읽지 못하고 기동을 거부합니다. 킷의 `update` 는 이미지 태그만 바꾸므로, 기존 설치(18)에 19 이미지를 그대로 주면 데이터베이스가 올라오지 않습니다(n8n·회원 DB·mem0 가 모두 멈춤).

그래서 1.21.0 부터 `sudo <접두어>-update` 는 PostgreSQL 의 메이저가 다르면 **compose 의 image 줄을 지금 실행 중인 이미지로 되돌려** 18 을 유지합니다(`--check` 로 미리 볼 수 있음). 같은 메이저 안의 변경(예: 확장 판만 바뀐 이미지)은 그대로 진행합니다. 새 설치는 처음부터 19 입니다.
> **킷은 데이터 자동 변환을 하지 않습니다.** 변환 경로(`pg_upgrade`·덤프 복원)를 실제 환경에서 시험하지 못한 채 넣지 않기로 했습니다. 18 을 계속 써도 당분간 문제 없습니다(공식 지원 기간 안).

## 3. 18 → 19 수동 이행(선택) — 이 절차는 킷에서 시험하지 않았습니다

운영 서버(킷이 아닌 별도 키트)는 `pg_upgrade --copy` 로 옮겼습니다. 아래는 더 단순한 **덤프·복원** 방식이며, 반드시 **백업과 되돌리는 방법를 먼저 확인**한 뒤 점검 시간에 하세요.

1. 백업과 덤프(18 이 실행 중일 때): `sudo <접두어>-backup-run` 그리고 `docker exec postgres pg_dumpall -U postgres > /var/backups/<접두어>/pg18-all.sql` (용량·내용 확인).
2. 쓰는 쪽을 멈춤: n8n·회원 앱 등 DB 를 쓰는 컨테이너(`docker stop n8n` 등).
3. `docker stop postgres` → 옛 데이터 폴더를 **옮겨 보존**: `mv /srv/<접두어>/nvme/postgres/main /srv/<접두어>/nvme/postgres/main.pg18`.
4. `/opt/<접두어>/compose/postgres/compose.yml` 의 `image:` 를 `<접두어>-postgres:19-pgvector100-bigm` 로 고치고 `docker compose up -d`(빈 19 클러스터가 `postgres.env` 의 비밀번호로 만들어짐. 이미지가 없으면 먼저 `docker build -t <접두어>-postgres:19-pgvector100-bigm /opt/<접두어>/images/postgres`).
5. 복원: `docker exec -i postgres psql -U postgres -f - < /var/backups/<접두어>/pg18-all.sql` 뒤 오류 줄이 없는지 확인, 각 DB 의 확장(`\dx`)이 vector 1.0.0·pg_bigm 1.2 인지 확인(필요하면 `ALTER EXTENSION vector UPDATE;`).
6. 쓰는 쪽을 켜고 동작 확인. 문제가 있으면 compose 를 18 이미지로 되돌리고 `main.pg18` 을 `main` 으로 되돌립니다.

**주의 — 설정 파일을 옮길 때**: 18 의 `postgresql.auto.conf` 에 `io_workers` 가 있으면 19 에서는 사라진 설정이라(→ `io_min_workers`·`io_max_workers`) 그대로 옮기면 서버가 기동을 거부합니다. 덤프 복원은 설정을 옮기지 않으니 해당 없지만, `pg_upgrade` 를 쓴다면 이 줄을 지우세요.
