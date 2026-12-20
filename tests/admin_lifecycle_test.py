#!/usr/bin/env python3
"""정지·재개·삭제 수명주기 helper op + 웹 화면 시험(T10b). 실행: python3 -I kit/tests/admin_lifecycle_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-suspend·member-archive·member-lifecycle(계약을 흉내 냄)·member-list 를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. PAM 은 가짜 모듈."""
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

TMP = tempfile.mkdtemp(prefix="tst-life-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(LIB_SRC, n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(HELPER_SRC, HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(WEB_SRC, encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)

PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret(); RCODES = C.new_recovery_codes(2)
TOTP_FILE = os.path.join(TMP, "admin-totp"); AUDIT = os.path.join(TMP, "audit.log"); SOCK = os.path.join(TMP, "h.sock"); UID = os.getuid()
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); LOCK = os.path.join(TMP, "maint.lock")
def write_totp(): C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in RCODES], 0)
write_totp()
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
XSS = '<script>alert(1)</script>'
REASON = "휴가 " + "<b>중</b>" + " 정지 사유 " + "Rz7q" + "Lp3x"       # 정지 사유(이 값이 명령줄·감사·응답에 나오면 실패)
def A(m, d, n=0): return f"{m}-202611{d:02d}-0{n}0000"
ARCH_DAVE, ARCH_CAROL = A("dave", 1), A("carol", 2)
LISTJSON = json.dumps({"members": [
    {"id": i, "email": i + "@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "limits": None, "suspended": i in ("bob", "erin")}
    for i in ("alice", "bob", "carol", "dave", "erin")]})
LC = {"members": {"alice": {"state": "active", "suspend_state": "active", "delete_after": None, "days_left": None, "due": False, "archive": None, "last_error": None},
                  "bob": {"state": "suspended", "suspend_state": "suspended", "delete_after": None, "days_left": None, "due": False, "archive": None, "last_error": XSS},
                  "carol": {"state": "pending_delete", "suspend_state": "suspended", "delete_after": "2026-11-30T00:00:00Z", "days_left": 5, "due": False, "archive": ARCH_CAROL, "last_error": None},
                  "dave": {"state": "pending_delete", "suspend_state": "suspended", "delete_after": "2026-11-20T00:00:00Z", "days_left": -3, "due": True, "archive": ARCH_DAVE, "last_error": None},
                  "erin": {"state": "suspended", "suspend_state": "partial", "delete_after": None, "days_left": None, "due": False, "archive": None, "last_error": None}}}
ARCHJSON = {"archives": [{"archive": ARCH_DAVE, "member": "dave", "created": "2026-11-13T00:00:00Z", "bytes": 5242880, "components": ["home", "data", "db-x"], "complete": True, "skipped": ["db: psql 을 쓸 수 없음"]},
                         {"archive": ARCH_CAROL, "member": "carol", "created": "2026-11-23T00:00:00Z", "bytes": 100, "components": [], "complete": False}]}
def flag(n): return os.path.join(CD, n)
ARGV = os.path.join(CD, "argv.log"); STATUS_N = os.path.join(CD, "status.count")
def put(name, text): open(os.path.join(CD, name), "w", encoding="utf-8").write(text)
put("lc.json", json.dumps(LC)); put("arch.json", json.dumps(ARCHJSON))
def touch(): os.utime(LCT, (time.time() + 1, time.time() + 1))      # 도구 파일 지문이 바뀌어 member.lifecycle 캐시가 버려진다
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
HOLD = f'while [ -e {flag("hold")} ]; do sleep 0.1; done\nif [ -e {flag("fail")} ]; then echo "실패: 가짜 오류"; exit 1; fi'
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
LCT = tool("tst-member-lifecycle", f'''if [ "$1" = status ]; then echo run >> {STATUS_N}; [ -e {flag("lcbad")} ] && {{ echo 'not json'; exit 0; }}; cat {CD}/lc.json; exit 0; fi
echo "lc $*" >> {ARGV}
echo "시작 $*"; {HOLD}
echo "완료"''')
SUS = tool("tst-member-suspend", f'''echo "sus $*" >> {ARGV}
while [ $# -gt 0 ]; do [ "$1" = --reason-file ] && {{ cat "$2" > {CD}/reason.seen; echo "$2" > {CD}/reason.path; }}; shift; done
echo "정지 진행"; {HOLD}
echo "완료"''')
ARC = tool("tst-member-archive", f'''if [ "$1" = list ]; then [ -e {flag("archbad")} ] && {{ echo '{{"archives":[{{"archive":"x"}}]}}'; exit 0; }}; cat {CD}/arch.json; exit 0; fi
echo "arc $*" >> {ARGV}
echo "검증 $*"; {HOLD}
echo "성공: 검증 통과"''')
def calls():
    try: return open(ARGV, encoding="utf-8").read().splitlines()
    except OSError: return []
def nstatus():
    try: return len(open(STATUS_N).read().split())
    except OSError: return 0

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--member-suspend", SUS, "--member-archive", ARC, "--member-lifecycle", LCT, "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hout, herr = open(os.path.join(TMP, "hout"), "w"), open(os.path.join(TMP, "herr"), "w")
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=hout, stderr=herr, stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, a=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(20); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
    while b"\n" not in buf:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close(); return json.loads(buf)
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())})["result"]["sid"]
def su(sid): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())})
def wait_job(sid, jid, secs=15):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = req("job.status", sid, {"job": jid})
        if r.get("ok") and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
