#!/usr/bin/env bash
# Obsidian 동기화(선택 모듈 obsidian, 1.14.0): CouchDB(vault-couchdb) 기동 → 초기 설정(init) → 건강 확인 → H3 자체 점검 → 생성기 의존성 미리 받기. 회원 데몬은 회원별로 켠다(docs/OBSIDIAN.md).
# 꺼짐 + 켠 적 없음(레지스트리·데이터·컨테이너 없음): 아무것도 하지 않는다(docker 도 부르지 않는다). 꺼짐 + 켠 적 있음: 회원 데몬·vault-couchdb 를 «정지»만 한다(데이터·비밀·레지스트리 보존).
# 켬: 정지돼 있던 회원 데몬(레지스트리 enabled)은 다시 시작한다. Caddy 조각·환경 파일은 50 단계가 맞춘다(이 단계는 그 뒤).
set -uo pipefail
O=/opt/$PFX; S=/srv/$PFX; ENVF=$O/config/env/vault.env; CMP=$O/compose/vault; LIBX=/usr/local/libexec/$PFX-vault; NET=$PFX-vault-net; CN=vault-couchdb
REG=$O/config/vaults.json; DATA=$S/services/vault/couchdb/data; INIT=/usr/local/sbin/$PFX-vault-couchdb-init
echo "== Obsidian 동기화(obsidian)"
fail(){ echo "실패: $*"; echo "결과: 실패"; exit 1; }
case " $DEVMARU_MODULES " in *" obsidian "*) ON=1;; *) ON=0;; esac
daemons(){ docker ps -a --format '{{.Names}}' 2>/dev/null | grep -E "^$PFX-vault-[a-z]" || true; }   # 회원 데몬 @@PFX@@-vault-<ID> (네트워크 이름은 컨테이너가 아니다)
if [ "$ON" = 0 ]; then
  if [ -e "$REG" ] || [ -d "$DATA" ] || [ -d "$S/vaults" ]; then   # 켠 적 있음 — 정지만(삭제 아님)
    for c in $(daemons); do docker stop "$c" >/dev/null 2>&1 && echo "성공: 정지 $c"; done
    docker stop "$CN" >/dev/null 2>&1 && echo "성공: 정지 $CN"
    echo "안내: obsidian 모듈을 껐습니다 — 데이터·비밀·레지스트리는 그대로($S/vaults · $DATA · $O/config/vaults*). 다시 켜면 이어서 씁니다(docs/OBSIDIAN.md)"
  else echo "안내: obsidian 모듈을 선택하지 않아 건너뜀"; fi
  echo "결과: 통과"; exit 0
