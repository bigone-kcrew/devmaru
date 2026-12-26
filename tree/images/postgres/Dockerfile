# PostgreSQL 19.0 + pgvector 1.0.0 + pg_bigm v1.2-20261118 (verified 2026-12-26).
# - Base is the official postgres image pinned by digest (rebuilt tags cannot change the result).
#   MUST stay on -bookworm (glibc 2.36): the unsuffixed tag is trixie (glibc 2.41), which changes
#   text collation and forces a REINDEX of every text btree index.
# - pgvector and pg_bigm are built from tags and the commit is verified.
# - Server headers are pinned to the server version ($PG_VERSION); the pg_bigm out-of-range-read
#   fix only takes effect when built against 18.2+ headers (19.x qualifies).
# - Multi-stage: pgvector/pg_bigm are compiled in a builder stage (build-essential needs the newest libc6-dev/libc6,
#   so libc6 must NOT be held there); the final image stays on the pinned base and only receives the built files,
#   so its glibc (collation safety) never changes.
ARG PG_BASE=postgres:19.0-bookworm@sha256:4883da92f5782327992f60b6ce96c4f20040c73bad8486cf8c40f9ed4c0b578b
FROM ${PG_BASE} AS builder

ARG PGVECTOR_REF=v1.0.0
ARG PGVECTOR_SHA=5ffa949c3f286ec8fe3b37ec4c17dd24d2522afc
ARG PG_BIGM_REF=v1.2-20261118
ARG PG_BIGM_SHA=a372ba66e192bc2cdc9dfe6e482d167fecc9a1c2

# Keep @@BRAND@@'s existing persistent-volume contract.
ENV PGDATA=/var/lib/postgresql/data

RUN set -eux \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential ca-certificates git "postgresql-server-dev-$PG_MAJOR=$PG_VERSION" \
    && git clone --depth 1 --branch "$PGVECTOR_REF" https://github.com/pgvector/pgvector.git /tmp/pgvector \
    && test "$(git -C /tmp/pgvector rev-parse HEAD)" = "$PGVECTOR_SHA" \
    && make -C /tmp/pgvector OPTFLAGS="" \
    && make -C /tmp/pgvector install DESTDIR=/out \
    && mkdir -p /out/usr/share/doc/pgvector \
    && cp /tmp/pgvector/LICENSE /tmp/pgvector/README.md /out/usr/share/doc/pgvector \
    && git clone --depth 1 --branch "$PG_BIGM_REF" https://github.com/pgbigm/pg_bigm.git /tmp/pg_bigm \
    && test "$(git -C /tmp/pg_bigm rev-parse HEAD)" = "$PG_BIGM_SHA" \
    && make -C /tmp/pg_bigm USE_PGXS=1 \
    && make -C /tmp/pg_bigm USE_PGXS=1 install DESTDIR=/out

# 최종 이미지 — 베이스는 위와 같은 고정 이미지이고 glibc 는 건드리지 않는다.
FROM ${PG_BASE}
ENV PGDATA=/var/lib/postgresql/data
COPY --from=builder /out/ /
RUN set -eux \
    && ls "/usr/lib/postgresql/$PG_MAJOR/lib/vector.so" "/usr/lib/postgresql/$PG_MAJOR/lib/pg_bigm.so" \
    && ls "/usr/share/postgresql/$PG_MAJOR/extension/vector.control" "/usr/share/postgresql/$PG_MAJOR/extension/pg_bigm.control" \
    && dpkg-query -W libc-bin libc6 \
    && postgres --version
