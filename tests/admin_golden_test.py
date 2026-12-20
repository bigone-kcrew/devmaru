#!/usr/bin/env python3
"""Golden 웹 지원 시험(design/golden-web-plan.md). 실행: python3 -I kit/tests/admin_golden_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 golden·member-update-all·member-list 를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. 실제 Docker·이미지 빌드는 하지 않는다. PAM 은 가짜 모듈."""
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

TMP = tempfile.mkdtemp(prefix="tst-golden-"); os.chmod(TMP, 0o755)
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
def flag(n): return os.path.join(CD, n)
RUNLOG, READLOG = os.path.join(CD, "run.log"), os.path.join(CD, "read.log")
def put(name, text): open(flag(name), "w", encoding="utf-8").write(text)
def tool(name, body):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, 0o755); return p
HOLD = f'while [ -e {flag("hold")} ]; do sleep 0.1; done\nif [ -e {flag("fail")} ]; then echo "실패: 가짜 오류"; exit 1; fi'
CHECK = {"current": {"pointer": "tst-dev:0.9.0", "images": ["0.9.0", "0.9.1-rc1", "<b>x</b>"], "running": {"dev-alice": "tst-dev:0.8.0", "dev-bob": "tst-dev:0.9.0"}, "stale": ["dev-alice"],
                     "manifest": "/x/0.9.0.manifest", "manifest_ok": True, "disk": "1G 사용 · 2G 여유"}, "checked_at": "2026-12-08T10:00:00+0900", "from_cache": True,
         "upstream": [{"name": "Claude Code", "state": "new", "pinned": "2.1.0", "latest": "2.2.0", "note": "alice 노트"}, {"name": "Codex", "state": "major", "pinned": "1.0.0", "latest": "2.0.0"},
                      {"name": "pnpm", "state": "same", "pinned": "9.0.0", "latest": "9.0.0", "cached_at": "2026-12-08T09:30:00+0900"}, {"name": "<script>alert(1)</script>", "state": "bogus", "pinned": "x", "latest": "y"}]}
put("check.json", json.dumps(CHECK)); put("check.rc", "10"); put("mua.result", "READY")
AUTO0 = {"version": 1, "stable": "0.9.0", "next": "0.9.1", "pending": None, "rollback": None}
AUTO1 = dict(AUTO0, rollback={"from": "tst-dev:0.8.9", "to": "tst-dev:0.9.0", "at": "2026-12-08T00:00:00+0900"})
put("auto.json", json.dumps(AUTO0))
GOLDEN = tool("tst-golden", f'''case "$1" in
check) echo "check" >> {READLOG}; cat {CD}/check.json; exit $(cat {CD}/check.rc);;
progress) echo "progress $2" >> {READLOG}; echo "ai-golden-progress $2  (로그 /tmp/build-$2-rc1.log)"; echo "[1/4 빌드(3/9)] → 2/4 selftest"; echo "경과 1분 02초"; exit 0;;
promote) if [ "$3" = --plan ]; then echo "plan $2" >> {READLOG}; [ -e {flag("plan.fail")} ] && {{ echo "ERROR: RC image not found" >&2; exit 1; }}
    echo "Golden promotion — tst-dev:$2-rc1 -> tst-dev:$2"; echo "PLAN only — no image tag, manifest, or pointer changes."; [ -e {flag("plan.nochanges")} ] && echo "WARNING: changes file is not present yet"; exit 0; fi
  echo "golden $*" >> {RUNLOG}; echo "=== SELF-TEST ==="; echo "canary 시험 사용자 alice 의 설정 보존"; {HOLD}
  echo "성공: 승격 완료"; exit 0;;
rc) echo "golden $*" >> {RUNLOG}; echo "[1/5] Dockerfile"; echo "dev-bob 컨테이너는 건드리지 않는다"; {HOLD}
  echo "성공: RC 완료"; exit 0;;
update-all) if [ "$2" = --status ]; then echo "auto" >> {READLOG}; cat {CD}/auto.json; exit 0; fi
  echo "golden $*" >> {RUNLOG}; echo "[1/5] 사전 확인"; echo "dev-bob 은 작업 중이라 대기"; {HOLD}
  echo "RESULT: DONE"; exit 0;;
rollback) echo "golden $*" >> {RUNLOG}; echo "포인터를 되돌렸습니다"; {HOLD}
  echo "RESULT: ROLLED_BACK"; exit 0;;
esac
echo "알 수 없는 서브명령 $1" >&2; exit 2''')
MUA = tool("tst-member-update-all", f'''if [ "$1" = --json ]; then echo "mua --json" >> {READLOG}; R=$(cat {CD}/mua.result)
  case $R in READY) B=0; X=0;; BLOCKED) B=2; X=2;; REVIEW) B=0; X=3;; *) printf '{{"version":1,"result":"ERROR","error":"alice 상태 오류"}}\\n'; exit 1;; esac
  printf '{{"version":1,"at":"2026-11-29T00:00:00Z","result":"%s","image":"tst-dev:0.9.0","image_id":"sha","summary":{{"members":2,"ready":%s,"busy":%s,"missing":0,"current":1,"outdated":1,"suspended":0}}}}\\n' "$R" $((2-B)) $B; exit $X; fi
echo "mua $*" >> {RUNLOG}
echo "Golden Image Update Preflight"; printf '%-18s %-18s %-7s\\n' alice dev-alice 0; printf '%-18s %-18s %-7s\\n' bob dev-bob 0
echo "Summary:"; echo "  members:   2"; echo "RESULT: READY"; echo "Updating 1 container(s)."
echo "Updating: alice"; echo "Container: dev-alice"; echo "[3/5] Start container..."; echo "OK"; echo "ERROR: user bootstrap failed for alice"; {HOLD}
echo "OK"; exit 0''')
LISTJSON = json.dumps({"members": [{"id": i, "email": i + "@example.org", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0} for i in MEMBERS]})
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")

