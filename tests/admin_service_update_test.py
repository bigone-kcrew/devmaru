#!/usr/bin/env python3
"""서비스 업데이트·킷 업데이트 확인 웹 지원 시험(design/service-update-web-plan.md). 실행: python3 -I kit/tests/admin_service_update_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 service-update·update·status-collect·member-list 를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. 실제 Docker·네트워크·이미지 받기는 하지 않는다. PAM 은 가짜 모듈.
가짜 service-update 의 출력 형식은 kit/tree/host/sbin/@@PFX@@-service-update 코드에서 읽은 것이다(실제 실행 출력으로 확인한 것이 아니다)."""
import sys; sys.dont_write_bytecode = True
import fcntl, importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-svcupd-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); LOCK = os.path.join(TMP, "maint.lock")
C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
MEMBERS = ("alice", "bob")      # 이 이름이 어떤 응답·로그·감사에도 나오면 실패
ENVSEC = "s3cr3tVALUE9876xyz"   # env 값 — 어디에도 나오면 실패
def flag(n): return os.path.join(CD, n)
RUNLOG, READLOG, KITLOG = os.path.join(CD, "run.log"), os.path.join(CD, "read.log"), os.path.join(CD, "kit.log")
def put(name, text): open(flag(name), "w", encoding="utf-8").write(text)
def tool(name, body):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, 0o755); return p
HOLD = f'while [ -e {flag("hold")} ]; do sleep 0.1; done'
SVCS = ("postgres", "n8n", "web.proxy")
# 가짜 service-update: 인자 없이 → 종료 코드 2 + «서비스:» 줄 / <서비스>|--all + --check|--plan|--apply. 형식은 실제 스크립트 코드에서 옮겼다
SU = tool("tst-service-update", f'''T="$1"; M="$2"
if [ -z "$T" ]; then echo "사용법: tst-service-update <서비스>|--all [--plan|--check|--apply]"; echo "서비스: {' '.join(SVCS)}"; exit 2; fi
echo "$T $M" >> {READLOG}
case "$T" in postgres|n8n|web.proxy|--all) ;; *) echo "실패: '$T' 은(는) 이 서버의 compose 서비스가 아닙니다" >&2; exit 2;; esac
state() {{ case "$1" in
  postgres) echo "[postgres]"; echo "  컨테이너 tst-postgres: tst-postgres:16 (상태 healthy)"; echo "  compose 이미지: tst-postgres:16 (빌드)";;
  n8n) echo "[n8n]"; echo "  컨테이너 tst-n8n: docker.n8n.io/n8nio/n8n:1.50.0 (상태 running)"; echo "  ! compose 가 가리키는 이미지: docker.n8n.io/n8nio/n8n:1.51.0  ← 실행 중인 것과 다름(적용하면 바뀝니다)";;
  web.proxy) echo "[web.proxy]"; echo "  컨테이너 tst-web: 없음 (상태 none)"; echo "  compose 이미지: caddy:2 (받기)"; echo "  이상한 줄 alice-svc POSTGRES_PASSWORD={ENVSEC}";; esac; }}
case "$M" in
  --check) echo "== tst-service-update (check) — 대상: $T"; if [ "$T" = --all ]; then for s in {' '.join(SVCS)}; do state $s; done; else state "$T"; fi; [ -e {flag("check.fail")} ] && exit 1; exit 0;;
  --plan) [ -e {flag("plan.fail")} ] && {{ echo "실패: 계획을 만들 수 없습니다" >&2; exit 1; }}
    echo "== tst-service-update (plan) — 대상: $T"; if [ "$T" = --all ]; then for s in {' '.join(SVCS)}; do state $s; echo "  적용하면: 백업(compose·env·데이터) → 이미지 받기·빌드 → 올리기 → 헬스(120초) → 실패 시 롤백"; done
    else state "$T"; echo "  적용하면: 백업(compose·env·데이터) → 이미지 받기·빌드 → 올리기 → 헬스(120초) → 실패 시 롤백"; fi
    echo "안내: 위는 계획입니다. 실제로 갱신하려면 sudo tst-service-update $T --apply"; exit 0;;
  --apply) echo "service-update $T --apply" >> {RUNLOG}
    echo "== tst-service-update (apply) — 대상: $T"; echo "[$T] 1/5 백업 → /var/backups/tst/service-update/20261129-010101/$T"; echo "  > 이전 이미지 x → tst-rollback/$T:1"
    echo "[$T] 2/5 이미지 받기·빌드"; echo "  > 사용자 alice 의 설정 확인 POSTGRES_PASSWORD={ENVSEC}"; {HOLD}
    if [ -e {flag("fail")} ]; then
      echo "[$T] 실패 — 롤백합니다"; echo "  > compose 설정을 마지막 성공 상태(last-good)로 복원"; echo "  > 실패한 변경 보존: /opt/tst/compose/$T/compose.yml.failed-20261129-010101"
      if [ -e {flag("rollback.bad")} ]; then echo "[$T] !! 롤백 후에도 올라오지 않음 — 수동 확인: docker logs tst-$T · 백업 /var/backups/tst/service-update/20261129-010101/$T"
      else echo "[$T] 롤백 완료: docker.n8n.io/n8nio/n8n:1.50.0 (상태 healthy)"; fi
      echo "  안내: DB 데이터는 자동으로 되돌리지 않았습니다. 필요하면: zcat /var/backups/tst/service-update/20261129-010101/$T/pg_dumpall.sql.gz | docker exec -i tst-$T psql -U postgres"
      echo "중단: $T 에서 실패(롤백 시도 완료). 남은 서비스는 건드리지 않았습니다."; echo "백업 위치: /var/backups/tst/service-update/20261129-010101"; exit 1; fi
    echo "[$T] 5/5 성공: image"; echo "백업 위치: /var/backups/tst/service-update/20261129-010101"; exit 0;;
esac
exit 2''')
# 가짜 update --check: kit.mode = new | same | net(네트워크 실패)
KU = tool("tst-update", f'''echo "$*" >> {KITLOG}
[ "$1" = --check ] || {{ echo "실패: 이 시험에서는 --check 만 허용" >&2; exit 9; }}
case "$(cat {CD}/kit.mode)" in
  new) echo "안내: 현재 버전 1.7.0 · 받을 릴리스 https://example.org/releases/devmaru-kit-1.8.0.tar.gz"; echo "안내: 1.7.0 → 1.8.0"; echo; echo "================ 변경 내역 (1.7.0 이후) ================"
       echo "## 1.8.0 — 2026-12-01 — 서비스 화면"; echo; echo "- 웹에서 서비스 업데이트 (alice 가 요청)"; echo "========================================================"
       echo "안내: --check 이므로 여기까지만 보여 줍니다. 적용하려면 sudo tst-update"; exit 0;;
  same) echo "안내: 현재 버전 1.7.0 · 받을 릴리스 https://example.org/x.tar.gz"; echo "안내: 이미 최신 버전(1.7.0)입니다. 다시 적용하려면 --force"; exit 0;;
  *) echo "안내: 현재 버전 1.7.0 · 받을 릴리스 https://example.org/x.tar.gz"; echo "curl: (6) Could not resolve host: example.org" >&2; exit 6;;
esac''')
put("kit.mode", "new")
def set_backup(kind):
    now = time.time(); fmt = lambda t: time.strftime("%Y-%m-%d %H:%M:%S", time.gmtime(t))
    bk = None if kind == "none" else {"result": "FAIL" if kind == "fail" else "PASS", "failed_step": "", "started": fmt(now - 100 if kind != "old" else now - 11 * 86400 - 100), "finished": fmt(now - 50 if kind != "old" else now - 11 * 86400), "images": "3", "drive": "1"}
    put("collect.json", json.dumps({"version": 1, "services": [], "members": [], "disk": {}, "backup": bk, "alerts": [], "errors": []}))
