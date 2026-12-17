# vault 공통 함수(@@PFX@@-member-vault-setup·@@PFX@@-vault-admin 이 source). 단독 실행하지 않는다.
# 경로·주소는 환경 변수로 바꿀 수 있다(시험은 샌드박스로): 기본값이 운영값.
VAULT_ROOT=${VAULT_ROOT:-/srv/@@PFX@@/vaults}
VAULT_CONFIG_DIR=${VAULT_CONFIG_DIR:-/opt/@@PFX@@/config}
VAULT_ADMIN_ENV=${VAULT_ADMIN_ENV:-/opt/@@PFX@@/config/env/vault.env}
VAULT_REGISTRY=${VAULT_REGISTRY:-$VAULT_CONFIG_DIR/vaults.json}
VAULT_LOG=${VAULT_LOG:-/var/log/@@PFX@@/vault-admin.log}
# 예약 ID: 킷의 예약 ID 파일(회원 서브도메인과 충돌하는 이름 — vault·obsidian·md 포함). 읽을 수 없으면 최소 목록. 회원 ID 규칙은 @@PFX@@-member-add 와 같다.
VAULT_RESERVED_FILE=${VAULT_RESERVED_FILE:-/opt/@@PFX@@/scripts/@@PFX@@-reserved-ids}
VAULT_RESERVED="vault obsidian md $(sed 's/#.*//' "$VAULT_RESERVED_FILE" 2>/dev/null | tr -s '[:space:]' ' ')"
# 동기화 컨테이너 이미지(태그+digest 핀). 컴포즈 템플릿·@@PFX@@-vault-admin(conflicts)이 같은 값을 쓴다.
VAULT_CLI_IMAGE=${VAULT_CLI_IMAGE:-ghcr.io/vrtmrz/livesync-cli:1.0.56-cli@sha256:74abb9af68e373c7b4683399220a215265f440220437151eb31ca468be22247c}
VAULT_ID_RE='^[a-z][a-z0-9_-]{1,31}$'

# M2: 시험용 환경 변수는 root(EUID 0)에서는 VAULT_TEST_MODE=1 없이는 거부한다(운영에서 경로·주소·chown 바꿔치기 방지).
# vault_override_check <euid> : 거부할 때 변수 «이름»만 stderr 에 쓰고 rc 1(값은 쓰지 않음, vlog 도 쓰지 않음).
VAULT_TEST_VARS="VAULT_RESERVED_FILE VAULT_LIB VAULT_CHOWN VAULT_UID VAULT_GID VAULT_SETUP_URI_BIN VAULT_COUCH_URL VAULT_ADMIN_ENV VAULT_ROOT VAULT_CONFIG_DIR VAULT_REGISTRY VAULT_LOG VAULT_PUBLIC_URL VAULT_INTERNAL_URL VAULT_SCRIPTS VAULT_COMPOSE VAULT_CLI_IMAGE VAULT_TEST_FAIL VAULT_DELIVER_ENV VAULT_DELIVER_CURL VAULT_NOW VAULT_MAINT_LIB @@PFX_UP@@_MAINT_LOCK"
vault_override_check() {
  [ "${1:-}" = 0 ] && [ "${VAULT_TEST_MODE:-}" != 1 ] || return 0
  local v bad="" ex; ex=" $(compgen -e | tr '\n' ' ') "   # 외부에서 export 된 것만(이 파일이 채운 기본값은 제외)
  for v in $VAULT_TEST_VARS; do case $ex in *" $v "*) bad="$bad $v";; esac; done
  [ -z "$bad" ] || { echo "ERROR: root 에서는 시험용 환경 변수를 쓸 수 없음(VAULT_TEST_MODE=1 필요):$bad" >&2; return 1; }
}