def hold(on):
    if on: open(flag("hold"), "w").close()
    elif os.path.exists(flag("hold")): os.remove(flag("hold"))

NEW = ("member.suspend", "member.resume", "member.delete.request", "member.delete.cancel", "member.delete.final", "archive.verify", "archive.list", "member.lifecycle")
OKARGS = {"member.suspend": {"id": "alice"}, "member.resume": {"id": "bob"}, "member.delete.request": {"id": "alice"}, "member.delete.cancel": {"id": "carol"},
          "member.delete.final": {"id": "dave", "archive": ARCH_DAVE, "confirm": "dave"}, "archive.verify": {"archive": ARCH_DAVE}, "archive.list": {}, "member.lifecycle": {}}
# ① 세션 없이 거부·도구 0
chk("① 세션 없이 새 op 8개 모두 no_session", all(err(req(o, None, OKARGS[o])) == "no_session" and err(req(o, "A" * 43, OKARGS[o])) == "no_session" for o in NEW))
chk("① 도구는 하나도 실행되지 않음(변경 0·status 0)", not calls() and nstatus() == 0)
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② 설계서 §E 의 step-up 열
chk("② step-up: 정지·검증·목록 아니오 / 재개·삭제 요청·취소·최종 예", not any(M.OPS[o].stepup for o in ("member.suspend", "archive.verify", "archive.list", "member.lifecycle"))
    and all(M.OPS[o].stepup for o in ("member.resume", "member.delete.request", "member.delete.cancel", "member.delete.final")) and not any(M.OPS[o].heavy for o in NEW))
# ③ step-up 없이 거부 — 도구 호출 0
rs = [req(o, sid, OKARGS[o]) for o in ("member.resume", "member.delete.request", "member.delete.cancel", "member.delete.final")]
chk("③ step-up 없이 재개·삭제 요청·취소·최종 → stepup_required", all(err(r) == "stepup_required" for r in rs))
chk("③ 도구(변경) 호출 0건", not calls())
# ④ ID 검증·주입
bad = ["ghost", "alice;id", "alice\n", "../x", "a", "x" * 40, "", "ALICE", "alice ", "al$(id)", "--help", "alice\x00", "alice&&id", "-alice", "ａlice", "alice|x"]
for o in ("member.suspend", "member.resume", "member.delete.request", "member.delete.cancel", "member.delete.final"):
    su(sid)
    rr = [req(o, sid, dict(OKARGS[o], id=i, **({"confirm": i} if o.endswith("final") else {}))) for i in bad]
    chk("④ %s: 없는 회원·주입 ID 전부 거부" % o, all(err(r) in ("no_member", "bad_id", "bad_request") for r in rr))
chk("④ 형식 맞는 없는 회원은 no_member", err(req("member.suspend", sid, {"id": "ghost"})) == "no_member")
chk("④ 거부된 요청으로 도구 실행 0", not calls())
chk("④ 인자 누락·추가 키·타입·확인 인자 오류는 bad_request", err(req("member.suspend", sid, {})) == "bad_request" and err(req("member.suspend", sid, {"id": "alice", "x": "1"})) == "bad_request"
    and err(req("member.suspend", sid, {"id": 5})) == "bad_request" and err(req("member.delete.final", sid, {"id": "dave"})) == "bad_request" and err(req("member.resume", sid, {"id": "bob", "reason": "x"})) == "bad_request"
    and err(req("archive.verify", sid, {})) == "bad_request" and err(req("archive.list", sid, {"x": "1"})) == "bad_request")