set_backup("ok")
SC = tool("tst-status-collect", f"cat {CD}/collect.json")
LISTJSON = json.dumps({"members": [{"id": i, "email": i + "@example.org", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0} for i in MEMBERS]})
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")

def start_helper(sock, extra=()):
    a = ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML, "--service-update", SU, "--kit-update", KU,
         "--status-collect", SC, "--maint-lock", LOCK, "--golden-disk-path", TMP, "--service-backup-path", TMP, "--service-min-free-gb", "0", "--pam-service", "tst-admin", "--fail-delay", "0",
         "--allow-test-hooks", "--pam-module", PAMMOD] + list(extra)
    o, e = open(sock + ".out", "w"), open(sock + ".err", "w")
    p = subprocess.Popen([sys.executable, "-I", HELPER] + a, stdout=o, stderr=e, stdin=subprocess.DEVNULL)
    for _ in range(100):
        c = socket.socket(socket.AF_UNIX)
        try: c.connect(sock); c.close(); break
        except OSError: c.close(); time.sleep(0.05)
    return p
hp = start_helper(SOCK)
def req(op, sid=None, a=None, sock=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(60); s.connect(sock or SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
    while b"\n" not in buf:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close(); return json.loads(buf)
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(sock=None): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())}, sock)["result"]["sid"]
def su(sid, sock=None): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())}, sock)
def left(sid, sock=None): return req("session.check", sid, None, sock)["result"]["stepup_remaining"]
def wait_job(sid, jid, secs=20):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = req("job.status", sid, {"job": jid})
        if r.get("ok") and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
def hold(on):
    if on: open(flag("hold"), "w").close()
    elif os.path.exists(flag("hold")): os.remove(flag("hold"))
