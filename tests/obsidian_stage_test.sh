#!/usr/bin/env bash
# obsidian 모듈(1.14.0) 단계 시험 — 59 단계(켬·꺼짐·켠 적 없음·꺼짐 뒤 다시 켬·init 실패), 30 단계 거부·vault.env 보존, 50 단계 조각·환경 파일, 모듈 목록·예약 ID·렌더 토큰.
# docker·curl·init 은 호출만 기록하는 가짜(오프라인). 실제 CouchDB·Caddy·H3 는 tests/docker/ 와 VM 시험에서 확인한다.  실행: bash kit/tests/obsidian_stage_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
echo "== 렌더·목록"
chk "modules.list 에 obsidian(host·필수 아님·기본 꺼짐)" grep -qE '^obsidian\|host\|\|\|0\|0\|\|' "$H/kit/config/modules.list"
chk "devmaru-install 의 OPTIONAL 에는 있고 DEFAULT_OPTIONAL 에는 없다" bash -c "grep -E '^OPTIONAL = ' '$H/kit/bin/devmaru-install' | grep -q '\"obsidian\"' && ! grep -E '^DEFAULT_OPTIONAL' '$H/kit/bin/devmaru-install' | grep -q obsidian"
chk "HOST_LABELS 에 VAULT → vault.<도메인>" bash -c "grep -q '^@vault.example.org {\\|^vault.example.org {' '$T/r/caddy/modules/vault.caddy'"
chk "예약 ID 에 vault·obsidian·md" bash -c "for w in vault obsidian md; do grep -qx \$w '$T/r/host/scripts/tst-reserved-ids' || exit 1; done"
PAT=$(printf '@@[A-Z_0-9]+@@|k-%s|ai-%s|AL%s' union club IO)
chk "도구·libexec 에 미해결 토큰·운영 식별자 없음" bash -c "! grep -rEl '$PAT' '$T/r/host/sbin'/tst-vault-* '$T/r/host/sbin/tst-member-vault-setup' '$T/r/host/sbin/tst-member-recreate-one' '$T/r/host/libexec/tst-vault' '$T/r/caddy/modules/vault.caddy' 2>/dev/null"
chk "Caddy 조각: 호스트·geo import·관리자 403·경로 허용 목록" bash -c "f='$T/r/caddy/modules/vault.caddy'; grep -q '^vault.example.org {' \$f && grep -q 'import tst_geo' \$f && grep -q 'respond @vault_admin_cred 403' \$f && grep -q 'path_regexp ^/(_session)?' \$f"
chk "vault-admin 의 기본 경로(템플릿·사이드카·생성기·스킬)가 렌더 결과의 libexec 파일과 일치" bash -c "cd '$T/r'; for f in vault.compose.tmpl vault-entry.sh ai-vault skill/SKILL.md vault-common.sh; do [ -e host/libexec/tst-vault/\$f ] || exit 1; done; a=host/sbin/tst-vault-admin; grep -q 'COMPOSE=/usr/local/libexec/tst-vault/vault.compose.tmpl' \$a && grep -q 'SCRIPTS=/usr/local/libexec/tst-vault' \$a && grep -q '/usr/local/libexec/tst-vault/ai-vault' \$a && grep -q 'usr/local/libexec/tst-vault/skill' \$a"
for f in "$H/kit/stages/59-obsidian.sh" "$H/kit/stages/30-config.sh" "$H/kit/stages/50-caddy.sh"; do chk "문법 $(basename "$f")" bash -n "$f"; done

# ---- 59 단계 가짜 root
FR="$T/fr"; mkdir -p "$FR/bin" "$FR/opt/tst/config/env" "$FR/srv/tst/users" "$FR/usr/local/sbin" "$FR/usr/local/libexec/tst-vault" "$FR/etc/tst"
cp "$T/r/host/libexec/tst-vault/couchdb.compose.yml" "$T/r/host/libexec/tst-vault/deno.lock" "$T/r/host/libexec/tst-vault/gen.ts" "$FR/usr/local/libexec/tst-vault/"
printf 'x' > "$FR/gen.src"; HSH=$(sha256sum "$FR/gen.src" | cut -c1-64)
cat > "$FR/usr/local/sbin/tst-vault-setup-uri" <<EOF
GEN_SHA=6258b54b765d6f1c933d45c762b7b85de79e2b22
DENO_IMAGE=\${DENO_IMAGE:-denoland/deno:2.5.6@sha256:abc}
declare -A H=([generate_setup_uri.ts]=$HSH
              [livesync-commonlib.ts]=$HSH)