# ⑤ 최종 삭제: confirm·ARCH·소유·상태. 거부된 시도는 step-up 코드를 소비하지 않는다
su(sid)
F_ = lambda **k: req("member.delete.final", sid, dict({"id": "dave", "archive": ARCH_DAVE, "confirm": "dave"}, **k))
chk("⑤ confirm 불일치(다른 ID·대문자·공백·빈 값) 거부", all(err(F_(confirm=c)) in ("confirm_mismatch", "bad_request") for c in ("carol", "DAVE", "dave ", "", "dav")) and err(F_(confirm="carol")) == "confirm_mismatch")
badarch = ["../x", "dave-2026", "DAVE-20261101-000000", ARCH_DAVE + ";id", ARCH_DAVE + "\n", "dave-20261101-000000/x", "-dave-20261101-000000", "", "a" * 40 + "-20261101-000000", "dave-20261101-00000"]
chk("⑤ ARCH 정규식 밖 거부(bad_request)", all(err(F_(archive=a)) == "bad_request" for a in badarch))
chk("⑤ 다른 회원의 아카이브는 arch_mismatch", err(F_(archive=ARCH_CAROL)) == "arch_mismatch")
chk("⑤ 기한 전(carol)·활성(alice)·정지(bob) 회원은 wrong_state", err(req("member.delete.final", sid, {"id": "carol", "archive": ARCH_CAROL, "confirm": "carol"})) == "wrong_state"
    and err(req("member.delete.final", sid, {"id": "alice", "archive": A("alice", 1), "confirm": "alice"})) == "wrong_state" and err(req("member.delete.final", sid, {"id": "bob", "archive": A("bob", 1), "confirm": "bob"})) == "wrong_state")
chk("⑤ 거부들로 도구 실행 0·step-up 은 아직 남아 있음", not calls() and req("session.check", sid)["result"]["stepup_remaining"] > 0)
# ⑥ 상태 게이트
su(sid)
chk("⑥ 삭제 요청: 삭제 예정(carol)은 wrong_state, 취소: 활성(alice)은 wrong_state, 재개·정지: 삭제 예정(carol)은 wrong_state",
    err(req("member.delete.request", sid, {"id": "carol"})) == "wrong_state" and err(req("member.delete.cancel", sid, {"id": "alice"})) == "wrong_state"
    and err(req("member.resume", sid, {"id": "carol"})) == "wrong_state" and err(req("member.suspend", sid, {"id": "carol"})) == "wrong_state")
os.rename(LCT, LCT + ".off")
chk("⑥ 수명주기 도구가 없으면 삭제 요청·취소·최종은 닫힘(tool_missing)", err(req("member.delete.request", sid, {"id": "alice"})) == "tool_missing" and err(req("member.delete.cancel", sid, {"id": "carol"})) == "tool_missing")
r = req("member.suspend", sid, {"id": "alice"}); chk("⑥ 도구가 없어도 정지는 동작(soft)", r["ok"]); wait_job(sid, r["result"]["job"]); os.rename(LCT + ".off", LCT)
chk("⑥ 거부된 것들은 변경 도구 미실행(정지 1건만)", calls() == ["sus suspend alice"])
os.remove(ARGV)
# ⑦ 실제 실행: 인자·사유 파일·step-up 소비
r = req("member.suspend", sid, {"id": "alice", "reason": REASON}); chk("⑦ 정지(사유 포함) job 시작", r["ok"] and set(r["result"]) == {"job", "queued"}); st = wait_job(sid, r["result"]["job"])
c = calls()[-1]
chk("⑦ 정지: 인자는 suspend alice --reason-file <경로> 뿐·명령줄에 사유 0건", re.fullmatch(r"sus suspend alice --reason-file /\S+/reason-\S+/reason", c) is not None and "휴가" not in c and "Rz7q" not in c)
chk("⑦ 사유는 파일로만 전달되고 끝나면 지워짐", open(flag("reason.seen"), encoding="utf-8").read() == REASON and not os.path.exists(open(flag("reason.path")).read().strip()) and st["state"] == "done" and "완료" in st["log"])
chk("⑦ job.status 에 op·member", st["op"] == "member.suspend" and st["member"] == "alice" and st["kind"] == "suspend")
for bad_r in ("x" * 201, "a\nb", "a\x07b", "a\x7fb", "a\x85b"): 
    if err(req("member.suspend", sid, {"id": "alice", "reason": bad_r})) != "bad_request": chk("⑦ 사유 검증 %r" % bad_r, False)