def lines(path):
    try: return open(path, encoding="utf-8").read().splitlines()
    except OSError: return []
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
def applied(): return [l for l in lines(RUNLOG)]

OPS = {"service.list": {}, "service.check": {"service": "n8n"}, "service.plan": {"service": "n8n"}, "service.jobs": {}, "service.apply": {"service": "n8n", "confirm": "n8n"}, "kit.check": {}}
# ① 세션 없이 거부·도구 0
chk("① 세션 없이 모든 service·kit op → no_session", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in OPS.items()))
chk("① 도구는 하나도 실행되지 않음", not lines(RUNLOG) and not lines(READLOG) and not lines(KITLOG))
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② 표(계획서)와 같은 step-up·게이트 열
chk("② step-up: 목록·점검·계획·작업·킷 확인 아니오 / apply 예(+게이트)", not any(M.OPS[o].stepup for o in ("service.list", "service.check", "service.plan", "service.jobs", "kit.check"))
    and M.OPS["service.apply"].stepup and M.OPS["service.apply"].check is not None)
chk("② 킷 업데이트 적용·--all 적용 op 는 없다", not any(o in M.OPS for o in ("kit.apply", "kit.update", "service.apply.all", "service.apply_all", "service.all")) and err(req("kit.apply", sid, {})) == "unknown_op")
chk("② op 이름에 하이픈 없음(OP_RE)", all(M.OP_RE.fullmatch(o) for o in OPS) and M.SERVICE_TIMEOUT > M.JOB_TIMEOUT)
# ③ 인자 검증·주입
bad = ["--all", "-x", "a b", "a;id", "A", "postgres ", " postgres", "post/gres", "$(id)", "n8n\n", "x" * 41, "n8n\x00", "n8n|id", "../n8n", "ｎ８ｎ"]
for o in ("service.check", "service.plan", "service.apply"):
    su(sid)
    rr = [req(o, sid, dict(OPS[o], service=v, **({"confirm": v} if o == "service.apply" else {}))) for v in bad]
    chk("③ %s: 이름 형식 밖 전부 bad_request" % o, all(err(r) == "bad_request" for r in rr))
chk("③ 추가 키·타입·누락은 bad_request", err(req("service.apply", sid, {"service": "n8n", "confirm": "n8n", "all": "1"})) == "bad_request" and err(req("service.apply", sid, {"service": "n8n"})) == "bad_request"
    and err(req("service.apply", sid, {"service": 1, "confirm": "1"})) == "bad_request" and err(req("service.check", sid, {"x": "1"})) == "bad_request" and err(req("service.plan", sid, {"service": "n8n", "all": "1"})) == "bad_request"
    and err(req("service.list", sid, {"x": "1"})) == "bad_request" and err(req("kit.check", sid, {"url": "http://x"})) == "bad_request")
chk("③ 거부된 요청으로 도구 실행 0", not lines(RUNLOG) and not lines(READLOG) and not lines(KITLOG))
# 목록에 없는 이름(형식은 맞음) → no_service, CLI 에 그 이름이 전달되지 않는다
r1, r2 = req("service.check", sid, {"service": "unknown"}), req("service.plan", sid, {"service": "all"})
su(sid); r3 = req("service.apply", sid, {"service": "unknown", "confirm": "unknown"})
chk("③ 목록에 없는 이름 → no_service(점검·계획·적용 모두)·코드 미소비", err(r1) == "no_service" and err(r2) == "no_service" and err(r3) == "no_service" and left(sid) > 0)
chk("③ 목록에 없는 이름은 CLI 인자로 가지 않음(읽기 기록에 없음)·적용 도구 0", not any("unknown" in l or l.startswith("all ") for l in lines(READLOG)) and not lines(RUNLOG))
# ④ 읽기
r = req("service.list", sid); chk("④ list: 서비스 이름 목록", r["ok"] and r["result"]["services"] == list(SVCS))
r = req("service.check", sid); d = r.get("result") or {}
rows = {x["name"]: x for x in d.get("rows", [])}
chk("④ check(--all): 행·이미지·상태·차이", r["ok"] and set(rows) == set(SVCS) and rows["postgres"]["image"] == "tst-postgres:16" and rows["postgres"]["state"] == "healthy" and rows["postgres"]["drift"] is False and rows["postgres"]["build"] is True
    and rows["n8n"]["drift"] is True and rows["n8n"]["target"] == "docker.n8n.io/n8nio/n8n:1.51.0" and rows["web.proxy"]["image"] is None and rows["web.proxy"]["state"] == "none")