EOF
printf '#!/bin/bash\necho "init $*" >> "$FR/calls.log"\n[ -e "$FR/init-fail" ] && exit 1; exit 0\n' > "$FR/usr/local/sbin/tst-vault-couchdb-init"; chmod +x "$FR/usr/local/sbin/tst-vault-couchdb-init"
printf 'COUCHDB_USER=vadm-test\nCOUCHDB_PASSWORD=pw\nVAULT_PORT=5985\n' > "$FR/opt/tst/config/env/vault.env"
cat > "$FR/bin/docker" <<'EOF'
#!/bin/bash
echo "docker $*" >> "$FR/docker.log"
case "$1" in
  network) case "$2" in inspect) [ -e "$FR/net" ] || exit 1;; create) touch "$FR/net";; esac;;
  ps) cat "$FR/daemons" 2>/dev/null;;
  inspect) case "$*" in *Health*) echo healthy;; *State.Running*) [ -e "$FR/run-$4" ] && echo true || echo false;; esac;;
  start) touch "$FR/run-$2"; echo "started $2" >> "$FR/start.log";;
  stop) rm -f "$FR/run-$2";;
esac; exit 0
EOF
cat > "$FR/bin/curl" <<'EOF'
#!/bin/bash
args="$*"; cfg=""; [[ $args == *"-K -"* ]] && cfg=$(cat)
echo "curl $args" >> "$FR/docker.log"
o=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && o=$2; shift; done
if [[ $args == *raw.githubusercontent* ]]; then [ -n "$o" ] && cp "$FR/gen.src" "$o"; exit 0; fi
case "$args" in *127.0.0.1:5985*) printf 401;; *_session*) case "$cfg" in *vadm-*) printf "${H3_ADMIN:-403}";; *) printf 401;; esac;; *) printf 000;; esac
EOF
printf '#!/bin/bash\nexit 0\n' > "$FR/bin/sleep"; printf '#!/bin/bash\n[ "$1" = -u ] && echo 1000 || echo 1000\n' > "$FR/bin/id"; printf '#!/bin/bash\nexec true\n' > "$FR/bin/timeout"
chmod +x "$FR/bin/"*
S59="$T/s59.sh"; sed -e "s#/usr/local/#$FR/usr/local/#g" -e "s#O=/opt/\$PFX; S=/srv/\$PFX#O=$FR/opt/\$PFX; S=$FR/srv/\$PFX#" -e 's#install -d -o 5984 -g 5984 #install -d #' "$H/kit/stages/59-obsidian.sh" > "$S59"
run59(){ ( export FR PATH="$FR/bin:$PATH" PFX=tst DEVMARU_MODULES="$1" VAULT_HOST=vault.example.org H3_SLEEP=0; bash "$S59" ) > "$T/out59" 2>&1; }
wipe(){ rm -rf "$FR/srv/tst/vaults" "$FR/srv/tst/services" "$FR/opt/tst/compose" "$FR/opt/tst/config/vaults" "$FR/opt/tst/config/vaults.json" "$FR/docker.log" "$FR/calls.log" "$FR/net" "$FR/daemons" "$FR"/run-* "$FR/start.log" "$FR/init-fail"; }

echo "== 켠 적 없음(꺼짐): 아무것도 안 한다"
wipe; run59 "postgres caddy"; rc=$?
chk "rc 0·안내·docker 호출 0건·폴더·compose 없음" bash -c "[ $rc = 0 ] && grep -q '선택하지 않아 건너뜀' '$T/out59' && [ ! -e '$FR/docker.log' ] && [ ! -e '$FR/srv/tst/vaults' ] && [ ! -e '$FR/opt/tst/compose/vault' ] && [ ! -e '$FR/srv/tst/services/vault' ]"