chk("⑦ 사유 200자·빈 값은 허용", req("member.suspend", sid, {"id": "alice", "reason": ""})["ok"] and wait_job(sid, req("member.suspend", sid, {"id": "alice", "reason": "x" * 200})["result"]["job"]))
r = req("member.suspend", sid, {"id": "alice"}); wait_job(sid, r["result"]["job"]); chk("⑦ 사유 없으면 --reason-file 없음", calls()[-1] == "sus suspend alice")
os.remove(ARGV)
def run_ok(op, a_, expect):
    s_ = su(sid); r = req(op, sid, a_); res = wait_job(sid, r["result"]["job"]) if r.get("ok") else None
    chk("⑦ %s 실행·인자 %s" % (op, expect), s_["ok"] and r.get("ok") and res and res["state"] == "done" and calls()[-1] == expect)
    return r
run_ok("member.resume", {"id": "bob"}, "sus resume bob")
run_ok("member.delete.request", {"id": "alice"}, "lc request-delete alice")
run_ok("member.delete.cancel", {"id": "carol"}, "lc cancel carol")
run_ok("member.delete.final", {"id": "dave", "archive": ARCH_DAVE, "confirm": "dave"}, f"lc final-delete dave --archive {ARCH_DAVE} --confirm dave")
chk("⑦ step-up 은 op 하나에 소비(바로 다음 재개는 stepup_required)", err(req("member.resume", sid, {"id": "bob"})) == "stepup_required")
r = req("archive.verify", sid, {"archive": ARCH_DAVE}); res = wait_job(sid, r["result"]["job"])
chk("⑦ archive.verify: step-up 없이 job·인자 verify ARCH·op/member", r["ok"] and res["state"] == "done" and calls()[-1] == "arc verify " + ARCH_DAVE and res["op"] == "archive.verify" and res["member"] == "dave")
chk("⑦ ARCH 정규식 밖 verify 거부", all(err(req("archive.verify", sid, {"archive": a})) == "bad_request" for a in badarch))
# 도구 실패 → job failed
open(flag("fail"), "w").close(); su(sid); r = req("member.delete.request", sid, {"id": "alice"}); res = wait_job(sid, r["result"]["job"])
chk("⑦ 도구 실패 → job failed(why=exit)·로그에 오류", res["state"] == "failed" and res["why"] == "exit" and "가짜 오류" in res["log"]); os.remove(flag("fail"))
# ⑧ archive.list·member.lifecycle
r = req("archive.list", sid, {}); rows = r["result"]["archives"] if r["ok"] else []
chk("⑧ archive.list: 정리된 행(skipped 포함)", r["ok"] and len(rows) == 2 and rows[0]["archive"] == ARCH_DAVE and rows[0]["skipped"] == ["db: psql 을 쓸 수 없음"] and rows[1]["complete"] is False and rows[1]["skipped"] == [])
open(flag("archbad"), "w").close(); chk("⑧ archive.list 형식 오류 → tool_failed", err(req("archive.list", sid, {})) == "tool_failed"); os.remove(flag("archbad"))
n0 = nstatus(); r1 = req("member.lifecycle", sid, {}); r2 = req("member.lifecycle", sid, {}); lc = r1["result"]["members"]
chk("⑧ lifecycle: 필드·due·캐시(60초, 도구 1회)", r1["ok"] and lc["dave"]["due"] is True and lc["carol"]["due"] is False and lc["carol"]["days_left"] == 5 and lc["erin"]["suspend_state"] == "partial" and nstatus() - n0 == 1 and r2["result"] == r1["result"])
bad_lc = {"members": {"alice": {"state": "weird", "suspend_state": "x", "delete_after": "<b>", "days_left": "5", "due": "true", "archive": "../x", "last_error": "DB_PASSWORD=" + "pw-Qx" + "7Lm2"}, "Bad;id": {"state": "active"}, "bob": "x"}}
put("lc.json", json.dumps(bad_lc)); touch(); su(sid); n0 = nstatus(); time.sleep(0.01)
lc = req("member.lifecycle", sid, {}); lc = lc["result"]["members"] if lc["ok"] else {}
chk("⑧ lifecycle: 모르는 값은 unknown/None·due 는 True 만·잘못된 ID 버림·비밀 마스킹", set(lc) == {"alice"} and lc["alice"]["state"] == "unknown" and lc["alice"]["suspend_state"] is None and lc["alice"]["delete_after"] is None
    and lc["alice"]["days_left"] is None and lc["alice"]["due"] is False and lc["alice"]["archive"] is None and "pw-Qx" + "7Lm2" not in json.dumps(lc))
