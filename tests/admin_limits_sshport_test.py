#!/usr/bin/env python3
"""자원 한도(limits.*)·SSH 포트(sshport.*) helper op + 웹 화면 시험(번들 3). 실행: python3 -I kit/tests/admin_limits_sshport_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-limits·ssh-port(계약대로 종료 코드·JSON 을 흉내 냄)·member-list 를 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. PAM 은 가짜 모듈."""
import sys; sys.dont_write_bytecode = True
import importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
HELPER_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-helper"); WEB_SRC = os.path.join(SRC, "sbin/@@PFX@@-admin-web"); LIB_SRC = os.path.join(SRC, "libexec/@@PFX@@-admin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-lim-"); os.chmod(TMP, 0o755)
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
LISTJSON = json.dumps({"members": [
    {"id": i, "email": i + "@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "limits": None, "suspended": i == "bob"}
    for i in ("alice", "bob")]})
def flag(n): return os.path.join(CD, n)
ARGV, ALLV = os.path.join(CD, "argv.log"), os.path.join(CD, "all.log")
def put(name, text): open(os.path.join(CD, name), "w", encoding="utf-8").write(text)
GB = 2**30
def limdoc(i, running=True, usage=int(1.5 * GB)):
    return json.dumps({"id": i, "file": {"memory": "8g", "swap": "8g"}, "default": {"memory": "4g", "swap": "4g", "cpus": "2"}, "effective_file_or_default": {"memory": "8g", "swap": "8g", "cpus": "2"},
                       "container": {"state": "running", "memory_bytes": 8 * GB, "swap_bytes": 8 * GB, "cpus": 2.0} if running else None,
                       "usage": {"memory_bytes": usage} if running else None, "host": {"memory_bytes": 32 * GB, "cpus": 16}})
put("lim-alice.json", limdoc("alice")); put("lim-bob.json", limdoc("bob", False))
def sshst(pending=None, notes=(), streams=("0.0.0.0:22",), fw="active"):
    return json.dumps({"listening_ports": [22], "sshd_ports": [22], "socket_activation": True, "listen_streams": list(streams), "site_env_ssh_port": 22, "firewall": fw, "pending": pending,
                       "consistent": not notes, "notes": list(notes)}, ensure_ascii=False)
put("ssh-status.json", sshst())
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
LIM = tool("tst-member-limits", f'''echo "$*" >> {ALLV}
case "$1" in
get) [ -e {flag("getbad")} ] && {{ echo 'not json'; exit 0; }}; cat {CD}/lim-$2.json; exit 0;;
set|reset) echo "lim $*" >> {ARGV}
  [ -e {flag("fail")} ] && {{ echo "실패: 가짜 오류"; exit 1; }}
  [ -e {flag("rej")} ] && {{ echo "실패: 가짜 거부 {XSS}" >&2; exit 2; }}
  if [ "$1" = set ] && [ -e {flag("usage")} ]; then case " $* " in *" --allow-below-usage "*) ;; *) case " $* " in *" --memory "*) echo "실패: 새 메모리 한도가 현재 사용량보다 낮습니다" >&2; exit 3;; esac;; esac; fi
  echo "완료: 가짜 $*"; exit 0;;
esac
exit 2''')
SSH = tool("tst-ssh-port", f'''echo "$*" >> {ALLV}
case "$1" in
status) [ -e {flag("sbad")} ] && {{ echo 'not json'; exit 0; }}; cat {CD}/ssh-status.json; exit 0;;
plan) FW=$(cat {CD}/fw 2>/dev/null || echo active)
  if [ -e {flag("planrej")} ]; then printf '{{"ok":false,"port":%s,"old_port":22,"socket_activation":true,"firewall":"%s","actions":[],"errors":["포트 %s 는 이미 다른 서비스가 쓰고 있습니다 {XSS}"]}}\\n' "$2" "$FW" "$2"; exit 2; fi
  printf '{{"ok":true,"port":%s,"old_port":22,"socket_activation":true,"firewall":"%s","actions":["ssh.socket 드롭인을 옛·새 포트 둘 다로","방화벽 <b>규칙</b> 교체"],"errors":[]}}\\n' "$2" "$FW"; exit 0;;
apply|confirm|rollback) echo "ssh $*" >> {ARGV}
  [ -e {flag("fail")} ] && {{ echo "실패: 가짜 적용 오류"; exit 1; }}
  [ -e {flag("rej")} ] && {{ echo "거부: 가짜" >&2; exit 2; }}
  echo "처리했습니다: $*"; exit 0;;
esac
exit 2''')
def calls():
    try: return open(ARGV, encoding="utf-8").read().splitlines()
    except OSError: return []
def allv():
    try: return open(ALLV, encoding="utf-8").read().splitlines()
    except OSError: return []

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--member-limits", LIM, "--ssh-port", SSH, "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hout, herr = open(os.path.join(TMP, "hout"), "w"), open(os.path.join(TMP, "herr"), "w")
hp = subprocess.Popen([sys.executable, "-I", HELPER] + args, stdout=hout, stderr=herr, stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, a=None, via="local"):
    o = {"op": op, "src_ip": "10.0.0.5", "via": via}
    if sid is not None: o["sid"] = sid
    if a is not None: o["args"] = a
    s = socket.socket(socket.AF_UNIX); s.settimeout(30); s.connect(SOCK); s.sendall(json.dumps(o).encode() + b"\n"); buf = b""
    while b"\n" not in buf:
        c = s.recv(65536)
        if not c: break
        buf += c
    s.close(); return json.loads(buf)
def err(r): return r.get("error")
def reset_step(): d = C.load_totp_file(TOTP_FILE); C.dump_totp_file(TOTP_FILE, d["secret"], d["recovery"], 0)
def login(): reset_step(); return req("login", None, {"user": "admin1", "password": PW, "code": C.totp_code(SECRET, time.time())})["result"]["sid"]
def su(sid): reset_step(); return req("stepup", sid, {"code": C.totp_code(SECRET, time.time())})
def left(sid): return req("session.check", sid)["result"]["stepup_remaining"]

LIMOPS = {"limits.get": {"id": "alice"}, "limits.set": {"id": "alice", "memory": "8g"}, "limits.set.below": {"id": "alice", "memory": "1g"}, "limits.reset": {"id": "alice"}}
SSHOPS = {"sshport.status": {}, "sshport.plan": {"port": "2222"}, "sshport.apply": {"port": "2222"}, "sshport.confirm": {}, "sshport.rollback": {}}
# ① 세션 없이 거부·도구 호출 0
chk("① 세션 없이 새 op 9개 모두 no_session", all(err(req(o, None, a)) == "no_session" and err(req(o, "A" * 43, a)) == "no_session" for o, a in list(LIMOPS.items()) + list(SSHOPS.items())))
chk("① 도구는 하나도 실행되지 않음(읽기 포함 0건)", not allv())
sid = login()
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
# ② 표: step-up·heavy
chk("② step-up: limits.set·reset·get·sshport.status/plan/rollback 아니오 / limits.set.below·sshport.apply·confirm 예",
    not any(M.OPS[o].stepup for o in ("limits.get", "limits.set", "limits.reset", "sshport.status", "sshport.plan", "sshport.rollback")) and all(M.OPS[o].stepup for o in ("limits.set.below", "sshport.apply", "sshport.confirm")))
chk("② sshport.apply·confirm·rollback 은 heavy(동시 1), 한도 op 는 아님", all(M.OPS[o].heavy for o in ("sshport.apply", "sshport.confirm", "sshport.rollback")) and not any(M.OPS[o].heavy for o in LIMOPS))
# ③ limits.get
r = req("limits.get", sid, {"id": "alice"}); L = r["result"]["limits"] if r["ok"] else {}
chk("③ limits.get: 정리된 값·사용량·호스트", r["ok"] and L["effective"] == {"memory": "8g", "swap": "8g", "cpus": "2"} and L["file"] == {"memory": "8g", "swap": "8g"} and L["usage_bytes"] == int(1.5 * GB)
    and L["container"]["state"] == "running" and L["host"] == {"memory_bytes": 32 * GB, "cpus": 16} and allv()[-1] == "get alice --json")
r = req("limits.get", sid, {"id": "bob"}); chk("③ 컨테이너 없음(정지 회원)도 허용 — container·usage 는 null", r["ok"] and r["result"]["limits"]["container"] is None and r["result"]["limits"]["usage_bytes"] is None)
n0 = len(allv()); bad_ids = ["ghost", "alice;id", "alice\n", "../x", "a", "x" * 40, "", "ALICE", "al$(id)", "--help", "alice\x00", "-alice"]
chk("③ 없는 회원·주입 ID 거부 — 도구 호출 0", all(err(req("limits.get", sid, {"id": i})) in ("no_member", "bad_id", "bad_request") for i in bad_ids) and len(allv()) == n0)
open(flag("getbad"), "w").close(); chk("③ get 출력이 JSON 이 아니면 tool_failed", err(req("limits.get", sid, {"id": "alice"})) == "tool_failed")
os.remove(flag("getbad"))
put("lim-alice.json", json.dumps({"id": "bob"})); chk("③ 다른 회원 문서·형식 오류는 tool_failed", err(req("limits.get", sid, {"id": "alice"})) == "tool_failed"); put("lim-alice.json", limdoc("alice"))
os.rename(LIM, LIM + ".off"); chk("③ 도구가 없으면 tool_missing", err(req("limits.get", sid, {"id": "alice"})) == "tool_missing" and err(req("limits.set", sid, {"id": "alice", "memory": "1g"})) == "tool_missing"); os.rename(LIM + ".off", LIM)
# ④ limits.set 인자 검증
badv = ["0g", "8", "8G", "8gb", "g", "-8g", "8g;id", "8g\n", "8 g", " 8g", "123456g", "08g", "$(id)", "8g\x00", "", "../x"]
chk("④ memory/swap 정규식 밖·주입 거부(bad_request)", all(err(req("limits.set", sid, {"id": "alice", k: v})) == "bad_request" for k in ("memory", "swap") for v in badv))
badc = ["0.123", "abc", "1e3", "-1", "1,5", "1000", "1.", ".5", "2;id", "2\n", "", "$(id)"]
chk("④ cpus 정규식 밖·주입 거부", all(err(req("limits.set", sid, {"id": "alice", "cpus": v})) == "bad_request" for v in badc))
chk("④ 값 없음·추가 키·타입 오류는 bad_request", err(req("limits.set", sid, {"id": "alice"})) == "bad_request" and err(req("limits.set", sid, {"id": "alice", "memory": "1g", "x": "1"})) == "bad_request"
    and err(req("limits.set", sid, {"id": "alice", "memory": 8})) == "bad_request" and err(req("limits.set", sid, {"memory": "1g"})) == "bad_request" and err(req("limits.reset", sid, {"id": "alice", "memory": "1g"})) == "bad_request")
chk("④ 거부된 요청으로 변경 도구 실행 0", not calls())
# ⑤ 사용량을 안 건드리는 변경: step-up 없이 통과, 정지 회원도 허용
r = req("limits.set", sid, {"id": "alice", "memory": "8g", "cpus": "4"})
chk("⑤ limits.set: step-up 없이 통과·고정 argv", r["ok"] and calls() == ["lim set alice --memory 8g --cpus 4"] and "완료" in r["result"]["text"])
r = req("limits.set", sid, {"id": "bob", "swap": "16g"}); chk("⑤ 정지 회원(bob)도 허용", r["ok"] and calls()[-1] == "lim set bob --swap 16g")
r = req("limits.reset", sid, {"id": "alice"}); chk("⑤ limits.reset: step-up 없이·argv reset alice", r["ok"] and calls()[-1] == "lim reset alice")
chk("⑤ 한도 op 는 --allow-below-usage 를 절대 붙이지 않음(set)", all("--allow-below-usage" not in c for c in calls()))
# ⑥ 사용량보다 낮음(rc 3) → below_usage, step-up 비소비
su(sid); open(flag("usage"), "w").close(); n = len(calls())
r = req("limits.set", sid, {"id": "alice", "memory": "1g"})
chk("⑥ rc 3 → below_usage(+detail)·step-up 표식 그대로·--allow-below-usage 없이 1번만 호출", err(r) == "below_usage" and "사용량" in r.get("detail", "") and left(sid) > 0 and calls()[n:] == ["lim set alice --memory 1g"])
r = req("limits.set", sid, {"id": "alice", "cpus": "4"}); chk("⑥ 메모리를 안 건드리면(rc 0) 사용량 검사에 걸리지 않음", r["ok"])
reset_step(); sid_b = login(); n = len(calls())
r = req("limits.set.below", sid_b, {"id": "alice", "memory": "1g"})
chk("⑥ limits.set.below 는 step-up 없이 거부·도구 0", err(r) == "stepup_required" and len(calls()) == n)
bad = req("stepup", sid_b, {"code": "%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)})
chk("⑥ 코드가 틀리면 stepup_failed·도구 0", err(bad) == "stepup_failed" and len(calls()) == n)
su(sid_b); r = req("limits.set.below", sid_b, {"id": "alice", "memory": "1g", "swap": "2g"})
chk("⑥ 코드가 맞으면 --allow-below-usage 로 재호출·성공", r["ok"] and calls()[n:] == ["lim set alice --memory 1g --swap 2g --allow-below-usage"])
chk("⑥ step-up 은 op 하나에 소비(바로 다음 set.below 는 stepup_required)", err(req("limits.set.below", sid_b, {"id": "alice", "memory": "1g"})) == "stepup_required")
su(sid_b); chk("⑥ set.below 도 값 없음·없는 회원은 사전 검사에서 거부(코드 미소비)", err(req("limits.set.below", sid_b, {"id": "alice"})) == "bad_request" and err(req("limits.set.below", sid_b, {"id": "ghost", "memory": "1g"})) == "no_member" and left(sid_b) > 0)
os.remove(flag("usage")); sid = sid_b
# ⑦ rc 2·rc 1
open(flag("rej"), "w").close(); r = req("limits.set", sid, {"id": "alice", "memory": "8g"})
chk("⑦ rc 2 → rejected(+detail, 마스킹·상한)", err(r) == "rejected" and "가짜 거부" in r["detail"]); os.remove(flag("rej"))
open(flag("fail"), "w").close(); r = req("limits.reset", sid, {"id": "alice"}); chk("⑦ rc 1 → tool_failed(+detail)", err(r) == "tool_failed" and "가짜 오류" in r["detail"]); os.remove(flag("fail"))
# ⑧ SSH 포트 읽기
r = req("sshport.status", sid, {}); S = r["result"]["status"] if r["ok"] else {}
chk("⑧ status: 정리된 값", r["ok"] and S["listening_ports"] == [22] and S["socket_activation"] is True and S["firewall"] == "active" and S["pending"] is None and S["consistent"] is True and S["site_env_ssh_port"] == 22)
put("ssh-status.json", sshst({"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87}, ["진행 중인 변경이 있습니다(applied)"]))
S = req("sshport.status", sid, {})["result"]["status"]; chk("⑧ status: pending·notes", S["pending"] == {"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87} and S["consistent"] is False and len(S["notes"]) == 1)
put("ssh-status.json", json.dumps({"listening_ports": [0], "sshd_ports": [], "socket_activation": True, "listen_streams": [], "site_env_ssh_port": None, "firewall": "x", "pending": None, "consistent": True, "notes": []}))
chk("⑧ status: 범위 밖 포트는 tool_failed", err(req("sshport.status", sid, {})) == "tool_failed")
put("ssh-status.json", sshst()); open(flag("sbad"), "w").close(); chk("⑧ status: JSON 아님 → tool_failed", err(req("sshport.status", sid, {})) == "tool_failed"); os.remove(flag("sbad"))
r = req("sshport.plan", sid, {"port": "2222"}); pl = r["result"]["plan"] if r["ok"] else {}
chk("⑧ plan(통과): ok·actions·firewall·old_port", r["ok"] and pl["ok"] is True and pl["port"] == 2222 and pl["old_port"] == 22 and pl["firewall"] == "active" and len(pl["actions"]) == 2 and pl["errors"] == [] and allv()[-1] == "plan 2222 --json")
open(flag("planrej"), "w").close(); r = req("sshport.plan", sid, {"port": "2222"}); pl = r["result"]["plan"]
chk("⑧ plan(거부, rc 2): ok False·errors 그대로", r["ok"] and pl["ok"] is False and "이미 다른 서비스" in pl["errors"][0]); os.remove(flag("planrej"))
badp = ["0", "65536", "99999", "22;id", "-1", "022", "", "2222 ", "2222\n", "$(id)", "1e3", "2222\x00", "123456", "６００"]
n0 = len(allv()); chk("⑧ 포트 정규식 밖·주입 거부(bad_request)·도구 0", all(err(req("sshport.plan", sid, {"port": p})) == "bad_request" and err(req("sshport.apply", sid, {"port": p})) == "bad_request" for p in badp) and len(allv()) == n0)
chk("⑧ 포트 경계 1·65535 는 통과", all(req("sshport.plan", sid, {"port": p})["ok"] for p in ("1", "65535", "2222", "10000")))
# ⑨ apply / confirm / rollback
sid = login(); n = len(calls())
put("ssh-status.json", sshst({"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87}))
chk("⑨ confirm 은 step-up 없이 거부·변경 도구 0", err(req("sshport.confirm", sid, {})) == "stepup_required" and len(calls()) == n)
put("ssh-status.json", sshst())
chk("⑨ apply 는 step-up 없이 거부·변경 도구 0", err(req("sshport.apply", sid, {"port": "2222"})) == "stepup_required" and len(calls()) == n)
su(sid); open(flag("planrej"), "w").close(); r = req("sshport.apply", sid, {"port": "2222"})
chk("⑨ apply 사전 plan 거부 → plan_rejected(+errors)·step-up 비소비·도구 0", err(r) == "plan_rejected" and "이미 다른 서비스" in r["errors"][0] and left(sid) > 0 and len(calls()) == n); os.remove(flag("planrej"))
put("ssh-status.json", sshst({"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87}))
chk("⑨ 진행 중인 변경이 있으면 apply 는 wrong_state·비소비", err(req("sshport.apply", sid, {"port": "3333"})) == "wrong_state" and left(sid) > 0 and len(calls()) == n)
put("ssh-status.json", sshst())
chk("⑨ timeout 범위 밖·형식 오류 bad_request", all(err(req("sshport.apply", sid, {"port": "2222", "timeout": t})) == "bad_request" for t in ("29", "901", "1000", "abc", "60;id", "-60", "")) and len(calls()) == n)
r = req("sshport.apply", sid, {"port": "2222", "timeout": "60"})
chk("⑨ apply 성공: 고정 argv·text·step-up 소비", r["ok"] and calls()[n:] == ["ssh apply 2222 --timeout 60"] and "처리했습니다" in r["result"]["text"] and left(sid) == 0)
su(sid); r = req("sshport.apply", sid, {"port": "2222"}); chk("⑨ timeout 생략 시 도구 기본값(argv 에 --timeout 없음)", r["ok"] and calls()[-1] == "ssh apply 2222")
su(sid); n = len(calls())
chk("⑨ 진행 중이 아니면 confirm 은 wrong_state·비소비", err(req("sshport.confirm", sid, {})) == "wrong_state" and left(sid) > 0 and len(calls()) == n)
put("ssh-status.json", sshst({"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87}))
r = req("sshport.confirm", sid, {}); chk("⑨ confirm 성공(진행 중)·argv confirm·소비", r["ok"] and calls()[n:] == ["ssh confirm"] and left(sid) == 0)
put("ssh-status.json", sshst({"phase": "applying", "old_port": 22, "new_port": 2222, "remaining_seconds": 0}))
su(sid); chk("⑨ applying 단계에서는 confirm 거부(wrong_state)", err(req("sshport.confirm", sid, {})) == "wrong_state")
n = len(calls()); r = req("sshport.rollback", sid, {})
chk("⑨ rollback 은 step-up 없이 가능·argv rollback", r["ok"] and calls()[n:] == ["ssh rollback"] and left(sid) > 0)
open(flag("rej"), "w").close(); r = req("sshport.rollback", sid, {}); chk("⑨ rc 2 → rejected(+detail)", err(r) == "rejected" and "가짜" in r["detail"]); os.remove(flag("rej"))
open(flag("fail"), "w").close(); su(sid); put("ssh-status.json", sshst()); r = req("sshport.apply", sid, {"port": "2222"}); chk("⑨ rc 1 → tool_failed(+detail)", err(r) == "tool_failed" and "가짜 적용 오류" in r["detail"]); os.remove(flag("fail"))
put("ssh-status.json", sshst())
chk("⑨ 추가 키·타입 오류 bad_request", err(req("sshport.apply", sid, {"port": 2222})) == "bad_request" and err(req("sshport.confirm", sid, {"x": "1"})) == "bad_request" and err(req("sshport.status", sid, {"x": "1"})) == "bad_request")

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
    s = socket.socket(); s.settimeout(30); s.connect(("127.0.0.1", PORT)); s.sendall((f"{method} {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h) + "\r\n").encode() + body)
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
def web_login(via=None):
    r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc"); c0 = csrf_of(r)
    h = {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST, "Cookie": f"__Host-tstlc={pre}"}
    if via: h["X-Admin-Via"] = via
    r = http("POST", "/login", h, urlencode(dict(user="admin1", password=PW, code=code_now(), csrf=c0)).encode())
    return f"__Host-tstadm={ckval(r, '__Host-tstadm')}", r
CK, r = web_login(); chk("⑩ 웹 로그인", r["status"] == 303)
CKLAN, r = web_login("lan"); chk("⑩ 웹 로그인(lan 경로)", r["status"] == 303)
def detail(i, ck=None): return http("GET", "/member/" + i, {"Cookie": ck or CK})
def sec(body): return body.split("<h2>자원 한도</h2>", 1)[1].split("<h2>", 1)[0] if "<h2>자원 한도</h2>" in body else ""
os.remove(ARGV) if os.path.exists(ARGV) else None
da, db = detail("alice"), detail("bob"); sa = sec(da["body"])
chk("⑩ 상세: 자원 한도 절 — 파일·기본값·컨테이너 실제 값·사용량·호스트 총량(읽기 쉬운 단위)", da["status"] == 200 and "회원별 값(파일)" in sa and "메모리 8g" in sa and "전역 기본값" in sa and "메모리 4g" in sa
    and "8.0 GiB" in sa and "1.5 GiB" in sa and "32.0 GiB" in sa and "CPU 16개" in sa)
chk("⑩ 상세: 변경 폼(메모리·스왑·CPU)·초기화 폼·코드 칸 없음·확인 상자(details)", 'action="/member/alice/limits-set"' in sa and 'action="/member/alice/limits-reset"' in sa and all(f'name="{k}"' in sa for k in ("memory", "swap", "cpus"))
    and 'name="code"' not in sa and sa.count('<details class="act"') == 2 and "현재 사용량보다 낮게" in sa)
chk("⑩ 상세(정지 회원 bob): «컨테이너를 다시 만들 때 적용» 안내·컨테이너 없음·사용량 표시 안 함", "컨테이너를 다시 만들 때 적용" in sec(db["body"]) and "컨테이너 없음" in sec(db["body"]) and "실행 중이 아님" in sec(db["body"]))
chk("⑩ 상세(실행 중 alice): 재생성 안내는 없음", "컨테이너를 다시 만들 때 적용" not in sa)
os.rename(LIM, LIM + ".off"); dn = detail("alice"); os.rename(LIM + ".off", LIM)
chk("⑩ 한도 도구가 없어도 상세는 열리고 안내만(500 아님)", dn["status"] == 200 and "자원 한도를 읽지 못했습니다" in dn["body"] and "limits-set" not in dn["body"])
put("lim-alice.json", limdoc("alice").replace('"8g"', '"' + XSS + '"', 1)); dx = detail("alice"); put("lim-alice.json", limdoc("alice"))
chk("⑩ 도구가 이상한 값을 주면 상세는 안전하게(도우미가 tool_failed → 안내)", dx["status"] == 200 and XSS not in dx["body"])
lst = http("GET", "/members", {"Cookie": CK})
chk("⑩ 목록: 이메일 없음 유지·«서버» 그룹(첫 화면 Golden)", lst["status"] == 200 and "@" not in lst["body"] and "이메일" not in lst["body"] and '<a href="/golden">서버</a>' in lst["body"])
t_ = csrf_of(da); a0 = len(audit_lines())
# 한도 변경(웹)
n = len(calls()); r = post("/member/alice/limits-set", CK, csrf=t_, memory="8g", swap="", cpus="4")
chk("⑩ 한도 변경: 빈 칸은 무시·step-up 없이 적용·결과 터미널 블록", r["status"] == 200 and calls()[n:] == ["lim set alice --memory 8g --cpus 4"] and "완료했습니다" in r["body"] and 'class="term"' in r["body"] and "<h2>자원 한도</h2>" in r["body"])
n = len(calls()); chk("⑩ 입력 검사: 형식 오류·모두 빈 칸·XSS → 400·도구 0·입력값 되돌려 쓰지 않음",
    all(post("/member/alice/limits-set", CK, csrf=t_, **kw)["status"] == 400 for kw in ({"memory": "8x"}, {"cpus": "abc"}, {"memory": "", "swap": "", "cpus": ""}, {"memory": '"><script>alert(1)</script>'}, {"swap": "8g;id"})) and len(calls()) == n
    and XSS not in post("/member/alice/limits-set", CK, csrf=t_, memory='"><script>alert(1)</script>')["body"])
r = post("/member/alice/limits-reset", CK, csrf=t_); chk("⑩ 초기화: step-up 없이 reset·완료", r["status"] == 200 and calls()[-1] == "lim reset alice" and "완료했습니다" in r["body"])
# 사용량보다 낮음
open(flag("usage"), "w").close(); n = len(calls()); su_n = lambda: sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
s0 = su_n(); r = post("/member/alice/limits-set", CK, csrf=t_, memory="1g", swap="2g")
chk("⑩ below_usage: 409·안내·코드 칸이 있는 확인 폼(같은 값은 숨은 칸)·step-up 호출 없음", r["status"] == 409 and "사용량" in r["body"] and "그래도 적용하려면 인증 코드" in r["body"] and 'name="code"' in r["body"]
    and 'name="memory" value="1g"' in r["body"] and 'name="swap" value="2g"' in r["body"] and 'action="/member/alice/limits-set"' in r["body"] and "<details class=\"act danger\" open>" in r["body"] and su_n() == s0 and calls()[n:] == ["lim set alice --memory 1g --swap 2g"])
tb = csrf_of(r); n = len(calls())
chk("⑩ 코드 형식 오류 → 400·확인 폼 다시·도구 0", all(post("/member/alice/limits-set", CK, csrf=tb, memory="1g", code=c)["status"] == 400 and len(calls()) == n for c in ("", "12345", "abcdef")))
r = post("/member/alice/limits-set", CK, csrf=tb, memory="1g", code="%06d" % ((int(code_now()) + 1) % 10**6))
chk("⑩ 코드가 틀리면 401·확인 폼 다시·한도 도구 호출 0", r["status"] == 401 and "코드가 틀렸습니다" in r["body"] and 'name="code"' in r["body"] and len(calls()) == n)
r = post("/member/alice/limits-set", CK, csrf=tb, memory="1g", swap="2g", code=code_now())
chk("⑩ 코드가 맞으면 같은 값으로 --allow-below-usage 재요청·성공", r["status"] == 200 and calls()[n:] == ["lim set alice --memory 1g --swap 2g --allow-below-usage"] and "완료했습니다" in r["body"])
os.remove(flag("usage"))
open(flag("rej"), "w").close(); r = post("/member/alice/limits-set", CK, csrf=tb, memory="8g")
chk("⑩ 도구 거부: 400·detail 은 이스케이프된 터미널 블록", r["status"] == 400 and "가짜 거부" in r["body"] and XSS not in r["body"] and "&lt;script&gt;" in r["body"]); os.remove(flag("rej"))
open(flag("fail"), "w").close(); r = post("/member/alice/limits-set", CK, csrf=tb, memory="8g"); chk("⑩ 도구 실패 → 502·오류 안내", r["status"] == 502 and "가짜 오류" in r["body"]); os.remove(flag("fail"))
n = len(calls())
chk("⑩ CSRF 없음/틀림·Origin 없음 → 403, GET 불가(405), 쿠키 없으면 로그인으로 — 도구 0", post("/member/alice/limits-set", CK, csrf="", memory="8g")["status"] == 403 and post("/member/alice/limits-reset", CK, csrf="x" * 40)["status"] == 403
    and post("/member/alice/limits-set", CK, origin=False, csrf=tb, memory="8g")["status"] == 403 and http("GET", "/member/alice/limits-set", {"Cookie": CK})["status"] == 405
    and post("/member/alice/limits-set", "", csrf=tb, memory="8g")["h"].get("location") == "/login" and len(calls()) == n)
r = post("/member/ghost/limits-set", CK, csrf=tb, memory="8g"); chk("⑩ 없는 회원 → 404", r["status"] == 404)
# 시스템 설정
sy = http("GET", "/system", {"Cookie": CK}); tsy = csrf_of(sy)
chk("⑩ 새 포트 폼 한 줄 배치(form.row · .line 안에 입력+버튼, 안내는 아래)", re.search(r'action="/system/plan"[^>]*class="row"><input type="hidden" name="csrf"[^>]*><label for="np">새 SSH 포트</label><div class="line"><input id="np" name="port"[^>]*><button type="submit">계획 보기</button></div><p class="hint">', sy["body"]) is not None)
chk("⑩ 시스템 설정: 듣는 포트·sshd 포트·소켓 활성화·SSH_PORT·방화벽·일치·콘솔 안내", sy["status"] == 200 and "실제 듣는 포트" in sy["body"] and "ssh.socket" in sy["body"] and "0.0.0.0:22" in sy["body"] and "안내용 SSH_PORT" in sy["body"] and "방화벽(ufw)" in sy["body"] and "켜짐" in sy["body"]
    and "일치</span>" in sy["body"] and "콘솔" in sy["body"] and 'action="/system/plan"' in sy["body"] and 'action="/system/apply"' not in sy["body"])
put("ssh-status.json", sshst(None, ["듣는 포트와 sshd 설정 포트가 다릅니다 " + XSS], [XSS])); sx = http("GET", "/system", {"Cookie": CK})
chk("⑩ 불일치 경고·XSS 이스케이프", "불일치" in sx["body"] and "다릅니다" in sx["body"] and XSS not in sx["body"] and "&lt;script&gt;" in sx["body"]); put("ssh-status.json", sshst())
n = len(calls()); r = post("/system/plan", CK, csrf=tsy, port="2222")
chk("⑩ 계획 보기: 작업 목록·방화벽 교체 경고·적용 폼(타이머·코드 칸·확인 상자)·변경 도구 0", r["status"] == 200 and "방화벽 &lt;b&gt;규칙&lt;/b&gt; 교체" in r["body"] and "킷 규칙으로 교체될 수 있습니다" in r["body"] and 'action="/system/apply"' in r["body"]
    and 'name="timeout"' in r["body"] and 'name="code"' in r["body"] and 'name="port" value="2222"' in r["body"] and '<details class="act danger"' in r["body"] and len(calls()) == n)
open(flag("fw"), "w").write("inactive"); r = post("/system/plan", CK, csrf=tsy, port="2222"); chk("⑩ 방화벽이 꺼져 있으면 교체 경고 없음", "킷 규칙으로 교체" not in r["body"] and r["status"] == 200); os.remove(flag("fw"))
open(flag("planrej"), "w").close(); r = post("/system/plan", CK, csrf=tsy, port="2222")
chk("⑩ 계획 거부: errors 한국어 그대로·적용 폼 없음", "이미 다른 서비스가 쓰고 있습니다" in r["body"] and XSS not in r["body"] and 'action="/system/apply"' not in r["body"]); os.remove(flag("planrej"))
chk("⑩ 포트 입력 검사: 0·65536·문자·빈 값 → 400·도구 읽기 호출 없음", all(post("/system/plan", CK, csrf=tsy, port=p)["status"] == 400 for p in ("0", "65536", "22a", "", "99999", "-1")))
n = len(calls()); s0 = su_n()
chk("⑩ 적용: 코드 형식 오류 → 400·step-up/도구 호출 없음", all(post("/system/apply", CK, csrf=tsy, port="2222", timeout="120", code=c)["status"] == 400 for c in ("", "123", "abcdef")) and len(calls()) == n and su_n() == s0)
chk("⑩ 적용: 포트·타이머 범위 밖 → 400·step-up 없음", all(post("/system/apply", CK, csrf=tsy, port=p, timeout=t, code=code_now())["status"] == 400 for p, t in (("0", "120"), ("2222", "29"), ("2222", "901"), ("2222", "x"), ("22;id", "120"))) and len(calls()) == n and su_n() == s0)
r = post("/system/apply", CK, csrf=tsy, port="2222", timeout="120", code="%06d" % ((int(code_now()) + 1) % 10**6)); chk("⑩ 적용: 코드가 틀리면 401·apply 도구 0", r["status"] == 401 and "코드가 틀렸습니다" in r["body"] and len(calls()) == n)
open(flag("planrej"), "w").close(); s0 = su_n(); r = post("/system/apply", CK, csrf=tsy, port="2222", timeout="120", code=code_now())
chk("⑩ 적용: 사전 plan 거부 → 400·사유 목록·도구 0(코드는 helper 가 소비하지 않음)", r["status"] == 400 and "계획이 거부" in r["body"] and "이미 다른 서비스" in r["body"] and len(calls()) == n and req("session.check", sid)["ok"]); os.remove(flag("planrej"))
r = post("/system/apply", CK, csrf=tsy, port="2222", timeout="90", code=code_now())
chk("⑩ 적용 성공: argv·결과 터미널 블록", r["status"] == 200 and calls()[n:] == ["ssh apply 2222 --timeout 90"] and "완료했습니다" in r["body"] and 'class="term"' in r["body"])
# 진행 중
PEND = {"phase": "applied", "old_port": 22, "new_port": 2222, "remaining_seconds": 87}
put("ssh-status.json", sshst(PEND, ["진행 중인 변경이 있습니다(applied)"]))
pg, pl_ = http("GET", "/system", {"Cookie": CK}), http("GET", "/system", {"Cookie": CKLAN, "X-Admin-Via": "lan"})
chk("⑩ 진행 중: 남은 시간(카운트 표식)·확정·롤백 버튼·계획 폼 숨김", 'data-countdown="87"' in pg["body"] and 'action="/system/confirm"' in pg["body"] and 'action="/system/rollback"' in pg["body"] and 'action="/system/plan"' not in pg["body"] and "새 포트(2222)로 접속" in pg["body"])
chk("⑩ 확정 경고: 새 포트로 접속한 세션에서 실행(모든 경로)·터널(local) 경로면 강조 문구 추가", "새 포트(2222)로 접속한 세션에서 실행해야 합니다" in pl_["body"] and "SSH 터널" not in pl_["body"] and "SSH 터널" in pg["body"] and "새 포트로 터널을 다시 연결" in pg["body"])
chk("⑩ 확정 폼에는 코드 칸·롤백 폼에는 코드 칸 없음", re.search(r'action="/system/confirm".*?name="code"', pg["body"], re.S) is not None and 'name="code"' not in pg["body"].split('action="/system/rollback"', 1)[1])
n = len(calls())
chk("⑩ 확정: 코드 없음/형식 오류 → 400·도구 0, CSRF·Origin 403", post("/system/confirm", CK, csrf=tsy, code="")["status"] == 400 and post("/system/confirm", CK, csrf="x" * 40, code="123456")["status"] == 403
    and post("/system/confirm", CK, origin=False, csrf=tsy, code="123456")["status"] == 403 and len(calls()) == n)
r = post("/system/confirm", CK, csrf=tsy, code=code_now()); chk("⑩ 확정 성공: argv confirm", r["status"] == 200 and calls()[n:] == ["ssh confirm"])
r = post("/system/rollback", CK, csrf=tsy); chk("⑩ 롤백: 코드 없이 가능·argv rollback", r["status"] == 200 and calls()[-1] == "ssh rollback")
chk("⑩ 롤백 CSRF·Origin 403, GET 405", post("/system/rollback", CK, csrf="")["status"] == 403 and post("/system/rollback", CK, origin=False, csrf=tsy)["status"] == 403 and http("GET", "/system/rollback", {"Cookie": CK})["status"] == 405
    and http("GET", "/system/apply", {"Cookie": CK})["status"] == 405 and http("GET", "/system/confirm", {"Cookie": CK})["status"] == 405)
put("ssh-status.json", sshst()); n = len(calls())
r = post("/system/confirm", CK, csrf=tsy, code=code_now()); chk("⑩ 진행 중이 아닌데 확정 → 409 wrong_state·도구 0", r["status"] == 409 and "할 수 없는" in r["body"] and len(calls()) == n)
chk("⑩ 쿠키 없이 /system·POST → 로그인", http("GET", "/system")["h"].get("location") == "/login" and post("/system/rollback", "", csrf=tsy)["h"].get("location") == "/login")
open(flag("sbad"), "w").close(); r = http("GET", "/system", {"Cookie": CK}); chk("⑩ status 도구 오류 → 안내(500 아님)", r["status"] == 200 and "도구 실행에 실패" in r["body"]); os.remove(flag("sbad"))
os.rename(SSH, SSH + ".off"); r = http("GET", "/system", {"Cookie": CK}); chk("⑩ ssh-port 도구 없음 → 안내", r["status"] == 200 and "도구가 없습니다" in r["body"]); os.rename(SSH + ".off", SSH)
pages = [da, db, sy, pg, pl_] + [x for x in ALL if "/system" in str(x["h"].get("location", "")) or "시스템 설정" in x["body"]]
chk("⑩ 인라인 스크립트·이벤트 핸들러·style 속성 없음(CSP)", all(not re.search(r"<script(?![^>]*\bsrc=)", d["body"]) and not re.search(r"\son[a-z]+=", d["body"]) and " style=" not in d["body"] and "<style" not in d["body"] for d in pages))
chk("⑩ 응답 헤더에 CSP·no-store 유지", all("default-src 'self'" in d["h"].get("content-security-policy", "") and d["h"].get("cache-control") == "no-store" for d in (da, sy)))

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (hout.name, herr.name, wout.name, werr.name)) + open(AUDIT, "rb").read()
chk("⑪ 도우미·웹 로그·감사에 비밀번호·복구 코드 0건", PW.encode() not in blob and not any(c.encode() in blob for c in RCODES) and SECRET.encode() not in blob)
lines = audit_lines()
chk("⑪ 감사: 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in lines))
chk("⑪ 감사: limits.set 요청 값(id·memory)·결과, below_usage 거부 사유", any(l.get("op") == "limits.set" and l.get("result") == "ok" and l["args"].get("id") == "alice" and l["args"].get("memory") == "8g" for l in lines)
    and any(l.get("op") == "limits.set" and l.get("result") == "fail" and l.get("reason") == "below_usage" for l in lines) and any(l.get("op") == "limits.set.below" and l.get("result") == "ok" for l in lines))
ch = [l for l in lines if l["event"] == "limits_change"]
chk("⑪ 감사: limits_change 에 전/후 값(비밀 없음)", ch and all(l["args"].get("before_memory") == "8g" and "after_memory" in l["args"] and l["args"]["id"] in ("alice", "bob") for l in ch))
sp = [l for l in lines if l["event"] == "ssh_port_change"]
chk("⑪ 감사: ssh_port_change 에 옛·새 포트(apply 22→2222, confirm 22→2222, rollback)", any(l["op"] == "sshport.apply" and l["args"] == {"old_port": 22, "new_port": 2222} for l in sp) and any(l["op"] == "sshport.confirm" and l["args"] == {"old_port": 22, "new_port": 2222} for l in sp)
    and any(l["op"] == "sshport.rollback" for l in sp))
chk("⑪ 감사: apply 사전 거부(plan_rejected)·stepup_required 기록", any(l.get("op") == "sshport.apply" and l.get("reason") == "plan_rejected" for l in lines) and any(l.get("op") == "sshport.apply" and l.get("reason") == "stepup_required" for l in lines))
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