def start_helper(sock, extra=()):
    a = ["--socket", sock, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML, "--golden", GOLDEN,
         "--member-update-all", MUA, "--maint-lock", LOCK, "--golden-disk-path", TMP, "--golden-min-free-gb", "0", "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD] + list(extra)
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
    s = socket.socket(socket.AF_UNIX); s.settimeout(30); s.connect(sock or SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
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
def start_job(sid, op, a):
    su(sid); r = req(op, sid, a); return r["result"]["job"] if r.get("ok") else None

OPS8 = {"golden.check": {}, "golden.members": {}, "golden.progress": {"version": "0.9.1"}, "golden.jobs": {}, "golden.promote.plan": {"version": "0.9.1"}, "golden.rc": {"version": "0.9.1"},
        "golden.promote": {"version": "0.9.1", "confirm": "0.9.1"}, "golden.update_members": {"confirm": "회원 갱신"}}
# ① 세션 없이 거부·도구 0
chk("① 세션 없이 모든 golden op → no_session", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in OPS8.items()))
chk("① 도구는 하나도 실행되지 않음", not lines(RUNLOG) and not lines(READLOG))
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② step-up 열(계획서 표)
chk("② step-up: 읽기·계획 아니오 / rc·promote·update_members 예", not any(M.OPS[o].stepup for o in ("golden.check", "golden.members", "golden.progress", "golden.jobs", "golden.promote.plan"))
    and all(M.OPS[o].stepup and M.OPS[o].check for o in ("golden.rc", "golden.promote", "golden.update_members")))
chk("② RC·승격·갱신 job 실행 제한이 기본(20분)보다 길다", all(M.GOLDEN_TIMEOUT[o] > M.JOB_TIMEOUT for o in ("golden.rc", "golden.promote", "golden.update_members")))
# ③ step-up 없이 거부 — 도구 0
rs = [req(o, sid, OPS8[o]) for o in ("golden.rc", "golden.promote", "golden.update_members")]
chk("③ step-up 없이 변경 op → 사전 검사 거부 또는 stepup_required", all(err(r) in ("stepup_required", "no_plan") for r in rs) and err(rs[0]) == "stepup_required" and err(rs[2]) == "stepup_required")
chk("③ 변경 도구 실행 0", not lines(RUNLOG))
# ④ 인자 검증·주입
bad = ["1.2", "1.2.3;id", "a.b.c", "1.2.3 ", " 1.2.3", "-1.2.3", "1.2.3\n", "12345.1.1", "", "1.2.3.4", "--plan", "1.2.3&&id", "1.2.$(id)", "1.2.3\x00", "１.２.３", "../1.2.3", "1.2.3|x", "1.2.-3"]
for o in ("golden.progress", "golden.promote.plan", "golden.rc", "golden.promote"):
    su(sid)
    rr = [req(o, sid, dict(OPS8[o], version=v, **({"confirm": v} if o == "golden.promote" else {}))) for v in bad]
    chk("④ %s: 버전 형식 밖 전부 bad_request" % o, all(err(r) == "bad_request" for r in rr))
chk("④ 추가 키·타입·누락은 bad_request", err(req("golden.rc", sid, {"version": "1.0.0", "with": "vercel"})) == "bad_request" and err(req("golden.rc", sid, {"version": 1})) == "bad_request"
    and err(req("golden.promote", sid, {"version": "1.0.0"})) == "bad_request" and err(req("golden.update_members", sid, {})) == "bad_request" and err(req("golden.update_members", sid, {"confirm": "x", "force": "1"})) == "bad_request"
    and err(req("golden.check", sid, {"x": "1"})) == "bad_request" and err(req("golden.progress", sid, {})) == "bad_request")
chk("④ 거부된 요청으로 도구 실행 0", not lines(RUNLOG))
# ⑤ 읽기 op
r = req("golden.check", sid); d = r.get("result") or {}
chk("⑤ check: 포인터·이미지 태그·업스트림 행·최신 여부", r["ok"] and d["pointer"] == "tst-dev:0.9.0" and d["images"] == ["0.9.0", "0.9.1-rc1"] and d["rc"] == 10 and d["manifest_ok"] is True
    and [x["name"] for x in d["upstream"]] == ["Claude Code", "Codex", "pnpm"] and d["upstream"][0]["latest"] == "2.2.0" and d["disk"]["free"] > 0)
chk("⑤ check: 컨테이너 이름은 개수로만(회원 이름 0)·노트 제외", d["stale"] == 1 and d["running"] == 2 and not any(m in json.dumps(r) for m in MEMBERS))
n = len(lines(READLOG)); req("golden.check", sid); chk("⑤ check 는 2분 캐시(도구 1번만)", len(lines(READLOG)) == n)
r = req("golden.members", sid); d = r.get("result") or {}
chk("⑤ members: READY·집계만(회원 ID 없음)", r["ok"] and d["result"] == "READY" and d["summary"]["members"] == 2 and d["summary"]["busy"] == 0 and "members" not in d and not any(m in json.dumps(r) for m in MEMBERS))
put("mua.result", "BLOCKED"); r = req("golden.members", sid); chk("⑤ members: 종료 코드 2 → BLOCKED·작업 중 2명", r["ok"] and r["result"]["result"] == "BLOCKED" and r["result"]["summary"]["busy"] == 2)
put("mua.result", "REVIEW"); chk("⑤ members: 종료 코드 3 → REVIEW", req("golden.members", sid)["result"]["result"] == "REVIEW")
put("mua.result", "ERROR"); r = req("golden.members", sid); chk("⑤ members: 종료 코드 1 → ERROR·회원 이름 가림", r["ok"] and r["result"]["result"] == "ERROR" and "alice" not in json.dumps(r))
put("mua.result", "READY")
r = req("golden.progress", sid, {"version": "0.9.1"}); chk("⑤ progress: 텍스트 반환", r["ok"] and "2/4 selftest" in r["result"]["text"] and r["result"]["rc"] == 0 and "progress 0.9.1" in lines(READLOG))
chk("⑤ 읽기 op 는 step-up 없이·변경 도구 0", not lines(RUNLOG))
# ⑥ 승격 계획 → 승격 게이트
P_ = lambda v="0.9.1", **k: req("golden.promote", sid, dict({"version": v, "confirm": v}, **k))
su(sid); chk("⑥ 계획 없이 승격 → no_plan·코드 미소비·도구 0", err(P_()) == "no_plan" and left(sid) > 0 and not lines(RUNLOG))
put("plan.fail", ""); r = req("golden.promote.plan", sid, {"version": "0.9.1"})
chk("⑥ 계획 실패(RC 이미지 없음) → ok False·승격 허용 안 됨", r["ok"] and r["result"]["ok"] is False and r["result"]["ready"] is False and "RC image not found" in r["result"]["text"] and err(P_()) == "no_plan")
os.remove(flag("plan.fail")); put("plan.nochanges", ""); r = req("golden.promote.plan", sid, {"version": "0.9.1"})
chk("⑥ 변경 내용 파일 없음 → 계획은 통과해도 승격 불가", r["result"]["ok"] and r["result"]["changes_missing"] is True and err(P_()) == "no_plan"); os.remove(flag("plan.nochanges"))
r = req("golden.promote.plan", sid, {"version": "0.9.1"}); chk("⑥ 계획 성공 → ready·유효 시간", r["result"]["ready"] is True and r["result"]["valid_secs"] == 1800 and "PLAN only" in r["result"]["text"])
chk("⑥ jobs: 유효한 계획 버전 목록", req("golden.jobs", sid)["result"]["plans"] == ["0.9.1"])
chk("⑥ 버전 불일치(다른 버전의 계획은 소용없음)·재입력 불일치 → 거부·코드 미소비", err(P_("0.9.2")) == "no_plan" and err(P_("0.9.1", confirm="0.9.2")) == "confirm_mismatch" and err(P_("0.9.1", confirm="")) == "confirm_mismatch"
    and left(sid) > 0 and not lines(RUNLOG))
# 정비 락
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX)
chk("⑥ 정비 락이 잡혀 있으면 승격·RC·갱신 모두 busy(maint)·코드 미소비·도구 0", all(err(x) == "busy" and x.get("why") == "maint" for x in (P_(), req("golden.rc", sid, {"version": "0.9.1"}), req("golden.update_members", sid, {"confirm": "회원 갱신"})))
    and left(sid) > 0 and not lines(RUNLOG) and req("golden.jobs", sid)["result"]["maint_busy"] is True)
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
# 승격 실행
hold(True); su(sid); r = P_()
chk("⑥ 승격 성공 시작 → job", r["ok"] and re.fullmatch(r"[A-Za-z0-9_-]{22}", r["result"]["job"]) is not None); jp = r["result"]["job"]; time.sleep(0.4)
chk("⑥ 승격 도구 인자는 고정(promote 0.9.1)", lines(RUNLOG) == ["golden promote 0.9.1"])
chk("⑥ 계획은 한 번만(기록 삭제)", req("golden.jobs", sid)["result"]["plans"] == [])
# 중복 거부
su(sid); n_ = left(sid)
x = [req("golden.rc", sid, {"version": "0.9.2"}), req("golden.update_members", sid, {"confirm": "회원 갱신"}), P_("0.9.1")]
chk("⑦ 진행 중 Golden 작업이 있으면 다른 변경은 busy(dup)·코드 미소비·도구 추가 실행 0", all(err(y) in ("busy", "no_plan") for y in x) and err(x[0]) == "busy" and x[0].get("why") == "dup" and err(x[1]) == "busy" and left(sid) > 0 and len(lines(RUNLOG)) == 1)
jj = req("golden.jobs", sid)["result"]["jobs"]
chk("⑦ jobs: 진행 중 승격 1건·회원 정보 없음", len(jj) == 1 and jj[0]["op"] == "golden.promote" and jj[0]["state"] == "running" and jj[0]["ver"] == "0.9.1" and not any(m in json.dumps(jj) for m in MEMBERS))
hold(False); res = wait_job(sid, jp)
chk("⑦ 승격 job 완료·로그에 회원 이름 0(<회원> 으로 대체)", res and res["state"] == "done" and "승격 완료" in res["log"] and "alice" not in res["log"] and "<회원>" in res["log"] and res["op"] == "golden.promote" and res["ver"] == "0.9.1")
# ⑧ RC
os.remove(RUNLOG); su(sid); r = req("golden.rc", sid, {"version": "0.9.3"}); jr = r["result"]["job"]; wait_job(sid, jr)
chk("⑧ RC: 고정 인자(rc 0.9.3 --yes)", lines(RUNLOG) == ["golden rc 0.9.3 --yes"])
su(sid); r = req("golden.rc", sid, {}); wait_job(sid, r["result"]["job"]); chk("⑧ 버전 생략 RC → rc --yes", lines(RUNLOG)[-1] == "golden rc --yes")
hold(True); su(sid); r = req("golden.rc", sid, {"version": "0.9.4"}); jr = r["result"]["job"]; time.sleep(0.3)
chk("⑧ RC 는 백그라운드(요청은 바로 반환)·진행 중 상태", r["ok"] and req("job.status", sid, {"job": jr})["result"]["state"] == "running")
su(sid); r2 = req("golden.rc", sid, {"version": "0.9.4"}); chk("⑧ 같은 RC 중복 실행 거부(dup)·코드 미소비", err(r2) == "busy" and r2.get("why") == "dup" and left(sid) > 0)
chk("⑧ 진행 중에도 progress 조회 가능", req("golden.progress", sid, {"version": "0.9.4"})["ok"])
# 로그인 다시(브라우저를 닫았다 연 것) — 같은 job 이 계속 돌고 있다
sid2 = login(); jj = req("golden.jobs", sid2)["result"]["jobs"]
chk("⑧ 다른 세션에서도 진행 중 RC 를 찾는다(브라우저를 닫아도 계속)", jj and jj[0]["op"] == "golden.rc" and jj[0]["state"] == "running" and jj[0]["job"] == jr)
sid = sid2
hold(False); res = wait_job(sid, jr)
chk("⑧ RC 완료·로그의 회원 이름 가림", res["state"] == "done" and "RC 완료" in res["log"] and "dev-bob" not in res["log"] and "bob" not in res["log"] and "dev-<회원>" in res["log"])
open(flag("fail"), "w").close(); su(sid); r = req("golden.rc", sid, {"version": "0.9.5"}); res = wait_job(sid, r["result"]["job"]); os.remove(flag("fail"))
chk("⑧ 도구 실패 → failed", res["state"] == "failed" and res["rc"] == 1)
# ⑨ 회원 갱신 게이트
os.remove(RUNLOG); U = lambda c="회원 갱신": req("golden.update_members", sid, {"confirm": c})
su(sid); chk("⑨ 확인 문구 불일치 → confirm_mismatch·코드 미소비", all(err(U(c)) == "confirm_mismatch" for c in ("", "회원갱신", "update", "회원 갱신 ")) and left(sid) > 0)
for st, code in (("BLOCKED", "BLOCKED"), ("REVIEW", "REVIEW"), ("ERROR", "ERROR")):
    put("mua.result", st); r = U()
    chk("⑨ %s → golden_blocked(강제 옵션 없음)·상태·작업 중 집계·코드 미소비·갱신 도구 0" % st, err(r) == "golden_blocked" and r["state"] == code and left(sid) > 0 and not lines(RUNLOG) and not any(m in json.dumps(r) for m in MEMBERS))