chk("⑧ 상태가 unknown 이면 삭제 요청·최종은 wrong_state(닫힘)", err(req("member.delete.request", sid, {"id": "alice"})) == "wrong_state")
put("lc.json", json.dumps([dict(v, id=k) for k, v in LC["members"].items()])); chk("⑧ 목록 모양 출력도 정규화(캐시는 도구 파일 변경이 없어 최대 60초 전 값일 수 있어 fresh 경로로 확인)", err(req("member.delete.cancel", sid, {"id": "alice"})) == "wrong_state"
    and err(req("member.delete.final", sid, {"id": "carol", "archive": ARCH_CAROL, "confirm": "carol"})) == "wrong_state")
put("lc.json", json.dumps(LC)); open(flag("lcbad"), "w").close(); chk("⑧ lifecycle 도구가 JSON 이 아니면 tool_failed·닫힘", err(req("member.delete.request", sid, {"id": "alice"})) == "tool_failed"); os.remove(flag("lcbad"))
# ⑨ job 동시성: 동시 1·대기 1·셋째 busy(코드 미소비)·정비 락
os.remove(ARGV) if os.path.exists(ARGV) else None
hold(True); j1 = req("member.suspend", sid, {"id": "alice"}); time.sleep(0.3)
su(sid); j2 = req("member.resume", sid, {"id": "bob"}); j3 = req("member.suspend", sid, {"id": "alice"})
chk("⑨ 동시 1·대기 1(첫째 running·둘째 queued)", j1["result"]["queued"] is False and j2["result"]["queued"] is True and req("job.status", sid, {"job": j2["result"]["job"]})["result"]["state"] == "queued")
su(sid); j4 = req("member.resume", sid, {"id": "bob"})
chk("⑨ 셋째는 busy(queue)·코드는 소비되지 않음", err(j3) == "busy" and err(j4) == "busy" and j4.get("why") == "queue" and req("session.check", sid)["result"]["stepup_remaining"] > 0)
hold(False); wait_job(sid, j2["result"]["job"]); j5 = req("member.resume", sid, {"id": "bob"})
chk("⑨ 끝난 뒤 같은 코드로 재시도 성공", j5["ok"]); wait_job(sid, j5["result"]["job"])
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX)
su(sid); rm = req("member.delete.request", sid, {"id": "alice"}); rs_ = req("member.suspend", sid, {"id": "alice"})
chk("⑨ 정비 락이 잡혀 있으면 busy(maint)·코드 미소비", err(rm) == "busy" and rm.get("why") == "maint" and err(rs_) == "busy" and req("session.check", sid)["result"]["stepup_remaining"] > 0)
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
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
    s = socket.socket(); s.settimeout(20); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
    buf = b""
    while True:
        try: c = s.recv(65536)
        except OSError: break
        if not c: break
        buf += c
    s.close(); head, _, b = buf.partition(b"\r\n\r\n"); lines = head.decode("latin-1").split("\r\n"); hd, sc = {}, []
    for l in lines[1:]:
        k, _, v = l.partition(":"); (sc.append(v.strip()) if k.lower() == "set-cookie" else hd.__setitem__(k.strip().lower(), v.strip()))
    r = {"status": int(lines[0].split()[1]), "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}; ALL.append(r); return r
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
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc"); c0 = csrf_of(r)
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=c0)
CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"; chk("⑩ 웹 로그인", r["status"] == 303)
os.remove(ARGV) if os.path.exists(ARGV) else None
lst = http("GET", "/members", {"Cookie": CK})
chk("⑩ 목록: 수명주기 열·정지·부분 정지·삭제 예정 D-5·삭제 가능 배지", lst["status"] == 200 and "<th>수명주기</th>" in lst["body"] and "삭제 예정 D-5" in lst["body"] and "삭제 가능</span>" in lst["body"] and "부분 정지" in lst["body"] and ">정지</span>" in lst["body"])
chk("⑩ 목록: 배너 «삭제 가능 1명»·dave 링크·이메일 0건", "삭제 가능 1명" in lst["body"] and 'href="/member/dave"' in lst["body"] and "@" not in lst["body"] and "이메일" not in lst["body"])
def detail(i): return http("GET", "/member/" + i, {"Cookie": CK})
def acts(body): return set(re.findall(r'action="/member/[a-z]+/([a-z-]+)"', body)) & {"suspend", "resume", "delete-request", "delete-cancel", "delete-final", "archive-verify"}
da, db, dc, dd, de = (detail(i) for i in ("alice", "bob", "carol", "dave", "erin"))
chk("⑩ 활성(alice): 정지·삭제 요청만, 코드 칸은 삭제 요청 + 안내 링크 발급·페어링 갱신(M1)에만", acts(da["body"]) == {"suspend", "delete-request"} and da["body"].count('name="code"') == 3 and 'name="reason"' in da["body"])
chk("⑩ 삭제 요청 확인 문구", "정지하고 아카이브를 만든 뒤 7일 유예 기간이 지나면 관리자가 최종 삭제합니다. 그 전에는 취소할 수 있습니다." in da["body"])
chk("⑩ 정지 중(bob): 재개·삭제 요청(정지 버튼 없음)·배지·last_error 이스케이프", acts(db["body"]) == {"resume", "delete-request"} and XSS not in db["body"] and "&lt;script&gt;alert(1)&lt;/script&gt;" in db["body"])
chk("⑩ 부분 정지(erin): 정지 다시 시도·재개 보임", acts(de["body"]) == {"suspend", "resume", "delete-request"} and "정지 다시 시도" in de["body"] and "부분 정지" in de["body"])
chk("⑩ 삭제 예정·기한 전(carol): 삭제 취소만·최종 삭제는 비활성(폼 없음)·D-5", acts(dc["body"]) == {"delete-cancel"} and "최종 삭제(기한 전)" in dc["body"] and "disabled" in dc["body"] and "D-5" in dc["body"])
chk("⑩ 기한 지남(dave): 삭제 취소·최종 삭제·검증 버튼·ID 입력·아카이브 선택", acts(dd["body"]) == {"delete-cancel", "delete-final", "archive-verify"} and 'name="confirm"' in dd["body"] and 'name="archive"' in dd["body"]
    and ARCH_DAVE in dd["body"] and "검증: " in dd["body"] and "<select" in dd["body"])