chk("④ check: 알아보지 못한 줄은 원문(unparsed)으로·회원 이름·env 값 가림", len(d["unparsed"]) == 1 and "<회원>" in d["unparsed"][0] and "alice" not in json.dumps(r) and ENVSEC not in json.dumps(r) and "POSTGRES_PASSWORD=[MASKED]" in d["unparsed"][0])
chk("④ check 호출 인자는 고정(--all --check)", "--all --check" in lines(READLOG))
n = len(lines(READLOG)); req("service.check", sid); chk("④ check 는 45초 캐시(점검 도구 1번만)", len([l for l in lines(READLOG) if l == "--all --check"]) == 1)
r = req("service.check", sid, {"service": "postgres"}); chk("④ 서비스 하나 점검 → 그 서비스만·고정 인자", r["ok"] and [x["name"] for x in r["result"]["rows"]] == ["postgres"] and "postgres --check" in lines(READLOG))
open(flag("check.fail"), "w").close(); r = req("service.check", sid, {"service": "n8n"}); os.remove(flag("check.fail"))
chk("④ 점검 도구가 실패하면 tool_failed(캐시 안 함)", err(r) == "tool_failed" and req("service.check", sid, {"service": "n8n"})["ok"])
chk("④ 읽기 op 는 step-up 없이·적용 도구 0", not lines(RUNLOG))
# ⑤ 계획
PL = lambda s="n8n": req("service.plan", sid, {"service": s})
AP = lambda s="n8n", c=None: req("service.apply", sid, {"service": s, "confirm": s if c is None else c})
su(sid); chk("⑤ 계획 없이 적용 → no_plan·코드 미소비·도구 0", err(AP()) == "no_plan" and left(sid) > 0 and not lines(RUNLOG))
put("plan.fail", ""); r = PL(); chk("⑤ 계획 실패 → ok False·ready False·적용 불가", r["ok"] and r["result"]["ok"] is False and r["result"]["ready"] is False and err(AP()) == "no_plan"); os.remove(flag("plan.fail"))
r = PL()
chk("⑤ 계획 성공 → ready·유효 시간·적용 줄 포함", r["result"]["ready"] is True and r["result"]["valid_secs"] == 1800 and "적용하면:" in r["result"]["text"] and r["result"]["service"] == "n8n" and "n8n --plan" in lines(READLOG))
chk("⑤ jobs: 유효한 계획 서비스 목록", req("service.jobs", sid)["result"]["plans"] == ["n8n"])
chk("⑤ 다른 서비스의 계획은 소용없음(postgres → no_plan)·확인 문구 불일치 → confirm_mismatch·코드 미소비", err(AP("postgres")) == "no_plan" and err(AP("n8n", "n8")) == "confirm_mismatch" and err(AP("n8n", "")) == "confirm_mismatch"
    and err(AP("n8n", "N8N")) == "confirm_mismatch" and left(sid) > 0 and not lines(RUNLOG))
r = req("service.plan", sid, {}); chk("⑤ --all 계획은 보여 주되 적용 권한을 주지 않는다", r["ok"] and r["result"]["ready"] is False and r["result"]["service"] is None and "--all --plan" in lines(READLOG) and req("service.jobs", sid)["result"]["plans"] == ["n8n"])
put("plan.fail", ""); PL(); chk("⑤ 같은 서비스 계획이 실패하면 이전 계획도 지워짐", req("service.jobs", sid)["result"]["plans"] == [] and err(AP()) == "no_plan"); os.remove(flag("plan.fail"))
# ⑥ 게이트: 모두 step-up 을 소비하기 전에 거부된다
PL(); su(sid)
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX); r = AP()
chk("⑥ 정비 락이 잡혀 있으면 busy(maint)·코드 미소비·도구 0·jobs 에 maint_busy", err(r) == "busy" and r.get("why") == "maint" and left(sid) > 0 and not lines(RUNLOG) and req("service.jobs", sid)["result"]["maint_busy"] is True)
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
for kind, label in (("none", "백업 기록 없음"), ("fail", "마지막 백업이 실패"), ("old", "백업이 10일보다 오래됨")):
    set_backup(kind); r = AP(); chk("⑥ %s → no_backup·코드 미소비·도구 0·계획은 그대로" % label, err(r) == "no_backup" and left(sid) > 0 and not lines(RUNLOG) and req("service.jobs", sid)["result"]["plans"] == ["n8n"])