chk("⑨ BLOCKED 응답에 작업 중 회원 수 집계", (put("mua.result", "BLOCKED"), U())[1].get("busy") == 2)
put("mua.result", "READY"); hold(True); su(sid); r = U(); ju = r["result"]["job"]; time.sleep(0.4)
chk("⑨ READY → 갱신 job·인자 없음(옵션 주입 불가)", r["ok"] and [l.strip() for l in lines(RUNLOG)] == ["mua"]); hold(False); res = wait_job(sid, ju)
lg = res["log"]
chk("⑨ 갱신 로그: 회원 이름·컨테이너·표 0·허용 줄만", res["state"] == "done" and not any(m in lg for m in MEMBERS) and "dev-" not in lg and "Container:" not in lg and "Updating: " not in lg
    and "회원 컨테이너 1번째 갱신 시작" in lg and "[3/5] Start container" in lg and "RESULT: READY" in lg and "회원 정보가 든 줄은 표시하지 않습니다" in lg)
chk("⑨ 갱신 로그: ERROR 줄도 회원 이름 가림", "ERROR: user bootstrap failed for <회원>" in lg)
# ⑩ 디스크 부족
SOCK2 = os.path.join(TMP, "h2.sock"); hp2 = start_helper(SOCK2, ["--golden-min-free-gb", "100000000"]); sid_b = login(SOCK2); su(sid_b, SOCK2)
r = req("golden.rc", sid_b, {"version": "0.9.6"}, SOCK2)
chk("⑩ 디스크 여유 부족 → low_disk·코드 미소비·도구 0", err(r) == "low_disk" and r["need_gb"] == 100000000 and left(sid_b, SOCK2) > 0 and len([l for l in lines(RUNLOG) if l.startswith("golden rc")]) == 0)
chk("⑩ low_disk 로 RC 미실행(RC 호출 기록은 앞선 것뿐)", err(r) == "low_disk" and left(sid_b, SOCK2) > 0)
hp2.terminate(); hp2.wait(5)
# ⑪ 감사
time.sleep(0.2); au = audit_lines()
st = [l for l in au if l["event"] == "job_start" and l["op"].startswith("golden.")]
chk("⑪ 감사: job_start 에 op·버전(args)만", any(l["op"] == "golden.rc" and l["args"] == {"version": "0.9.3"} for l in st) and any(l["op"] == "golden.promote" and l["args"] == {"version": "0.9.1"} for l in st)
    and any(l["op"] == "golden.update_members" and l["args"] == {} for l in st))