chk("⑩ 최종 삭제 화면: skipped 경고·아카이브 크기·배너", "db: psql 을 쓸 수 없음" in dd["body"] and "5.0 MB" in dd["body"] and "삭제 가능 1명" in dd["body"] and "불완전" not in dd["body"].split("<h2>최종 삭제</h2>")[0])
chk("⑩ 배너는 상세에도(alice)", "삭제 가능 1명" in da["body"])
chk("⑩ 상세: 인라인 스크립트·핸들러·style 없음", all(not re.search(r"<script(?![^>]*\bsrc=)", d["body"]) and not re.search(r"\son[a-z]+=", d["body"]) and " style=" not in d["body"] for d in (da, db, dc, dd, de)))
t_ = csrf_of(da); n_ = len(calls()); a0 = len(audit_lines())
chk("⑩ GET 으로 동작 불가(405)·CSRF 없음/틀림/Origin 없음 → 403·도구 미실행", http("GET", "/member/bob/resume", {"Cookie": CK})["status"] == 405 and post("/member/bob/resume", CK, csrf="", code=code_now())["status"] == 403
    and post("/member/bob/resume", CK, csrf="x" * 40, code="123456")["status"] == 403 and post("/member/bob/resume", CK, origin=False, csrf=t_, code="123456")["status"] == 403 and post("/member/bob/resume", "", csrf=t_, code="123456")["h"].get("location") == "/login" and len(calls()) == n_)
# 코드가 틀리면 op 호출 0
su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
chk("⑩ 코드 형식 오류(비어 있음·5자리·문자) → 400·도우미 호출 없이 폼으로", all(post("/member/bob/resume", CK, csrf=t_, code=c_)["status"] == 400 for c_ in ("", "12345", "abcdef", "1234567")) and len(calls()) == n_)
r = post("/member/bob/resume", CK, csrf=t_, code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6))
chk("⑩ 코드가 틀리면 401·오류 표시·재개 도구 호출 0·상세 폼으로", r["status"] == 401 and "코드가 틀렸습니다" in r["body"] and 'action="/member/bob/resume"' in r["body"] and len(calls()) == n_
    and not any(l.get("op") == "member.resume" for l in audit_lines()[a0:]))