set_backup("ok")
# 디스크 여유 부족
SOCK2 = os.path.join(TMP, "h2.sock"); hp2 = start_helper(SOCK2, ["--service-min-free-gb", "100000000"]); sid_b = login(SOCK2)
req("service.plan", sid_b, {"service": "n8n"}, SOCK2); su(sid_b, SOCK2); r = req("service.apply", sid_b, {"service": "n8n", "confirm": "n8n"}, SOCK2)
chk("⑥ 디스크 여유 부족 → low_disk·코드 미소비·도구 0", err(r) == "low_disk" and r["need_gb"] == 100000000 and left(sid_b, SOCK2) > 0 and not lines(RUNLOG))
hp2.terminate(); hp2.wait(5)
sid = login()      # 위 login() 으로 세션이 늘었다(세션 상한 3)
reset_step(); PL(); r = AP()
chk("⑥ step-up 없이 적용 → stepup_required(게이트는 모두 통과한 상태)·도구 0", err(r) == "stepup_required" and not lines(RUNLOG))
# ⑦ 실행
hold(True); su(sid); r = AP(); jn = r["result"]["job"] if r.get("ok") else None; time.sleep(0.5)
chk("⑦ 적용 시작 → 백그라운드 job(요청은 바로 반환)", r["ok"] and re.fullmatch(r"[A-Za-z0-9_-]{22}", jn or "") is not None and r["result"]["queued"] is False and req("job.status", sid, {"job": jn})["result"]["state"] == "running")
chk("⑦ 적용 도구 인자는 고정(<서비스> --apply, --all 없음)", lines(RUNLOG) == ["service-update n8n --apply"])
chk("⑦ step-up 은 한 번 쓰면 소비·계획도 소비", left(sid) == 0 and req("service.jobs", sid)["result"]["plans"] == [])
PL("postgres"); su(sid); n_ = left(sid)
x = [AP("postgres"), req("service.apply", sid, {"service": "n8n", "confirm": "n8n"}), req("golden.rc", sid, {"version": "1.0.0"})]
chk("⑦ 진행 중이면 다른 서비스·같은 서비스 적용 모두 busy(dup)·코드 미소비·도구 추가 실행 0", err(x[0]) == "busy" and x[0].get("why") == "dup" and err(x[1]) == "busy" and x[1].get("why") == "dup" and left(sid) > 0 and len(lines(RUNLOG)) == 1)
jj = req("service.jobs", sid)["result"]["jobs"]
chk("⑦ jobs: 진행 중 1건·서비스 이름만(회원 정보 없음)", len(jj) == 1 and jj[0]["op"] == "service.apply" and jj[0]["state"] == "running" and jj[0]["svc"] == "n8n" and not any(m in json.dumps(jj) for m in MEMBERS))
sid2 = login(); jj2 = req("service.jobs", sid2)["result"]["jobs"]
chk("⑦ 다른 세션에서도 진행 중 작업을 찾는다(브라우저를 닫아도 계속)", jj2 and jj2[0]["job"] == jn and jj2[0]["state"] == "running"); sid = sid2
hold(False); res = wait_job(sid, jn)
chk("⑦ 완료: done·svc·로그에 회원 이름·env 값 0(<회원> 으로 대체·값은 MASKED)", res["state"] == "done" and res["svc"] == "n8n" and res["op"] == "service.apply" and "5/5 성공" in res["log"] and not any(m in res["log"] for m in MEMBERS)
    and "<회원>" in res["log"] and ENVSEC not in res["log"] and "POSTGRES_PASSWORD=[MASKED]" in res["log"])
os.remove(RUNLOG)
# 실패·롤백
PL("web.proxy"); su(sid); open(flag("fail"), "w").close(); r = AP("web.proxy"); res = wait_job(sid, r["result"]["job"])
chk("⑦ 도구 실패 → failed·rc 1·롤백 결과 줄이 로그에 있음", res["state"] == "failed" and res["rc"] == 1 and "롤백 완료" in res["log"] and "DB 데이터는 자동으로 되돌리지 않았습니다" in res["log"] and "compose.yml.failed-" in res["log"] and "백업 위치" in res["log"])
os.remove(flag("fail"))
chk("⑦ 계획은 한 번만 쓴다(실패한 적용 뒤 같은 서비스는 새 계획 필요)", err(AP("web.proxy")) == "no_plan")
# ⑧ 킷 업데이트 확인
r = req("kit.check", sid); d = r.get("result") or {}
chk("⑧ 새 버전: state new·현재/최신·변경 내역 줄(회원 이름 가림)", r["ok"] and d["state"] == "new" and d["current"] == "1.7.0" and d["latest"] == "1.8.0" and any("## 1.8.0" in x for x in d["changes"])
    and not any(m in json.dumps(r) for m in MEMBERS) and any("<회원>" in x for x in d["changes"]) and d["text"] == "")