chk("⑪ 감사: job_end 결과·거부 사유(busy·confirm)", any(l["event"] == "job_end" and l["op"] == "golden.rc" and l["result"] == "ok" for l in au) and any(l["event"] == "job_end" and l["op"] == "golden.rc" and l["result"] == "fail" for l in au)
    and any(l["event"] == "op_denied" and l.get("reason") == "stepup_required" for l in au) and any(l["event"] == "op" and l.get("reason") == "no_plan" for l in au)
    and any(l["event"] == "op" and l.get("reason") == "golden_blocked" for l in au) and any(l["event"] == "op" and l.get("reason") == "busy" for l in au))
chk("⑪ 감사: golden 읽기 op 는 view", any(l["event"] == "view" and l["op"] == "golden.check" for l in au))
chk("⑪ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in au))

# ⑭ 원클릭 업데이트·되돌리기(1.9.8): 인자 없는 op · step-up 한 번 · RC 와 같은 사전 검사 · 고정 argv
chk("⑭ update_all·rollback: step-up·사전 검사·인자 없음·실행 제한이 RC 보다 길다", all(M.OPS[o].stepup and M.OPS[o].check and M.OPS[o].args == {} for o in ("golden.update_all", "golden.rollback"))
    and M.GOLDEN_TIMEOUT["golden.update_all"] > M.GOLDEN_TIMEOUT["golden.rc"] and M.GOLDEN_TIMEOUT["golden.rollback"] > M.JOB_TIMEOUT)
os.remove(RUNLOG) if os.path.exists(RUNLOG) else None
chk("⑭ step-up 없이 → stepup_required·도구 0", err(req("golden.update_all", sid, {})) == "stepup_required" and not lines(RUNLOG))
su(sid); chk("⑭ 인자를 주면(버전·강제) bad_request·코드 미소비", err(req("golden.update_all", sid, {"version": "0.9.1"})) == "bad_request" and err(req("golden.update_all", sid, {"force": "1"})) == "bad_request"
    and err(req("golden.rollback", sid, {"yes": "1"})) == "bad_request" and left(sid) > 0 and not lines(RUNLOG))
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX); x = req("golden.update_all", sid, {})
chk("⑭ 정비 락 → busy(maint)·코드 미소비·도구 0", err(x) == "busy" and x.get("why") == "maint" and left(sid) > 0 and not lines(RUNLOG)); fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
x = req("golden.rollback", sid, {}); chk("⑭ 되돌릴 기록이 없으면 rollback → wrong_state·코드 미소비·도구 0", err(x) == "wrong_state" and left(sid) > 0 and not lines(RUNLOG))
hold(True); r = req("golden.update_all", sid, {}); ja = (r.get("result") or {}).get("job"); time.sleep(0.4)
chk("⑭ 원클릭 → job·고정 인자(--yes·디스크 기준은 도우미 설정값)", r.get("ok") and lines(RUNLOG) == ["golden update-all --yes --min-free-gb 0 --disk-path " + TMP] and left(sid) == 0)
su(sid); x = [req("golden.rc", sid, {}), req("golden.update_all", sid, {}), req("golden.rollback", sid, {})]
chk("⑭ 진행 중이면 RC·원클릭·되돌리기 모두 busy(dup)·코드 미소비", all(err(y) == "busy" and y.get("why") == "dup" for y in x) and left(sid) > 0 and len(lines(RUNLOG)) == 1)
chk("⑭ jobs: 원클릭 1건 진행 중", req("golden.jobs", sid)["result"]["jobs"][0]["op"] == "golden.update_all")
hold(False); res = wait_job(sid, ja)
chk("⑭ 원클릭 완료·로그의 회원 이름 가림", res and res["state"] == "done" and "RESULT: DONE" in res["log"] and "bob" not in res["log"] and "dev-<회원>" in res["log"])
d = req("golden.check", sid)["result"]
chk("⑭ check 에 다음 후보 버전(update-all --status)·되돌리기 없음", d["auto"] == {"next": "0.9.1", "pending": None, "rollback": None})
put("auto.json", json.dumps(AUTO1)); su(sid); r = req("golden.rollback", sid, {}); res = wait_job(sid, r["result"]["job"])
chk("⑭ 기록이 있으면 되돌리기 job·고정 인자", res["state"] == "done" and lines(RUNLOG)[-1] == "golden rollback --yes" and "ROLLED_BACK" in res["log"])
d = req("golden.check", sid)["result"]; chk("⑭ check: 되돌리기 기록(from·to)", d["auto"]["rollback"] == {"from": "tst-dev:0.8.9", "to": "tst-dev:0.9.0"})
put("auto.json", "{bad")      # 새 도우미(아래)는 캐시가 비어 있어 이 값을 읽는다
SOCK3 = os.path.join(TMP, "h3.sock"); hp3 = start_helper(SOCK3, ["--golden-min-free-gb", "100000000"]); sid_c = login(SOCK3); su(sid_c, SOCK3)
r = req("golden.update_all", sid_c, {}, SOCK3)
chk("⑭ 디스크 여유 부족 → low_disk·코드 미소비·도구 0", err(r) == "low_disk" and left(sid_c, SOCK3) > 0 and not any("update-all --yes" in l for l in lines(RUNLOG)[1:]))
d = req("golden.check", sid_c, None, SOCK3)["result"]; chk("⑭ --status 출력이 깨져도 현황은 보이고 auto 는 None", d["pointer"] == "tst-dev:0.9.0" and d["auto"] is None)
hp3.terminate(); hp3.wait(5); put("auto.json", json.dumps(AUTO1))
au = audit_lines(); chk("⑭ 감사: job_start 원클릭·되돌리기(args 비어 있음)", any(l["event"] == "job_start" and l["op"] == "golden.update_all" and l["args"] == {} for l in au) and any(l["event"] == "job_start" and l["op"] == "golden.rollback" for l in au))