# 삭제 요청: 올바른 코드 → job 화면
r = post("/member/alice/delete-request", CK, csrf=t_, code=code_now()); loc = r["h"].get("location", "")
chk("⑩ 삭제 요청 → /jobs/<id> 로 이동", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None)
jid = loc.rsplit("/", 1)[1]; wait_job(sid, jid); pg = http("GET", loc, {"Cookie": CK})
chk("⑩ job 화면: 터미널 로그·완료·상세로 돌아가는 링크", pg["status"] == 200 and "삭제 요청 완료" in pg["body"] and 'class="term"' in pg["body"] and "request-delete alice" in pg["body"] and 'href="/member/alice"' in pg["body"] and calls()[-1] == "lc request-delete alice")
hold(True); r = post("/member/bob/resume", CK, csrf=csrf_of(db), code=code_now()); loc = r["h"].get("location", ""); time.sleep(0.4)
pg = http("GET", loc, {"Cookie": CK}); chk("⑩ 진행 중 화면: 자동 갱신 표식·진행 중", r["status"] == 303 and "재개 진행 중" in pg["body"] and 'data-job="/jobs/' in pg["body"]); hold(False); wait_job(sid, loc.rsplit("/", 1)[1])
r = post("/member/carol/delete-cancel", CK, csrf=csrf_of(dc), code=code_now()); wait_job(sid, r["h"]["location"].rsplit("/", 1)[1]); chk("⑩ 삭제 취소 실행", r["status"] == 303 and calls()[-1] == "lc cancel carol")
# 정지: 사유 XSS·길이
tv = csrf_of(da); r = post("/member/alice/suspend", CK, csrf=tv, reason=REASON); wait_job(sid, r["h"]["location"].rsplit("/", 1)[1]); c = calls()[-1]
chk("⑩ 정지(코드 없음)·사유는 파일로만(명령줄 0)·응답에 사유 0건", r["status"] == 303 and "휴가" not in c and open(flag("reason.seen"), encoding="utf-8").read() == REASON and REASON not in r["body"])
r = post("/member/alice/suspend", CK, csrf=tv, reason="x" * 201); chk("⑩ 사유 201자 → 400·도구 미실행", r["status"] == 400 and calls()[-1] == c)
r = post("/member/alice/suspend", CK, csrf=tv, reason="a\nb"); chk("⑩ 사유에 줄바꿈 → 400", r["status"] == 400 and calls()[-1] == c)
r = post("/member/alice/suspend", CK, csrf=tv, reason=XSS + "<img src=x onerror=1>"); wait_job(sid, r["h"]["location"].rsplit("/", 1)[1])
chk("⑩ XSS 사유는 어떤 응답에도 되돌아오지 않음", not any("<img src=x" in x["body"] or "alert(1)</script>" in x["body"].replace(XSS, "") for x in ALL if "/member/alice" in str(x["h"])) and r["status"] == 303)
# 최종 삭제: 확인 ID·아카이브 검사(코드 미소비)
td = csrf_of(dd); n_ = len(calls()); s0 = su_n(); calls_before = nstatus()
chk("⑩ 최종 삭제: ID 입력 불일치 → 400·step-up 호출 없음·도구 0", post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="carol")["status"] == 400
    and post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="")["status"] == 400 and len(calls()) == n_ and su_n() == s0)
chk("⑩ 최종 삭제: 다른 회원 아카이브·형식 밖 → 400·step-up 호출 없음", post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_CAROL, confirm="dave")["status"] == 400
    and post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive="../x", confirm="dave")["status"] == 400 and len(calls()) == n_ and su_n() == s0)
r = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave"); loc = r["h"].get("location", "")
chk("⑩ 최종 삭제 정상 → job", r["status"] == 303 and loc.startswith("/jobs/")); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 최종 삭제 완료 화면: 회원 상세 링크 없음(목록만)", "최종 삭제 완료" in pg["body"] and 'href="/member/dave"' not in pg["body"] and 'href="/members"' in pg["body"] and calls()[-1] == f"lc final-delete dave --archive {ARCH_DAVE} --confirm dave")
r = post("/member/dave/archive-verify", CK, csrf=td, archive=ARCH_DAVE); wait_job(sid, r["h"]["location"].rsplit("/", 1)[1]); pg = http("GET", r["h"]["location"], {"Cookie": CK})
chk("⑩ 아카이브 검증: 코드 없이 job·결과 로그 표시", r["status"] == 303 and "아카이브 검증 완료" in pg["body"] and "검증 통과" in pg["body"])
# 기한 전·잘못된 상태를 웹이 강제로 보내도 도우미가 거부
r = post("/member/carol/delete-final", CK, csrf=csrf_of(dc), code=code_now(), archive=ARCH_CAROL, confirm="carol")
chk("⑩ 기한 전 회원에게 억지로 보낸 최종 삭제 → 409 wrong_state·도구 0", r["status"] == 409 and "현재 상태" in r["body"] and calls()[-1].startswith("arc verify"))
r = post("/member/ghost/resume", CK, csrf=t_, code=code_now()); chk("⑩ 없는 회원 → 404", r["status"] == 404)
# 도구 실패 job 화면
open(flag("fail"), "w").close(); r = post("/member/alice/delete-request", CK, csrf=t_, code=code_now()); jid = r["h"]["location"].rsplit("/", 1)[1]; wait_job(sid, jid); pg = http("GET", r["h"]["location"], {"Cookie": CK}); os.remove(flag("fail"))
chk("⑩ 실패 job 화면: 실패 안내·로그·상세 링크", "삭제 요청 실패" in pg["body"] and "가짜 오류" in pg["body"] and 'href="/member/alice"' in pg["body"])
# 수명주기 도구가 안 읽히면 삭제 버튼 숨김
open(flag("lcbad"), "w").close(); time.sleep(0.01); put("lc.json", json.dumps(LC)); os.utime(LCT, None)
os.rename(LCT, LCT + ".off"); d_ = detail("alice")
chk("⑩ 수명주기 도구 없음: 정지·삭제 버튼 숨김·안내", d_["status"] == 200 and not acts(d_["body"]) and "수명주기 정보를 읽지 못해" in d_["body"] and http("GET", "/members", {"Cookie": CK})["status"] == 200)
os.rename(LCT + ".off", LCT); os.remove(flag("lcbad"))

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (hout.name, herr.name, wout.name, werr.name)) + open(AUDIT, "rb").read()
chk("⑪ 도우미·웹 로그·감사에 사유·비밀번호 0건", b"Rz7q" not in blob and PW.encode() not in blob and "휴가".encode() not in blob and b"onerror" not in blob)
lines = audit_lines()
chk("⑪ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
st_ = [l for l in lines if l["event"] == "job_start"]
chk("⑪ 감사: job_start 에 op·ID(args)·사유 없음, 최종 삭제는 ARCH·purge_vault 도 기록", any(l["op"] == "member.suspend" and l["args"] == {"id": "alice"} for l in st_)
    and any(l["op"] == "member.delete.final" and l["args"] == {"id": "dave", "archive": ARCH_DAVE, "purge_vault": "0"} for l in st_) and any(l["op"] == "archive.verify" and l["args"] == {"archive": ARCH_DAVE} for l in st_)
    and any(l["op"] == "member.delete.request" for l in st_) and any(l["op"] == "member.resume" for l in st_) and any(l["op"] == "member.delete.cancel" for l in st_))
chk("⑪ 감사: job_end 결과(ok/fail)·거부 사유 기록", any(l["event"] == "job_end" and l["result"] == "ok" and l["op"] == "member.delete.final" for l in lines) and any(l["event"] == "job_end" and l["result"] == "fail" and l["op"] == "member.delete.request" for l in lines)
    and any(l["event"] == "op" and l["result"] == "fail" and l["reason"] == "confirm_mismatch" for l in lines) and any(l["event"] == "op" and l["result"] == "fail" and l["reason"] == "wrong_state" for l in lines))
hits = []
for dp, _, fs in os.walk(TMP):
    for f in fs:
        fp = os.path.join(dp, f)
        if f.startswith("tst-member-") or f in ("argv.log", "reason.seen"): continue      # 가짜 도구 소스·가짜 도구가 받은 사유 파일 기록은 제외
        try: d = open(fp, "rb").read()
        except OSError: continue
        if b"Rz7q" in d: hits.append(fp)
chk("⑪ 디스크에 사유 0건(임시 파일은 job 이 끝나며 지워짐): %s" % hits, not hits)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