chk("⑧ 킷 도구는 --check 만(적용 없음)", lines(KITLOG) == ["--check"])
put("kit.mode", "same"); d = req("kit.check", sid)["result"]; chk("⑧ 이미 최신: state same", d["state"] == "same" and d["current"] == "1.7.0" and d["latest"] == "1.7.0" and d["changes"] == [])
put("kit.mode", "net"); r = req("kit.check", sid); d = r.get("result") or {}
chk("⑧ 네트워크 실패는 오류가 아니라 «확인 못 함»(unknown)·현재 버전은 보임·도구 출력 일부", r["ok"] and d["state"] == "unknown" and d["current"] == "1.7.0" and d["latest"] is None and d["rc"] == 6 and "Could not resolve host" in d["text"])
chk("⑧ 킷 도구는 끝까지 --check 만", set(lines(KITLOG)) == {"--check"})
# ⑨ 감사
time.sleep(0.2); au = audit_lines()
st = [l for l in au if l["event"] == "job_start" and l["op"] == "service.apply"]
chk("⑨ 감사: job_start 에 op·서비스 이름(args)만", any(l["args"] == {"service": "n8n"} for l in st) and any(l["args"] == {"service": "web.proxy"} for l in st))
chk("⑨ 감사: job_end 성공·실패", any(l["event"] == "job_end" and l["op"] == "service.apply" and l["result"] == "ok" for l in au) and any(l["event"] == "job_end" and l["op"] == "service.apply" and l["result"] == "fail" for l in au))
chk("⑨ 감사: 거부 사유(no_plan·confirm_mismatch·busy·no_backup·low_disk·no_service)·stepup_required", all(any(l["event"] == "op" and l.get("reason") == c and l["op"] == "service.apply" for l in au) for c in ("no_plan", "confirm_mismatch", "busy", "no_backup", "low_disk", "no_service"))
    and any(l["event"] == "op_denied" and l.get("reason") == "stepup_required" for l in au))