# ⑫ 웹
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
    s = socket.socket(); s.settimeout(30); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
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
def forms(body): return set(re.findall(r'action="/golden/([a-z]+)"', body))
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r))
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑫ 웹 로그인", r["status"] == 303)
os.remove(RUNLOG) if os.path.exists(RUNLOG) else None
g = http("GET", "/golden", {"Cookie": CK}); T = csrf_of(g)
chk("⑫ 승격 폼 한 줄 배치(form.row · .line 안에 버전 입력+계획 보기, 안내는 아래)", re.search(r'action="/golden/plan"[^>]*class="row"><input type="hidden" name="csrf"[^>]*><label for="pv">[^<]*</label><div class="line"><input id="pv" name="version"[^>]*><button type="submit">계획 보기</button></div><p class="hint">', g["body"]) is not None)
chk("⑫ 탭 노출: «서버» 그룹 아래 Golden 탭(현재 화면 강조)", 'href="/golden">서버</a>' in http("GET", "/members", {"Cookie": CK})["body"] and '<a href="/golden" aria-current="page">Golden</a>' in g["body"] and g["status"] == 200)
chk("⑫ 현황: 포인터·업스트림 행·새것/★major 배지·디스크", g["status"] == 200 and "tst-dev:0.9.0" in g["body"] and "2.2.0" in g["body"] and "★major" in g["body"] and "새것" in g["body"] and "여유" in g["body"])
chk("⑫ 회원 이름·XSS 0", not any(m in g["body"] for m in MEMBERS) and "<script>alert(1)" not in g["body"] and "&lt;b&gt;" not in g["body"])
chk("⑫ 한가할 때: RC·계획·갱신 폼 보임·«브라우저를 닫아도» 안내(RC 폼)", {"rc", "plan", "update"} <= forms(g["body"]) and "브라우저를 닫아도 계속 진행됩니다" in g["body"] and "작업 중인 회원이" not in g["body"])
chk("⑫ 갱신: READY 집계(회원 2·갱신 필요 1)·인증 코드 칸·확인 문구", "READY" in g["body"] and "회원 2" in g["body"] and "갱신 필요 1" in g["body"] and 'name="code"' in g["body"] and 'name="confirm"' in g["body"])
chk("⑫ 인라인 스크립트·핸들러·style 없음", not re.search(r"<script(?![^>]*\bsrc=)", g["body"]) and not re.search(r"\son[a-z]+=", g["body"]) and " style=" not in g["body"])
# 권한·CSRF
n_ = len(lines(RUNLOG)); su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
anon = http("GET", "/golden"); chk("⑫ 로그인 없이 /golden → 로그인으로", anon["status"] == 303 and anon["h"].get("location") == "/login")
chk("⑫ GET 으로 변경 불가(405)", all(http("GET", p_, {"Cookie": CK})["status"] == 405 for p_ in ("/golden/rc", "/golden/promote", "/golden/update", "/golden/plan")))
chk("⑫ CSRF 없음/틀림/Origin 없음/쿠키 없음 → 거부·도구 0", post("/golden/rc", CK, csrf="", version="0.9.7", code=code_now())["status"] == 403 and post("/golden/rc", CK, csrf="x" * 40, version="0.9.7", code="123456")["status"] == 403
    and post("/golden/rc", CK, origin=False, csrf=T, version="0.9.7", code="123456")["status"] == 403 and post("/golden/update", "", csrf=T, confirm="회원 갱신", code="123456")["h"].get("location") == "/login" and len(lines(RUNLOG)) == n_)