fi
[ -x "$INIT" ] && [ -r "$LIBX/couchdb.compose.yml" ] && [ -s "$ENVF" ] || fail "obsidian 도구·설정이 없습니다(20·30 단계를 다시 실행하세요)"
PORT=$(sed -n 's/^VAULT_PORT=//p' "$ENVF" | head -1); PORT=${PORT:-5985}
install -d -m 0755 "$S/vaults" "$S/services/vault" "$CMP"; install -d -m 0700 "$O/config/vaults"; install -d -o 5984 -g 5984 -m 0750 "$DATA"   # 회원 폴더 상위(0755)는 회원 폴더(0700)를 가리지 않는다 — dev-container-create 는 폴더가 있는 회원만 마운트한다
docker network inspect "$NET" >/dev/null 2>&1 || docker network create "$NET" >/dev/null || fail "docker 네트워크 $NET 생성 실패"
install -m 0644 "$LIBX/couchdb.compose.yml" "$CMP/compose.yml" || fail "compose.yml 배치 실패"
VAULT_PORT=$PORT docker compose -p vault -f "$CMP/compose.yml" up -d "$CN" >/dev/null 2>&1 || fail "vault-couchdb 기동 실패(docker logs $CN)"
"$INIT" "$ENVF" >/dev/null || fail "$PFX-vault-couchdb-init 실패(up 뒤에는 항상 init 을 다시 한다 — 컨테이너를 새로 만들면 설정이 사라진다)"
for _ in $(seq 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' "$CN" 2>/dev/null)" = healthy ] && break; sleep 2; done
[ "$(docker inspect -f '{{.State.Health.Status}}' "$CN" 2>/dev/null)" = healthy ] || fail "$CN 가 건강해지지 않았습니다(docker logs $CN)"
[ "$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://127.0.0.1:$PORT/" 2>/dev/null)" = 401 ] || fail "무인증 요청이 401 이 아닙니다(require_valid_user 미적용)"
echo "성공: vault-couchdb 동작(127.0.0.1:$PORT, 무인증 401)"
for c in $(daemons); do   # 껐다 다시 켠 경우: 레지스트리에서 enabled 인 회원 데몬만 다시 시작
  id=${c#"$PFX"-vault-}; [ "$(python3 -I -c 'import json,sys; print(any(e.get("id")==sys.argv[2] and e.get("enabled") for e in json.load(open(sys.argv[1]))))' "$REG" "$id" 2>/dev/null)" = True ] \
    && [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" != true ] && { docker start "$c" >/dev/null 2>&1 && echo "성공: 다시 시작 $c" || echo "경고: $c 를 시작하지 못함(sudo $PFX-vault-admin status)"; }
done
# H3 자체 점검: 관리자 자격 요청은 프록시에서 403, 대조 요청은 401 — Caddy 가 관리자 이름 접두어(환경 변수)를 받았는지 확인한다. 자동 재시작은 하지 않는다.
h3code(){ local i c=000; for i in 1 2 3 4 5; do c=$(printf 'user = "%s:wrong-%s"\n' "$1" "$RANDOM$RANDOM" | curl -sk -o /dev/null -K - --max-time 10 --resolve "$VAULT_HOST:443:127.0.0.1" -w '%{http_code}' "https://$VAULT_HOST/_session" 2>/dev/null) || c=000; [ "$c" != 000 ] && break; sleep "${H3_SLEEP:-3}"; done; echo "$c"; }
adm=$(sed -n 's/^COUCHDB_USER=//p' "$ENVF" | head -1); ca=$(h3code "$adm"); cc=$(h3code "ctl-$RANDOM$RANDOM")
if [ "$ca" = 403 ] && [ "$cc" = 401 ]; then echo "성공: H3 자체 점검 — 관리자 자격 요청 403(프록시 차단), 대조 요청 401"
elif [ "$ca" = 401 ]; then echo "경고: H3 자체 점검 — 관리자 자격 요청이 403 이 아니라 401: Caddy 가 환경 변수를 못 받았습니다. 조치: sudo systemctl restart caddy (모든 사이트가 1~3초 끊김 — 자동으로 하지 않았습니다)"
else echo "경고: H3 자체 점검 확인 못 함(관리자 $ca · 대조 $cc) — 인증서 발급 중이거나 DNS 가 아직일 수 있습니다. 나중에 관리자 이름으로 https://$VAULT_HOST/_session 에 틀린 비밀번호를 보내 403 인지 직접 확인하세요"; fi
# 생성기 의존성 미리 받기(실패해도 계속 — $PFX-vault-setup-uri 가 처음 쓸 때 다시 시도한다): 핀 해시를 검증한 생성기 라이브러리 + deno 의존성 캐시
T=/usr/local/sbin/$PFX-vault-setup-uri; gh=$(grep -oE '^GEN_SHA=[0-9a-f]{40}' "$T" | cut -d= -f2); img=$(grep -oE 'denoland/deno:[^}" ]+' "$T" | head -1)
pw(){ local f h
  for f in generate_setup_uri.ts livesync-commonlib.ts; do h=$(grep -oE "\[$f\]=[0-9a-f]{64}" "$T" | cut -d= -f2)
    [ -f "$LIBX/$f" ] || curl -fsS --max-time 60 -o "$LIBX/$f" "https://raw.githubusercontent.com/vrtmrz/obsidian-livesync/$gh/utils/setup/$f" 2>/dev/null || { rm -f "$LIBX/$f"; return 1; }
    [ "$(sha256sum "$LIBX/$f" | cut -c1-64)" = "$h" ] || { rm -f "$LIBX/$f"; return 1; }; done
  chmod a+rx "$LIBX"; chmod a+r "$LIBX"/*.ts "$LIBX/deno.lock"; install -d -m 0755 "$LIBX/deno-cache"
  timeout 300 docker run --rm --cap-drop ALL --security-opt no-new-privileges --memory 512m --pids-limit 256 -e DENO_DIR=/cache --user "$(id -u):$(id -g)" -v "$LIBX:/gen:ro" -v "$LIBX/deno-cache:/cache" "$img" cache --frozen --lock=/gen/deno.lock /gen/gen.ts >/dev/null 2>&1 && chmod -R a+rX "$LIBX/deno-cache"; }
if [ -n "$gh" ] && [ -n "$img" ]; then pw && echo "성공: Setup URI 생성기 의존성 준비" || echo "경고: 생성기 의존성 준비 실패(네트워크?) — 첫 $PFX-vault-setup-uri 실행 때 다시 시도합니다"; fi
echo "안내: 회원별 연결 — sudo $PFX-member-vault-setup <ID> → $PFX-member-recreate-one <ID> → $PFX-vault-admin enable <ID> → $PFX-vault-deliver <ID> (docs/OBSIDIAN.md)"
echo "결과: 통과"