chk("⑨ 감사: 읽기 op 는 view·계획은 op", any(l["event"] == "view" and l["op"] == "service.check" for l in au) and any(l["event"] == "view" and l["op"] == "kit.check" for l in au) and any(l["event"] == "op" and l["op"] == "service.plan" for l in au))
chk("⑨ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in au))

# ⑩ 웹
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
wout, werr = open(os.path.join(TMP, "wout"), "w"), open(os.path.join(TMP, "werr"), "w")
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=wout, stderr=werr, stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
ALL = []
def http(method, path, headers=None, body=b""):
    h = [("Host", HOST)] + list((headers or {}).items())
    if method == "POST": h.append(("Content-Length", str(len(body))))
    s = socket.socket(); s.settimeout(60); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
    buf = b""
    while True:
        try: c = s.recv(65536)
        except OSError: break
        if not c: break
        buf += c
    s.close(); head, _, b = buf.partition(b"\r\n\r\n"); lns = head.decode("latin-1").split("\r\n"); hd, sc = {}, []
    for l in lns[1:]:
        k, _, v = l.partition(":"); (sc.append(v.strip()) if k.lower() == "set-cookie" else hd.__setitem__(k.strip().lower(), v.strip()))
    r = {"status": int(lns[0].split()[1]), "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}; ALL.append(r); return r
def post(path, cookie="", origin=True, **kw):
    h = {"Content-Type": "application/x-www-form-urlencoded"}
    if origin: h["Origin"] = "https://" + HOST
    if cookie: h["Cookie"] = cookie
    return http("POST", path, h, urlencode(kw).encode())
def csrf_of(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ckval(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c.split(";")[0].split("=", 1)[1]
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
def forms(body): return set(re.findall(r'action="/service/([a-z]+)"', body))
def apply_forms(body): return set(re.findall(r'name="service" value="([^"]+)"><label for="sc', body))
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r))
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑩ 웹 로그인", r["status"] == 303)
os.remove(RUNLOG) if os.path.exists(RUNLOG) else None
put("plan.fail", ""); PL("postgres"); os.remove(flag("plan.fail"))      # 앞 절에서 남은 유효한 계획을 지운다(웹 시험은 계획 없는 상태에서 시작)
put("kit.mode", "new")
g = http("GET", "/service", {"Cookie": CK}); T = csrf_of(g)
mp = http("GET", "/members", {"Cookie": CK}); ALL.pop()      # 회원 목록 화면에는 당연히 회원 이름이 있다 — ⑪ 의 «응답 전체» 검사에서는 뺀다
chk("⑩ 탭 노출: «서버» 그룹 아래 서비스 탭(현재 화면 강조)", 'href="/golden">서버</a>' in mp["body"] and '<a href="/service" aria-current="page">서비스</a>' in g["body"] and g["status"] == 200)
chk("⑩ 서비스 표: 이름·이미지·상태·차이 있음 배지·대상 이미지·계획 보기 폼", g["status"] == 200 and all(s_ in g["body"] for s_ in SVCS) and "tst-postgres:16" in g["body"] and "차이 있음" in g["body"] and "docker.n8n.io/n8nio/n8n:1.51.0" in g["body"]
    and "정상" in g["body"] and g["body"].count('action="/service/plan"') == 3)
chk("⑩ 알아보지 못한 줄은 원문으로(가림 적용)·회원 이름·env 값·XSS 0", "알아보지 못한 줄" in g["body"] and "&lt;회원&gt;" in g["body"] and not any(m in g["body"] for m in MEMBERS) and ENVSEC not in g["body"] and "<script>alert" not in g["body"])
chk("⑩ 계획 전에는 적용 폼 없음·킷 확인 버튼·서버에서 sudo 안내", "apply" not in forms(g["body"]) and "kit" in forms(g["body"]) and "sudo tst-update" in g["body"] and "적용은 웹에서 하지 않습니다" in g["body"])
chk("⑩ 인라인 스크립트·핸들러·style 없음", not re.search(r"<script(?![^>]*\bsrc=)", g["body"]) and not re.search(r"\son[a-z]+=", g["body"]) and " style=" not in g["body"])
# 권한·CSRF
n_ = len(applied()); su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
anon = http("GET", "/service"); chk("⑩ 로그인 없이 /service → 로그인으로", anon["status"] == 303 and anon["h"].get("location") == "/login")
chk("⑩ GET 으로 변경 불가(405)", all(http("GET", p_, {"Cookie": CK})["status"] == 405 for p_ in ("/service/apply", "/service/plan", "/service/kit")))
chk("⑩ CSRF 없음/틀림/Origin 없음/쿠키 없음 → 거부·도구 0", post("/service/apply", CK, csrf="", service="n8n", confirm="n8n", code=code_now())["status"] == 403 and post("/service/apply", CK, csrf="x" * 40, service="n8n", confirm="n8n", code="123456")["status"] == 403
    and post("/service/apply", CK, origin=False, csrf=T, service="n8n", confirm="n8n", code="123456")["status"] == 403 and post("/service/apply", "", csrf=T, service="n8n", confirm="n8n", code="123456")["h"].get("location") == "/login"
    and post("/service/plan", CK, csrf="", service="n8n")["status"] == 403 and post("/service/kit", CK, csrf="")["status"] == 403 and len(applied()) == n_)
s0 = su_n()
chk("⑩ 입력 오류(이름 형식·확인 불일치) → 400·step-up 호출 없음", post("/service/apply", CK, csrf=T, service="n8n;id", confirm="n8n;id", code=code_now())["status"] == 400 and post("/service/apply", CK, csrf=T, service="n8n", confirm="n8", code=code_now())["status"] == 400
    and post("/service/plan", CK, csrf=T, service="--all")["status"] == 400 and su_n() == s0 and len(applied()) == n_)
r = post("/service/apply", CK, csrf=T, service="n8n", confirm="n8n", code="12345"); chk("⑩ 코드 형식 오류 → 400·op 호출 없음", r["status"] == 400 and len(applied()) == n_)
r = post("/service/apply", CK, csrf=T, service="n8n", confirm="n8n", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑩ 코드가 틀리면 401·미실행", r["status"] == 401 and len(applied()) == n_)
# 계획 → 적용
r = post("/service/apply", CK, csrf=T, service="n8n", confirm="n8n", code=code_now()); chk("⑩ 계획 없이 적용 → 409(no_plan)·도구 0", r["status"] == 409 and "계획" in r["body"] and len(applied()) == n_)
r = post("/service/plan", CK, csrf=T, service="nope"); chk("⑩ 목록에 없는 서비스 계획 → 404", r["status"] == 404 and "목록에 없는" in r["body"])
r = post("/service/plan", CK, csrf=T, service="n8n"); T2 = csrf_of(r)
chk("⑩ 계획 보기 → 성공 안내·계획 출력·적용 폼(서비스 이름 재입력·인증 코드)", r["status"] == 200 and "계획이 성공했습니다" in r["body"] and "적용하면:" in r["body"] and apply_forms(r["body"]) == {"n8n"} and "확인 입력: «" in r["body"] and 'name="code"' in r["body"]
    and "DB 데이터는 자동으로 되돌리지 않습니다" in r["body"])
set_backup("none"); r = post("/service/apply", CK, csrf=T2, service="n8n", confirm="n8n", code=code_now())
chk("⑩ 백업 기록이 없으면 409(no_backup)·도구 0·계획은 유지", r["status"] == 409 and "백업" in r["body"] and len(applied()) == n_ and apply_forms(r["body"]) == {"n8n"}); set_backup("ok")
hold(True); r = post("/service/apply", CK, csrf=T2, service="n8n", confirm="n8n", code=code_now()); loc = r["h"].get("location", "")
chk("⑩ 적용 → /jobs/<id> 로 이동", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None); time.sleep(0.4)
pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 진행 화면: 터미널 로그·«브라우저를 닫아도»·자동 갱신 표식·서비스 화면 링크·회원 이름 0", pg["status"] == 200 and "서비스 업데이트 — n8n 진행 중" in pg["body"] and "브라우저를 닫아도 작업은 계속 진행됩니다" in pg["body"] and 'data-job="/jobs/' in pg["body"]
    and 'class="term"' in pg["body"] and 'href="/service"' in pg["body"] and not any(m in pg["body"] for m in MEMBERS) and ENVSEC not in pg["body"])
gg = http("GET", "/service", {"Cookie": CK})
chk("⑩ 진행 중에는 적용 폼 숨김·진행 안내·작업 표", not apply_forms(gg["body"]) and "서비스 업데이트가 진행 중입니다" in gg["body"] and f'href="{loc}"' in gg["body"])
rr = post("/service/apply", CK, csrf=T2, service="postgres", confirm="postgres", code=code_now()); chk("⑩ 진행 중 억지 적용 → 409(계획 없음 또는 진행 중)·도구 추가 실행 0", rr["status"] == 409 and len(applied()) == n_ + 1)
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 완료 화면", "서비스 업데이트 — n8n 완료" in pg["body"] and "5/5 성공" in pg["body"] and "&lt;회원&gt;" in pg["body"] and not any(m in pg["body"] for m in MEMBERS) and ENVSEC not in pg["body"])
# 실패 화면
http("GET", "/service", {"Cookie": CK}); r = post("/service/plan", CK, csrf=T2, service="n8n"); T3 = csrf_of(r)
hold(True); put("fail", ""); r = post("/service/apply", CK, csrf=T3, service="n8n", confirm="n8n", code=code_now()); loc = r["h"].get("location", ""); hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); os.remove(flag("fail"))
pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 실패 화면: 자동 되돌리기 완료를 눈에 띄게·DB 덤프 복원 안내·실패한 변경 보존 위치·백업 위치", "서비스 업데이트 — n8n 실패" in pg["body"] and "자동으로 되돌렸습니다" in pg["body"] and 'class="msg err"' in pg["body"] and "DB 데이터는 자동으로 되돌리지 않았습니다" in pg["body"]
    and "pg_dumpall.sql.gz" in pg["body"] and "compose.yml.failed-" in pg["body"] and "/var/backups/tst/service-update/" in pg["body"] and not any(m in pg["body"] for m in MEMBERS) and ENVSEC not in pg["body"])