s0 = su_n()
chk("⑫ 입력 오류(버전 형식·확인 불일치·문구 불일치) → 400·step-up 호출 없음", post("/golden/rc", CK, csrf=T, version="1.2;id", code=code_now())["status"] == 400 and post("/golden/promote", CK, csrf=T, version="0.9.1", confirm="0.9.2", code=code_now())["status"] == 400
    and post("/golden/update", CK, csrf=T, confirm="no", code=code_now())["status"] == 400 and su_n() == s0 and len(lines(RUNLOG)) == n_)
r = post("/golden/rc", CK, csrf=T, version="0.9.7", code="12345"); chk("⑫ 코드 형식 오류 → 400·op 호출 없음", r["status"] == 400 and len(lines(RUNLOG)) == n_)
r = post("/golden/rc", CK, csrf=T, version="0.9.7", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑫ 코드가 틀리면 401·RC 미실행", r["status"] == 401 and len(lines(RUNLOG)) == n_)
# 승격 흐름
r = post("/golden/plan", CK, csrf=T, version="0.9.1"); T2 = csrf_of(r)
chk("⑫ 계획 보기 → 성공 안내·계획 출력·승격 폼(버전 재입력)", r["status"] == 200 and "승격 계획이 성공했습니다" in r["body"] and "PLAN only" in r["body"] and "promote" in forms(r["body"]) and "확인 입력: «" in r["body"])
r = post("/golden/promote", CK, csrf=T2, version="0.9.2", confirm="0.9.2", code=code_now()); chk("⑫ 계획 없는 버전 승격 → 409(no_plan)·도구 0", r["status"] == 409 and "계획" in r["body"] and len(lines(RUNLOG)) == n_)
hold(True); r = post("/golden/promote", CK, csrf=T2, version="0.9.1", confirm="0.9.1", code=code_now()); loc = r["h"].get("location", "")
chk("⑫ 승격 → /jobs/<id> 로 이동", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None); time.sleep(0.4)
pg = http("GET", loc, {"Cookie": CK})
chk("⑫ 진행 화면: 터미널 로그·«브라우저를 닫아도»·자동 갱신 표식·Golden 로 돌아가는 링크", pg["status"] == 200 and "Golden 승격 진행 중" in pg["body"] and "브라우저를 닫아도 작업은 계속 진행됩니다" in pg["body"] and 'data-job="/jobs/' in pg["body"]
    and 'class="term"' in pg["body"] and 'href="/golden"' in pg["body"] and not any(m in pg["body"] for m in MEMBERS))
gg = http("GET", "/golden", {"Cookie": CK})
chk("⑫ 진행 중에는 변경 폼 모두 숨김·진행 안내·작업 표", forms(gg["body"]) == set() and "작업이 진행 중입니다" in gg["body"] and f'href="{loc}"' in gg["body"])
rr = post("/golden/rc", CK, csrf=T2, version="0.9.8", code=code_now()); chk("⑫ 진행 중 억지 RC → 409·진행 중 Golden 작업 안내", rr["status"] == 409 and "진행 중인 Golden 작업" in rr["body"])
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑫ 완료 화면", "Golden 승격 완료" in pg["body"] and "승격 완료" in pg["body"] and "&lt;회원&gt;" in pg["body"] and not any(m in pg["body"] for m in MEMBERS))
# RC 진행률
hold(True); r = post("/golden/rc", CK, csrf=T2, version="0.9.9", code=code_now()); loc = r["h"].get("location", ""); time.sleep(0.4)
pg = http("GET", loc, {"Cookie": CK}); js = http("GET", loc + "/status", {"Cookie": CK}); jd = json.loads(js["body"])
chk("⑫ RC 진행 화면: 진행률(progress)·JSON 에도 progress", r["status"] == 303 and "2/4 selftest" in pg["body"] and 'id="jobprog"' in pg["body"] and "2/4 selftest" in jd.get("progress", "") and jd["state"] == "running")
gg = http("GET", "/golden", {"Cookie": CK}); chk("⑫ 진행 중 Golden 화면에 진행률 블록", "golden progress" in gg["body"] and "2/4 selftest" in gg["body"])
hold(False); wait_job(sid, loc.rsplit("/", 1)[1])
# 회원 갱신 화면: BLOCKED
put("mua.result", "BLOCKED"); gb = http("GET", "/golden", {"Cookie": CK})
chk("⑫ BLOCKED: 작업 중인 회원 수만 표시·갱신 폼 없음·이름 0", "작업 중인 회원이 2명" in gb["body"] and "update" not in forms(gb["body"]) and not any(m in gb["body"] for m in MEMBERS))
n_ = len(lines(RUNLOG)); r = post("/golden/update", CK, csrf=csrf_of(gb), confirm="회원 갱신", code=code_now())
chk("⑫ BLOCKED 에 억지로 보낸 갱신 → 409(golden_blocked)·상태 표시·갱신 도구 0", r["status"] == 409 and "BLOCKED" in r["body"] and len(lines(RUNLOG)) == n_)
put("mua.result", "READY"); gr = http("GET", "/golden", {"Cookie": CK}); T3 = csrf_of(gr)
hold(True); r = post("/golden/update", CK, csrf=T3, confirm="회원 갱신", code=code_now()); loc = r["h"].get("location", "")
chk("⑫ READY 갱신 → job", r["status"] == 303 and loc.startswith("/jobs/")); hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑫ 갱신 완료 화면: 회원 이름 0", "회원 컨테이너 갱신 완료" in pg["body"] and not any(m in pg["body"] for m in MEMBERS))
# ⑮ 웹 원클릭(1.9.8): 버튼 1개·TOTP 1회·계획 보기 단계 없음 · RC 폼 버전 선택 입력 · 되돌리기
gw = http("GET", "/golden", {"Cookie": CK}); T4 = csrf_of(gw); fm = re.search(r'<form method="post" action="/golden/updateall".*?</form>', gw["body"], re.S)
f_ = fm.group(0) if fm else ""
chk("⑮ 원클릭 폼: 버튼 1개·인증 코드 칸 1개·확인 문구·버전 입력·계획 보기 없음", f_.count("<button") == 1 and f_.count('name="code"') == 1 and 'name="confirm"' not in f_ and 'name="version"' not in f_ and "계획" not in f_ and "<details" not in f_)
chk("⑮ 원클릭 안내: 멈춤 조건·작업 중 회원 대기·다음 버전", "원클릭 업데이트" in gw["body"] and "핀 숫자만" in gw["body"] and "대기" in gw["body"] and "다음 버전 0.9.1" in gw["body"])
chk("⑮ RC 폼: 버전은 선택(required 없음)·다음 후보 미리 보기", re.search(r'<input id="rcv" name="version"(?![^>]*required)[^>]*placeholder="0\.9\.1"', gw["body"]) is not None and "다음 후보: <b class=\"mono\">0.9.1</b>" in gw["body"])
chk("⑮ 되돌리기 기록이 있으면 되돌리기 폼(이전 버전 표시)", "rollback" in forms(gw["body"]) and "tst-dev:0.8.9" in gw["body"])
n_ = len(lines(RUNLOG)); s0 = su_n()
chk("⑮ CSRF 없음 → 403·도구 0", post("/golden/updateall", CK, csrf="", code=code_now())["status"] == 403 and len(lines(RUNLOG)) == n_)
r = post("/golden/updateall", CK, csrf=T4, code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("⑮ 코드가 틀리면 401·도구 0", r["status"] == 401 and len(lines(RUNLOG)) == n_)
s0 = su_n(); hold(True); r = post("/golden/updateall", CK, csrf=T4, code=code_now()); loc = r["h"].get("location", ""); time.sleep(0.4)
chk("⑮ 버튼 한 번(POST 1회) → step-up 1회 → 바로 job(계획·확인 화면 없음)", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None and su_n() == s0 + 1 and lines(RUNLOG)[-1].startswith("golden update-all --yes"))
pg = http("GET", loc, {"Cookie": CK}); chk("⑮ 진행 화면: 원클릭 업데이트 진행 중·회원 이름 0", "Golden 원클릭 업데이트 진행 중" in pg["body"] and not any(m in pg["body"] for m in MEMBERS))
chk("⑮ 진행 중에는 원클릭·되돌리기 폼도 숨김", forms(http("GET", "/golden", {"Cookie": CK})["body"]) == set())
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK}); chk("⑮ 완료 화면", "Golden 원클릭 업데이트 완료" in pg["body"])
T5 = csrf_of(http("GET", "/golden", {"Cookie": CK})); r = post("/golden/rc", CK, csrf=T5, version="", code=code_now()); wait_job(sid, r["h"].get("location", "/x").rsplit("/", 1)[1])
chk("⑮ RC 버전을 비우면 자동(rc --yes)", r["status"] == 303 and lines(RUNLOG)[-1] == "golden rc --yes")
r = post("/golden/rc", CK, csrf=T5, version="1.2;id", code=code_now()); chk("⑮ RC 버전 형식 오류는 여전히 400", r["status"] == 400 and lines(RUNLOG)[-1] == "golden rc --yes")
r = post("/golden/rollback", CK, csrf=T5, code=code_now()); wait_job(sid, r["h"].get("location", "/x").rsplit("/", 1)[1])
chk("⑮ 되돌리기 → job(rollback --yes)", r["status"] == 303 and lines(RUNLOG)[-1] == "golden rollback --yes")
chk("⑮ 업스트림 조회 시각·30분 캐시 안내·한도 초과 행의 직전 성공 값 시각", "업스트림 조회 2026-12-08 10:00" in gw["body"] and "최대 30분 캐시" in gw["body"] and "2026-12-08 09:30 의 직전 성공 값" in gw["body"])
put("auto.json", json.dumps(AUTO0)); req("golden.rc", sid, {"version": "bad"})
with_rb = "rollback" in forms(http("GET", "/golden", {"Cookie": CK})["body"])
chk("⑮ 기록이 없으면 되돌리기 폼 없음", not with_rb)
r = post("/golden/rollback", CK, csrf=T5, code=code_now()); chk("⑮ 기록 없이 억지 되돌리기 → 409(wrong_state)", r["status"] == 409 and lines(RUNLOG)[-1] == "golden rollback --yes")
CHECK2 = json.loads(json.dumps(CHECK)); CHECK2["upstream"][1] = {"name": "Codex", "state": "error", "pinned": "1.0.0", "latest": None, "rate_limited": True}; put("check.json", json.dumps(CHECK2))
su(sid); wait_job(sid, req("golden.rc", sid, {})["result"]["job"])      # Golden 작업이 끝나면 현황 캐시를 버린다
d = req("golden.check", sid)["result"]; chk("⑮ 도우미: rate_limited·cached_at 전달", d["upstream"][1]["rate_limited"] is True and d["upstream"][2]["cached_at"] == "2026-12-08T09:30:00+0900" and d["checked_at"] == "2026-12-08T10:00:00+0900" and d["from_cache"] is True)
chk("⑮ 한도 초과 행은 «조회 한도 초과» 배지", "조회 한도 초과</span>" in http("GET", "/golden", {"Cookie": CK})["body"])

# JS 문법
if shutil.which("node"):
    for nm, p_ in (("admin.js", "/static/admin.js"),):
        js = http("GET", p_)["body"]; pth = os.path.join(TMP, nm); open(pth, "w", encoding="utf-8").write(js)
        chk(f"⑫ {nm} 문법(node --check)", subprocess.run(["node", "--check", pth], capture_output=True).returncode == 0)
else: print("건너뜀: node 없음 → JS 문법 시험")
chk("⑫ 화면 JS 는 progress 칸을 채운다", "jobprog" in http("GET", "/static/admin.js")["body"])

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (SOCK + ".out", SOCK + ".err", wout.name, werr.name, AUDIT))
chk("⑬ 도우미·웹 로그·감사에 회원 이름·비밀번호 0건", not any(m.encode() in blob for m in MEMBERS) and PW.encode() not in blob)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