echo "== 켬"
wipe; run59 "postgres caddy obsidian"; rc=$?; cat "$T/out59" | sed -n 1,14p
chk "rc 0·결과 통과" bash -c "[ $rc = 0 ] && grep -q '^결과: 통과' '$T/out59'"
chk "네트워크 tst-vault-net 생성·compose -p vault up -d vault-couchdb" bash -c "grep -q 'docker network create tst-vault-net' '$FR/docker.log' && grep -qE 'docker compose -p vault -f .*/opt/tst/compose/vault/compose.yml up -d vault-couchdb' '$FR/docker.log'"
chk "init 을 up 뒤에 호출" bash -c "grep -q '^init .*vault.env' '$FR/calls.log'"
chk "폴더: vaults(0755)·config/vaults(0700)·compose.yml" bash -c "[ -d '$FR/srv/tst/vaults' ] && [ \"\$(stat -c %a '$FR/opt/tst/config/vaults')\" = 700 ] && [ -s '$FR/opt/tst/compose/vault/compose.yml' ]"
chk "H3 자체 점검 통과(관리자 403·대조 401)·생성기 의존성 준비" bash -c "grep -q 'H3 자체 점검 — 관리자 자격 요청 403' '$T/out59' && grep -q '생성기 의존성 준비' '$T/out59'"
chk "회원 데몬이 없으면 docker start·stop 없음" bash -c "! grep -qE 'docker (start|stop)' '$FR/docker.log'"
echo "== 재실행(수렴)"
: > "$FR/docker.log"; run59 "postgres caddy obsidian"; rc=$?
chk "네트워크를 다시 만들지 않는다" bash -c "[ $rc = 0 ] && ! grep -q 'network create' '$FR/docker.log'"
echo "== H3 가 안 맞으면 경고(자동 재시작 안 함)"
( H3_ADMIN=401 run59 "postgres caddy obsidian" ); H3_ADMIN=401 run59 "postgres caddy obsidian"; rc=$?
chk "관리자 요청이 401 이면 경고·rc 0·caddy 재시작 호출 없음" bash -c "[ $rc = 0 ] && grep -q '^경고: H3 자체 점검' '$T/out59' && ! grep -q systemctl '$FR/docker.log'"
echo "== init 실패"
touch "$FR/init-fail"; run59 "postgres caddy obsidian"; rc=$?
chk "rc 1·실패 메시지" bash -c "[ $rc = 1 ] && grep -q '^실패: .*vault-couchdb-init' '$T/out59' && grep -q '^결과: 실패' '$T/out59'"
rm -f "$FR/init-fail"

echo "== 켠 뒤 끄기: 정지만 하고 데이터·레지스트리 보존"
printf '[{"id":"alice","enabled":true,"db":"vault-alice"},{"id":"bob","enabled":false,"db":"vault-bob"}]\n' > "$FR/opt/tst/config/vaults.json"
mkdir -p "$FR/srv/tst/services/vault/couchdb/data" "$FR/srv/tst/vaults/alice"; echo d > "$FR/srv/tst/services/vault/couchdb/data/x"
printf 'tst-vault-alice\ntst-vault-bob\n' > "$FR/daemons"; touch "$FR/run-tst-vault-alice" "$FR/run-vault-couchdb"; : > "$FR/docker.log"
run59 "postgres caddy"; rc=$?
chk "회원 데몬 둘·vault-couchdb 정지(rm·down 아님)" bash -c "[ $rc = 0 ] && grep -q 'docker stop tst-vault-alice' '$FR/docker.log' && grep -q 'docker stop tst-vault-bob' '$FR/docker.log' && grep -q 'docker stop vault-couchdb' '$FR/docker.log' && ! grep -qE 'docker (rm|compose.* down)|network rm' '$FR/docker.log'"
chk "데이터·레지스트리·vaults 폴더·compose 그대로" bash -c "[ -s '$FR/srv/tst/services/vault/couchdb/data/x' ] && [ -s '$FR/opt/tst/config/vaults.json' ] && [ -d '$FR/srv/tst/vaults/alice' ]"
chk "안내 문구(이어서 씀)" grep -q '다시 켜면 이어서' "$T/out59"
echo "== 다시 켬: 레지스트리에서 enabled 인 데몬만 시작"
: > "$FR/docker.log"; rm -f "$FR/start.log"; rm -f "$FR"/run-*; run59 "postgres caddy obsidian"; rc=$?
chk "alice 만 docker start(bob 은 꺼져 있던 것)" bash -c "[ $rc = 0 ] && grep -q 'docker start tst-vault-alice' '$FR/docker.log' && ! grep -q 'docker start tst-vault-bob' '$FR/docker.log'"