http("GET", "/service", {"Cookie": CK}); r = post("/service/plan", CK, csrf=T3, service="n8n"); T4 = csrf_of(r)
hold(True); put("fail", ""); put("rollback.bad", ""); r = post("/service/apply", CK, csrf=T4, service="n8n", confirm="n8n", code=code_now()); loc = r["h"].get("location", ""); hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); os.remove(flag("fail")); os.remove(flag("rollback.bad"))
pg = http("GET", loc, {"Cookie": CK}); chk("⑩ 되돌린 뒤에도 올라오지 않으면 별도 경고", "되돌린 뒤에도 서비스가 올라오지 않았습니다" in pg["body"] and "지금 서버에서 확인하세요" in pg["body"])
# 킷 확인
n_k = len(lines(KITLOG)); r = post("/service/kit", CK, csrf=T4)
chk("⑩ 킷 업데이트 확인: 현재·최신·변경 내역·적용은 서버에서", r["status"] == 200 and "새 버전이 있습니다" in r["body"] and "1.7.0" in r["body"] and "1.8.0" in r["body"] and "## 1.8.0" in r["body"] and "sudo tst-update" in r["body"] and not any(m in r["body"] for m in MEMBERS)
    and len(lines(KITLOG)) == n_k + 1 and lines(KITLOG)[-1] == "--check")
put("kit.mode", "net"); r = post("/service/kit", CK, csrf=T4)
chk("⑩ 네트워크 실패 → 오류 페이지가 아니라 «확인하지 못했습니다»(200)", r["status"] == 200 and "확인하지 못했습니다" in r["body"] and "오류가 아닙니다" in r["body"])
put("kit.mode", "same"); r = post("/service/kit", CK, csrf=T4); chk("⑩ 이미 최신", "이미 최신 버전입니다" in r["body"])
# JS 문법
if shutil.which("node"):
    js = http("GET", "/static/admin.js")["body"]; pth = os.path.join(TMP, "admin.js"); open(pth, "w", encoding="utf-8").write(js)
    chk("⑩ admin.js 문법(node --check)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0)
else: print("건너뜀: node 없음 → JS 문법 시험")

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (SOCK + ".out", SOCK + ".err", wout.name, werr.name, AUDIT))
chk("⑪ 도우미·웹 로그·감사에 회원 이름·env 값·비밀번호 0건", not any(m.encode() in blob for m in MEMBERS) and ENVSEC.encode() not in blob and PW.encode() not in blob)
chk("⑪ 응답 전체(웹)에 회원 이름·env 값 0건", not any(m in x["body"] for x in ALL for m in MEMBERS) and not any(ENVSEC in x["body"] for x in ALL))
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
