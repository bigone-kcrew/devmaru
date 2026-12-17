#!/usr/bin/env bash
# 보안 검토 H2 반영: 생성기는 --network none 컨테이너라 CouchDB 에 접속하지 않는다(생성만). 비밀은 docker argv·-e 에 없고 stdin 으로만 간다(docker 대역으로 argv 기록해 단언).
# Task 1 시험: 일회용 컨테이너만. VM·docker 전용(run-all 대상 아님): bash kit/tests/docker/obsidian-setup-uri.sh
# 변형 b(기본, E2EE 켬) / a(--no-e2ee, encrypt=false 보조) 각각 단언 + pathNormalizationVersion=1 + NFD/NFC 시험. 비밀은 파일·환경변수로만, 출력은 마스킹.
set -uo pipefail
source "$(dirname "$0")/../obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
W=${W:-$HOME/vtask6/uri}; P=vtask6u; NET=$P-net; CLI=ghcr.io/vrtmrz/livesync-cli:1.0.56-cli@sha256:74abb9af68e373c7b4683399220a215265f440220437151eb31ca468be22247c
COUCH=couchdb:3; DENO_IMAGE=denoland/deno:2.5.6@sha256:3ea71953ff50e3ff15c377ead1a8521f624e2f43d27713675a8bed7b33f166aa; U=$(id -u):$(id -g); FAIL=0
export LIB_DIR=$W/lib
mkdir -p "$W" "$LIB_DIR"; chmod 700 "$W"; cp "$KIT/setup-uri/dec.ts" "$LIB_DIR/dec.ts"
cleanup() { docker rm -fv $(docker ps -aq --filter "name=^$P-") >/dev/null 2>&1; docker network rm $NET >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
ok()   { echo "PASS  $*"; }
bad()  { echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk()  { local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
die()  { echo "ABORT $*"; exit 99; }
rnd()  { head -c18 /dev/urandom | base64 | tr '+/' '-_' | tr -d =; }
cdb()  { docker exec -i $P-couch sh -c 'curl -sS -u "$COUCHDB_USER:$COUCHDB_PASSWORD" -H "Content-Type: application/json" "$@"' _ "$@"; }
cli()  { docker run --rm -i --user $U --memory 512m --network $NET -v "$1:/cfg" -v "$2:/data" -v "$3:/vault" $CLI "${@:4}"; }
dec()  { docker run --rm --user $U --memory 512m -e DENO_DIR=/tmp/deno -v "$LIB_DIR:/gen:ro" -v "$1:/o:ro" $DENO_IMAGE run --allow-read=/gen,/o,/tmp/deno --allow-write=/tmp/deno --allow-net --allow-env /gen/dec.ts /o 2>/dev/null; }
# Task 5: 데몬 설정 패치 = setup 직후 기기 로컬 설정에 liveSync=true (생성기 기본 false=60초 폴링)
patch_daemon_settings() { sed -i 's/"liveSync": false/"liveSync": true/' "$1"; }
mask() { sed -E 's/("(idDerivationKey|passphrase|couchDB_PASSWORD)": *")[^"]+/\1***/'; }

docker network create $NET >/dev/null || die network
export COUCHDB_USER=admin COUCHDB_PASSWORD=$(rnd)
docker run -d --name $P-couch --network $NET --memory 512m -e COUCHDB_USER -e COUCHDB_PASSWORD -p 127.0.0.1::5984 $COUCH >/dev/null || die couch
for i in $(seq 30); do [ "$(cdb -o /dev/null -w '%{http_code}' http://localhost:5984/_up)" = 200 ] && break; sleep 2; done
cdb -X POST http://localhost:5984/_cluster_setup -d '{"action":"enable_single_node","bind_address":"0.0.0.0","username":"admin","password":"'$COUCHDB_PASSWORD'","singlenode":true}' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/couchdb/max_document_size -d '"50000000"' >/dev/null
cdb -X PUT http://localhost:5984/_node/_local/_config/chttpd/max_http_request_size -d '"4294967296"' >/dev/null

run_variant() {
  local V=$1 D=$W/$1; local DB=vault-t$V MU=v_t$V MP; MP=$(rnd)
  echo "== 변형 $V =="; mkdir -p $D/{gen,regen,cfgA,cfgB,dbA,dbB,vA,vB,cfgR,dbR,vR}; chmod -R 700 $D
  cdb -X PUT http://localhost:5984/_users/org.couchdb.user:$MU -d '{"name":"'$MU'","password":"'$MP'","roles":[],"type":"user"}' >/dev/null
  cdb -X PUT http://localhost:5984/$DB >/dev/null
  cdb -X PUT http://localhost:5984/$DB/_security -d '{"admins":{"names":[],"roles":[]},"members":{"names":["'$MU'"],"roles":[]}}' >/dev/null
  export LIVESYNC_HOST=http://$P-couch:5984 LIVESYNC_USER=$MU LIVESYNC_PASS=$MP LIVESYNC_DB=$DB LIVESYNC_PASSPHRASE=$(rnd) uri_mode=ephemeral
  local flag=; [ $V = a ] && flag=--no-e2ee
  unset id_recovery_code
  chk "[$V] 생성기 실행(uri_mode=ephemeral)" "$KIT/bin/tst-vault-setup-uri" t$V --out $D/gen $flag >/dev/null
  chk "[$V] 복구 코드 형식 ^sls-id-v1:[0-9a-f]{64}\$" grep -Eq '^sls-id-v1:[0-9a-f]{64}$' $D/gen/recovery
  chk "[$V] uri 파일은 obsidian://setuplivesync" grep -q '^obsidian://setuplivesync' $D/gen/uri
  chk "[$V] uri-until: ms epoch(미래·7일 이내) 또는 none, 0600, usable-until 파일은 남지 않음" bash -c 'u=$(cat "$0/uri-until"); [ ! -e "$0/usable-until" ] && [ "$(stat -c %a "$0/uri-until")" = 600 ] && { [ "$u" = none ] || { [[ $u =~ ^[0-9]{13}$ ]] && n=$(date +%s%3N) && [ "$u" -gt "$n" ] && [ "$u" -lt $((n+7*86400000)) ]; }; }' $D/gen
  echo "INFO  [$V] URI 유효 창: $(cat $D/gen/uri-until) (ms epoch; 남은 초 $(( ($(cat $D/gen/uri-until) - $(date +%s%3N)) / 1000 )))" 2>/dev/null
  local URI PASS; URI=$(cat $D/gen/uri); PASS=$(cat $D/gen/uri-pass)
  for N in A B; do
    cli $D/cfg$N $D/db$N $D/v$N init-settings /cfg/s.json >/dev/null 2>&1 || die "init-settings $N"
    printf '%s\n' "$PASS" | cli $D/cfg$N $D/db$N $D/v$N --settings /cfg/s.json --vault /vault setup "$URI" >/dev/null 2>$D/err$N || { head -c300 $D/err$N | mask; die "setup $N"; }
  done
  local S=$D/cfgA/s.json
  # CLI 는 setup 때 idDerivationKey 를 암호화 보관(encryptedIdDerivationKey)하고 평문 칸은 비운다
  chk "[$V] 적용 설정에 pathNormalizationVersion 키" grep -q '"pathNormalizationVersion"' $S
  chk "[$V] 적용 설정 pathNormalizationVersion=1" grep -Eq '"pathNormalizationVersion": *1[,}]?$' $S
  chk "[$V] 적용 설정 idDerivationVersion=1" grep -Eq '"idDerivationVersion": *1' $S
  chk "[$V] 적용 설정에 encryptedIdDerivationKey(비어있지 않음)" grep -Eq '"encryptedIdDerivationKey": *"[^"]{20,}"' $S
  local DI; DI=$(dec $D/gen); echo "      (URI 복호, 비밀 제외) $DI"
  chk "[$V] URI 의 idDerivationKey 64자·복구 코드와 일치" bash -c 'grep -q "key_len=64 key_matches_recovery=true" <<<"$0"' "$DI"
  chk "[$V] URI 의 pathNormalizationVersion=1" bash -c 'grep -q " pnv=1 " <<<"$0"' "$DI"
  chk "[$V] URI 의 idDerivationVersion=1" bash -c 'grep -q " idv=1 " <<<"$0"' "$DI"
  echo "      (마스킹) $(grep -E '"(pathNormalizationVersion|idDerivationVersion|encrypt|usePathObfuscation|liveSync)"' $S | tr -d '\n ')"
  if [ $V = a ]; then chk "[a] encrypt=false" grep -Eq '"encrypt": *false' $S; else chk "[b] encrypt=true" grep -Eq '"encrypt": *true' $S; fi
  # 복구 코드 재생성 → 같은 키
  export id_recovery_code=$(cat $D/gen/recovery)
  "$KIT/bin/tst-vault-setup-uri" t$V --out $D/regen $flag >/dev/null || die regen; unset id_recovery_code
  chk "[$V] 재생성 복구 코드 동일" cmp -s $D/gen/recovery $D/regen/recovery
  cli $D/cfgR $D/dbR $D/vR init-settings /cfg/s.json >/dev/null 2>&1
  printf '%s\n' "$(cat $D/regen/uri-pass)" | cli $D/cfgR $D/dbR $D/vR --settings /cfg/s.json --vault /vault setup "$(cat $D/regen/uri)" >/dev/null 2>&1 || die "setup regen"
  chk "[$V] 재생성 URI 의 키 지문이 원본과 동일" test "$(dec $D/regen | grep -o key_fp=[0-9a-f]*)" = "$(echo "$DI" | grep -o key_fp=[0-9a-f]*)"
  chk "[$V] 재생성 URI 적용 설정에도 encryptedIdDerivationKey" grep -Eq '"encryptedIdDerivationKey": *"[^"]{20,}"' $D/cfgR/s.json
  mkdir -p $D/gen2; "$KIT/bin/tst-vault-setup-uri" t$V --out $D/gen2 $flag >/dev/null || die gen2
  chk "[$V] 복구 코드 없이 새로 생성하면 키가 다름" bash -c '! cmp -s "$0" "$1"' $D/gen/recovery $D/gen2/recovery
  # H2: docker 대역으로 argv 를 기록 — 비밀이 argv 에 없고, 생성 단계는 --network none --user 65534 --read-only, -e 로 비밀을 넘기지 않음
  local SH=$W/shim AL=$W/argv.log; mkdir -p $SH $D/gen3; rm -f $AL
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec %s "$@"\n' "$AL" "$(command -v docker)" > $SH/docker; chmod +x $SH/docker
  PATH=$SH:$PATH "$KIT/bin/tst-vault-setup-uri" t$V --out $D/gen3 $flag >/dev/null || die gen3
  chk "[$V] (shim) 생성 산출 uri 있음" test -s $D/gen3/uri
  chk "[$V] 비밀(회원 비밀번호·패스프레이즈)이 docker argv 에 없음" bash -c '! grep -qF -e "$0" -e "$1" "$2"' "$MP" "$LIVESYNC_PASSPHRASE" "$AL"
  chk "[$V] 생성 단계 --network none --user 65534 --read-only" grep -Eq 'run .*--network none --user 65534 --read-only' "$AL"
  chk "[$V] docker -e 로 LIVESYNC 값 전달 없음" bash -c '! grep -q LIVESYNC "$0"' "$AL"
  chk "[$V] 생성 단계 --cached-only --frozen(실행 중 원격 의존성 없음)" grep -Eq -e '--cached-only --frozen --lock=/gen/deno.lock' "$AL"
  # 생성기 설정은 liveSync=false(60초 주기 폴링) → 데몬 설정에서 켠다(기기 로컬 설정, 다른 기기에 영향 없음)
  # Task 5 데몬 패치 헬퍼(setup 뒤 호출): URI 자체는 바꾸지 않는다
  for N in A B; do patch_daemon_settings $D/cfg$N/s.json; done
  chk "[$V] 데몬 설정 liveSync=true 로 전환" grep -q '"liveSync": true' $D/cfgA/s.json
  # 데몬: sync → mirror → daemon
  for N in A B; do
    cli $D/cfg$N $D/db$N $D/v$N --settings /cfg/s.json --vault /vault sync >$D/sync$N 2>&1 || { tail -c300 $D/sync$N | mask; die "sync $N"; }
    cli $D/cfg$N $D/db$N $D/v$N --settings /cfg/s.json --vault /vault mirror >/dev/null 2>&1 || die "mirror $N"
    docker run -d --name $P-d$N-$V --user $U --memory 512m --network $NET --stop-timeout 30 -v $D/cfg$N:/cfg -v $D/db$N:/data -v $D/v$N:/vault $CLI --settings /cfg/s.json --vault /vault daemon >/dev/null || die "daemon $N"
  done
  sleep 6
  [ -n "${PAUSE:-}" ] && { echo "paused $V"; sleep ${PAUSE}; }
  local MARK="MARKER-$(rnd)"; mkdir -p $D/vA/AI
  printf '# 시험\n%s\n한글 본문\n' "$MARK" > "$D/vA/AI/한글-note.md"
  local t=0 got=0; while [ $t -lt 20 ]; do [ -f "$D/vB/AI/한글-note.md" ] && got=1 && break; sleep 1; t=$((t+1)); done
  chk "[$V] A→B 파일 도착(${t}s)" test $got = 1
  [ $got = 1 ] || { for N in A B; do echo "--- 데몬 $N 로그(마스킹)"; docker logs --tail 12 $P-d$N-$V 2>&1 | mask | cut -c1-200; done; }
  chk "[$V] B 의 파일은 평문 md(내용 일치)" cmp -s "$D/vA/AI/한글-note.md" "$D/vB/AI/한글-note.md"
  printf 'from-B %s\n' "$MARK" > "$D/vB/back.md"; t=0; got=0; while [ $t -lt 20 ]; do [ -f "$D/vA/back.md" ] && got=1 && break; sleep 1; t=$((t+1)); done
  chk "[$V] B→A 파일 도착(${t}s)" test $got = 1
  sleep 3
  local ALL; ALL=$(cdb "http://localhost:5984/$DB/_all_docs?include_docs=true"); local N; N=$(echo "$ALL" | grep -o '"_id"' | wc -l)
  echo "      CouchDB 문서 수=$N"
  if [ $V = a ]; then
    chk "[a] CouchDB 문서에 평문 마커 있음" bash -c 'grep -q "$0" <<<"$1"' "$MARK" "$ALL"
  else
    chk "[b] CouchDB 문서에 평문 마커 없음(암호화)" bash -c '! grep -q "$0" <<<"$1"' "$MARK" "$ALL"
    chk "[b] CouchDB 문서에 파일명(한글-note) 평문 없음" bash -c '! grep -q "한글-note" <<<"$1"' _ "$ALL"
  fi
  # NFD/NFC: A 는 NFD 파일명, B 는 NFC 같은 이름(내용 다름) 동시 생성 → 결과를 단언 없이 기록
  python3 - "$D/vA/nfd" "$D/vB/nfd" <<'PY'
import os,sys,unicodedata as u
n="한글 파일"
for d,f,c in ((sys.argv[1],"NFD","content-from-A-NFD\n"),(sys.argv[2],"NFC","content-from-B-NFC\n")):
    os.makedirs(d,exist_ok=True); open(os.path.join(d,u.normalize(f,n)+".md"),"w").write(c)
PY
  sleep 25
  echo "      [NFD/NFC $V] 결과 기록:"
  python3 - "$D/vA/nfd" "$D/vB/nfd" <<'PY'
import os,sys,unicodedata as u
for d in sys.argv[1:]:
    for f in sorted(os.listdir(d)):
        form="NFC" if u.is_normalized("NFC",f) else "NFD"
        print("        %s: %s name=%s content=%r"%(d.split("/")[-2][-1:],form,f.encode("unicode_escape").decode()[:40],open(os.path.join(d,f)).read().strip()))
PY
  echo "      CouchDB nfd 문서(_id·충돌):"
  cdb "http://localhost:5984/$DB/_all_docs?conflicts=true&include_docs=true" | python3 -c '
import sys,json
for r in json.load(sys.stdin)["rows"]:
    d=r["doc"]
    if "nfd" in r["id"] or d.get("_conflicts"): print("        id=%r path=%r conflicts=%s deleted=%s"%(r["id"][:50],d.get("path")[:40],d.get("_conflicts"),d.get("deleted")))'
  for N in A B; do echo "      데몬$N 로그(nfd/conflict 관련)"; docker logs $P-d$N-$V 2>&1 | grep -iE 'conflict|nfd|한글|normaliz' | mask | cut -c1-200 | tail -5; done
  # 충돌 시험: 데몬 B 정지 → 같은 파일을 A·B 폴더에서 다르게 수정 → B 재기동 → 사이드카(멤버 자격 REST)·CLI(별도 DB 폴더)로 식별 가능한지 기록
  docker stop -t 30 $P-dB-$V >/dev/null; sleep 2
  printf 'edit-A %s\n' "$MARK" > "$D/vA/AI/한글-note.md"; sleep 8
  printf 'edit-B %s\n' "$MARK" > "$D/vB/AI/한글-note.md"
  docker start $P-dB-$V >/dev/null; sleep 30
  echo "      [충돌 $V] A 폴더: $(ls $D/vA/AI | tr '\n' ' ') / B 폴더: $(ls $D/vB/AI | tr '\n' ' ')"
  echo "      [충돌 $V] 내용 A: $(head -c 12 "$D/vA/AI/한글-note.md" | tr '\n' ' ') B: $(head -c 12 "$D/vB/AI/한글-note.md" | tr '\n' ' ')"
  echo "      [충돌 $V] 사이드카 REST(멤버 자격) _all_docs?conflicts=true:"
  curl_m() { docker exec $P-couch curl -sS -u "$MU:$MP" "$@"; }
  curl_m "http://localhost:5984/$DB/_all_docs?conflicts=true&include_docs=true" | python3 -c '
import sys,json
rows=json.load(sys.stdin)["rows"]; c=[r for r in rows if r["doc"].get("_conflicts")]
print("        문서 %d개, 충돌 문서 %d개"%(len(rows),len(c)))
for r in c: print("        충돌 id=%r path=%r type=%r conflicts=%s"%(r["id"][:60],r["doc"].get("path"),r["doc"].get("type"),r["doc"]["_conflicts"]))'
  echo "      [충돌 $V] _changes?conflicts=true 요약:"
  curl_m "http://localhost:5984/$DB/_changes?conflicts=true&style=all_docs" | python3 -c '
import sys,json
r=json.load(sys.stdin)["results"]; c=[x for x in r if len(x["changes"])>1]
print("        변경 %d건, 리비전 2개 이상 %d건: %s"%(len(r),len(c),[x["id"][:40] for x in c]))'
  echo "      [충돌 $V] CLI(별도 DB 폴더 cfgS/dbS, 라이브 데몬 폴더 아님):"
  mkdir -p $D/{cfgS,dbS,vS}; chmod -R 700 $D/cfgS $D/dbS $D/vS; cp $D/cfgA/s.json $D/cfgS/s.json
  cli $D/cfgS $D/dbS $D/vS --settings /cfg/s.json --vault /vault sync >$D/syncS 2>&1; echo "        sync rc=$? $(tail -c150 $D/syncS | mask | tr '\n' ' ')"
  set -f; for c in "ls" "ls *" "info AI/한글-note.md"; do echo "        \$ $c"; cli $D/cfgS $D/dbS $D/vS --settings /cfg/s.json --vault /vault $c 2>&1 | mask | cut -c1-200 | head -40 | sed 's/^/          /'; done; set +f
  chk "[$V] 데몬 컨테이너 실행 중" test "$(docker inspect -f '{{.State.Running}}' $P-dA-$V $P-dB-$V | sort -u)" = true
}
for v in ${VARIANTS:-b a}; do run_variant $v; done
echo "== 결과: FAIL=$FAIL =="; exit $FAIL