vlog() { { printf '%s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${VLOG_TAG:-vault}" "$*" >>"$VAULT_LOG"; } 2>/dev/null || true; }
die()  { echo "ERROR: $*" >&2; vlog "ERROR $*"; exit "${DIE_RC:-1}"; }

valid_id() {   # 형식 + 예약어. 실패 사유를 stderr 로
  local w
  [[ $1 =~ $VAULT_ID_RE ]] || { echo "ERROR: invalid id (소문자 시작, [a-z0-9_-], 2~32자): $1" >&2; return 1; }
  for w in $VAULT_RESERVED; do [ "$1" = "$w" ] && { echo "ERROR: reserved id: $1" >&2; return 1; }; done
  return 0
}

# URI 암호문 임시 보관(관리 화면에서 URI 수명 동안 다시 보기): $SDIR/uri-pass.keep = 1줄 «만료 epoch(초)» + 2줄 «암호문», 0600(디렉터리 0700, root 전용).
# 만료는 생성기의 실제 usableUntil(uri-until, ms). none·누락·형식 오류면 지금+7일(근사). 값은 로그·argv·환경 변수에 쓰지 않는다. DR·members 백업 제외(패치).
# 저장 지점: @@PFX@@-member-vault-setup(발급)·@@PFX@@-vault-deliver(전달 성공 뒤)만 — 관리자에게 전달·표시되지 않은 쌍은 저장하지 않는다.
# pass_keep_save SDIR URI-UNTIL파일 URI-PASS파일 : 새 쌍이 옛것을 대체(원자적)
pass_keep_save() {
  local u e t; [ -s "$3" ] || return 1
  u=$(cat "$2" 2>/dev/null); if [[ $u =~ ^[0-9]{13}$ ]]; then e=$((u / 1000)); else e=$(( $(date +%s) + 604800 )); fi
  t=$(umask 077; mktemp "$1/.pass-keep.XXXXXX") || return 1
  { printf '%s\n' "$e"; tr -d '\r\n' < "$3"; echo; } > "$t" && chmod 600 "$t" && mv -f "$t" "$1/uri-pass.keep" || { rm -f "$t"; return 1; }
  vlog "pass-keep saved $(basename "$1") until=$e"
}
# pass_keep_until SDIR : 유효하면 만료 epoch 출력(rc 0), 없거나 만료·손상이면 파일을 지우고 rc 1
pass_keep_until() {
  local f=$1/uri-pass.keep e; [ -f "$f" ] || return 1
  e=$(head -n1 "$f" 2>/dev/null); [[ $e =~ ^[0-9]+$ ]] && [ "$e" -gt "$(date +%s)" ] && { echo "$e"; return 0; }
  rm -f -- "$f"; vlog "pass-keep purged $(basename "$1")"; return 1
}
pass_keep_purge_all() { local d; for d in "$VAULT_CONFIG_DIR"/vaults/*/; do [ -f "${d}uri-pass.keep" ] && pass_keep_until "${d%/}" >/dev/null; done; return 0; }

# env 파일은 source 하지 않고 필요한 키만 읽는다(@@PFX@@-vault-couchdb-init 과 같은 방식)
vault_load_admin() {
  [ -r "$VAULT_ADMIN_ENV" ] || die "관리자 env 파일을 읽을 수 없음: $VAULT_ADMIN_ENV"
  C_USER=$(grep -m1 '^COUCHDB_USER=' "$VAULT_ADMIN_ENV" | cut -d= -f2-)
  C_PASS=$(grep -m1 '^COUCHDB_PASSWORD=' "$VAULT_ADMIN_ENV" | cut -d= -f2-)
  local port; port=$(grep -m1 '^VAULT_PORT=' "$VAULT_ADMIN_ENV" | cut -d= -f2-)
  [ -n "$C_USER" ] && [ -n "$C_PASS" ] || die "COUCHDB_USER/COUCHDB_PASSWORD 가 env 파일에 없음"
  VAULT_COUCH_URL=${VAULT_COUCH_URL:-http://127.0.0.1:${port:-5985}}
}

_esc() { printf '%s' "$1" | sed 's/[\\"]/\\&/g'; }
# couch METHOD PATH [JSON]  → 전역 CODE(HTTP 코드), BODY(응답). 서브셸에서 부르지 말 것. 자격·본문은 argv 가 아니라 stdin 설정(-K -)으로만.
couch() {
  local out
  out=$(printf 'user = "%s:%s"\nheader = "Content-Type: application/json"\nrequest = "%s"\n%s' \
    "$(_esc "$C_USER")" "$(_esc "$C_PASS")" "$1" "${3:+data = \"$(_esc "$3")\"}" |
    curl -sS -K - --max-time 30 -w '\n%{http_code}' "$VAULT_COUCH_URL$2" 2>/dev/null) || out=$'\n000'
  CODE=${out##*$'\n'}; BODY=${out%$'\n'*}
}

# 레지스트리: JSON 배열, flock(.lock) + 임시파일→os.replace 원자 기록, 0600.
# reg OP ID [JSON]  OP=has(rc 0/1) | add(JSON 항목, 중복이면 rc 3) | del(항목 제거, 없으면 무해; 롤백 전용) | retire ID [uid gid](retired:true·retired_at, 멱등; owner_uid/gid 가 없으면 기록) | list(요약 TSV)
#   | get ID FIELD(값 출력; 없으면 rc 1) | setenabled ID true|false | setfield ID FIELD VALUE(문자열 필드 기록; 회전 시각 등 선택 필드용)
reg() {
  python3 -I - "$VAULT_REGISTRY" "$@" <<'PY'
import sys, os, json, fcntl, tempfile, datetime
path, op = sys.argv[1], sys.argv[2]
rid = sys.argv[3] if len(sys.argv) > 3 else ""
os.makedirs(os.path.dirname(path), exist_ok=True)
lk = os.open(path + ".lock", os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(lk, fcntl.LOCK_EX)
try:
    data = json.load(open(path)) if os.path.exists(path) else []
except ValueError:
    sys.stderr.write("ERROR: registry is not valid JSON: %s\n" % path); sys.exit(4)
def save():
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".vaults.")
    with os.fdopen(fd, "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=2); f.write("\n"); f.flush(); os.fsync(f.fileno())
    os.chmod(tmp, 0o600); os.replace(tmp, path)
ent = next((e for e in data if e.get("id") == rid), None)
if op == "has": sys.exit(0 if ent else 1)
if op == "add":
    if ent: sys.exit(3)
    data.append(json.loads(sys.argv[4])); save()
elif op == "del":
    if ent: data.remove(ent); save()
elif op == "retire":
    if not ent: sys.exit(1)
    if len(sys.argv) > 5:
        ent.setdefault("owner_uid", int(sys.argv[4])); ent.setdefault("owner_gid", int(sys.argv[5]))
    if not ent.get("retired"):
        ent["retired"] = True
        ent["retired_at"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    ent["enabled"] = False; save()
elif op == "get":
    v = (ent or {}).get(sys.argv[4]) if ent else None
    if v is None: sys.exit(1)
    print(v)
elif op == "setenabled":
    if not ent: sys.exit(1)
    ent["enabled"] = sys.argv[4] == "true"; save()
elif op == "setfield":
    if not ent: sys.exit(1)
    ent[sys.argv[4]] = sys.argv[5]; save()
elif op == "list":
    for e in data:
        print("\t".join(str(x) for x in (e["id"], e.get("label", ""), "enabled" if e.get("enabled") else "disabled", "retired" if e.get("retired") else "active", e.get("db", ""))))
PY
}

# L3: 오류 출력 필터 — 원문(curl 본문·래퍼 stderr)은 절대 출력하지 않고 HTTP 상태와 JSON 의 error/reason 만(안전한 문자만, 100자).
# safe_err FILE
safe_err() {
  python3 -I - "$1" <<'PY'
import sys, re, json
t = open(sys.argv[1], errors="replace").read()
out = []
m = re.search(r'(?:HTTP|status)[ /:=]*([1-5]\d\d)\b', t)
if m: out.append("HTTP " + m.group(1))
i = t.find("{")
if i >= 0:
    try:
        d, _ = json.JSONDecoder().raw_decode(t[i:])
        for k in ("error", "reason"):
            if isinstance(d.get(k), str): out.append("%s=%s" % (k, re.sub(r"[^\w .:,/-]", "?", d[k])[:100]))
    except Exception: pass
print(" ".join(out) or "원인 형식 불명(원문은 표시하지 않음, %d 바이트)" % len(t))
PY
}