echo "== 30 단계: 예약 ID 회원이 있으면 거부 · vault.env 한 번만 생성"
S30="$T/s30.sh"
awk '/^# obsidian 모듈\(1.14.0\)/{p=1} p{print} p&&/^fi$/{c++; if(c==1) exit}' "$H/kit/stages/30-config.sh" > "$S30"
chk "30 단계에 obsidian 블록이 있다" [ -s "$S30" ]
sed -i -e "s#/usr/local/sbin#$FR/usr/local/sbin#g" "$S30"
run30(){ ( export PFX=tst DOMAIN=example.org S="$FR/srv/tst" E="$FR/opt/tst/config/env2" DEVMARU_MODULES="$1"; has(){ case " $DEVMARU_MODULES " in *" $1 "*) return 0;; esac; return 1; }; mkdir -p "$E"; set -e; . "$S30" ) > "$T/out30" 2>&1; }
cat > "$FR/usr/local/sbin/tst-vault-couchdb-init" <<'EOF'
#!/bin/bash
[ "$1" = --gen-env ] && { printf 'COUCHDB_USER=vadm-new\nCOUCHDB_PASSWORD=p\n' > "$2"; echo 생성; }
EOF
mkdir -p "$FR/srv/tst/users"; rm -rf "$FR/opt/tst/config/env2"
run30 "obsidian"; rc=$?
chk "처음엔 vault.env 생성(0600)" bash -c "[ $rc = 0 ] && grep -q vadm-new '$FR/opt/tst/config/env2/vault.env' && [ \"\$(stat -c %a '$FR/opt/tst/config/env2/vault.env')\" = 600 ]"
echo 'COUCHDB_USER=keep' > "$FR/opt/tst/config/env2/vault.env"; run30 "obsidian"
chk "다시 돌려도 기존 vault.env 는 그대로(비밀 보존)" grep -q 'COUCHDB_USER=keep' "$FR/opt/tst/config/env2/vault.env"
run30 "postgres"; rc=$?; chk "모듈을 켜지 않으면 아무 일도 안 한다" bash -c "[ $rc = 0 ] && [ ! -s '$T/out30' ]"
for r in vault obsidian md; do mkdir -p "$FR/srv/tst/users/$r"; run30 "obsidian"; rc=$?; chk "회원 ID '$r' 가 있으면 rc 1·실패 메시지" bash -c "[ $rc = 1 ] && grep -q \"^실패: 회원 ID '$r'\" '$T/out30'"; rmdir "$FR/srv/tst/users/$r"; done

echo "== 50 단계: obsidian 일 때만 vault 조각·환경 파일"
chk "vault.caddy 는 has obsidian 일 때만 붙는다" grep -q 'has obsidian && cat "$O/caddy/modules/vault.caddy"' "$H/kit/stages/50-caddy.sh"
chk "환경 파일·드롭인은 has obsidian 블록 안(0600·EnvironmentFile=-)" bash -c "awk '/^if has obsidian && /{p=1} p{print} p&&/^fi\$/{exit}' '$H/kit/stages/50-caddy.sh' | grep -q 'chmod 0600' && grep -q 'EnvironmentFile=-' '$H/kit/stages/50-caddy.sh'"
echo "== site.env: VAULT_AUTO_PROVISION 은 설정했을 때만 기록·보존(켜지 않은 서버의 site.env 에는 흔적 없음)"
cat > "$T/rt.py" <<'PY'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("di", sys.argv[1]); sp = importlib.util.spec_from_loader("di", l); m = importlib.util.module_from_spec(sp); l.exec_module(m)
v = {"PFX": "tst", "BRAND": "T", "DOMAIN": "example.org", "MODULES": "postgres caddy"}
if len(sys.argv) > 3: v["VAULT_AUTO_PROVISION"] = sys.argv[3]
m.write_site(v, sys.argv[2])
PY
python3 -I "$T/rt.py" "$H/kit/bin/devmaru-install" "$T/site0.env"; python3 -I "$T/rt.py" "$H/kit/bin/devmaru-install" "$T/site1.env" 1
chk "기본: VAULT 키가 site.env 에 없다" bash -c "! grep -q VAULT '$T/site0.env'"
chk "설정하면 기록" grep -qx 'VAULT_AUTO_PROVISION=1' "$T/site1.env"
finish
