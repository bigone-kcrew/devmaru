#!/usr/bin/env python3
"""회원 최종 삭제 + vault 함께 영구 삭제 시험(1.15.0). 실행: python3 -I kit/tests/admin_vault_delete_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 member-lifecycle·vault-admin·레지스트리를 실제 도우미가 실행하고 실제 웹 프로세스에 HTTP 를 보낸다.
확인하는 것: 레지스트리에 이 회원의 vault 가 있고 vault=1 일 때만 같은 job 에서 `vault-admin purge <ID> --yes` · 위조값은 step-up 소비 전 거부 · 도구를 못 믿으면 거부 ·
purge 가 실패해도 회원 삭제는 끝난 것으로 남음 · 감사 purge_vault=1|0 · 화면(체크박스는 vault 가 있을 때만·기본 체크·고정 문구)."""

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


TMP = tempfile.mkdtemp(prefix="tst-vdel-"); os.chmod(TMP, 0o755)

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

def A(m, d, n=0): return f"{m}-202611{d:02d}-0{n}0000"
ARCH_DAVE, ARCH_HANK, ARCH_IRIS = A("dave", 1), A("hank", 2), A("iris", 3)
def due(a): return {"state": "pending_delete", "suspend_state": "suspended", "delete_after": "2026-11-20T00:00:00Z", "days_left": -3, "due": True, "archive": a, "last_error": None}
LISTJSON = json.dumps({"members": [{"id": i, "email": i + "@example.org", "created": "2026-11-01T09:30:00Z", "state": "running", "container": "dev-" + i, "image": "CURRENT", "tmux": 0, "limits": None, "suspended": True} for i in ("dave", "hank", "iris")]})
LC = {"members": {"dave": due(ARCH_DAVE), "hank": due(ARCH_HANK), "iris": due(ARCH_IRIS)}}
REG = os.path.join(TMP, "vaults.json")      # dave: 일반 vault · iris: 이미 보관(retired) 상태 · hank: vault 없음
def put_reg(rows): open(REG, "w", encoding="utf-8").write(json.dumps(rows)); os.chmod(REG, 0o644)
put_reg([{"id": "dave", "enabled": True}, {"id": "iris", "retired": True}, {"id": "zed"}])
def flag(n): return os.path.join(CD, n)
ARGV = os.path.join(CD, "argv.log")
def put(name, text): open(os.path.join(CD, name), "w", encoding="utf-8").write(text)
put("lc.json", json.dumps(LC))
def tool(name, body, mode=0o755):
    p = os.path.join(TMP, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, mode); return p
ML = tool("tst-member-list", f"cat <<'EOF'\n{LISTJSON}\nEOF")
LCT = tool("tst-member-lifecycle", f'''if [ "$1" = status ]; then cat {CD}/lc.json; exit 0; fi
echo "lc $*" >> {ARGV}
echo "시작 $*"; while [ -e {flag("hold")} ]; do sleep 0.1; done
if [ -e {flag("fail")} ]; then echo "실패: 가짜 오류"; exit 1; fi
echo "삭제 완료: ok"''')
VA = tool("tst-vault-admin", f'''echo "va $*" >> {ARGV}
echo "[1/5] purge $*"
[ -e {flag("vrc")} ] && {{ echo "비밀경로 /srv/secret/dave 거부"; exit $(cat {flag("vrc")}); }}
[ -e {flag("vhold")} ] && sleep 30
echo "OK purge"''')
def calls():
    try: return open(ARGV, encoding="utf-8").read().splitlines()
    except OSError: return []
def clear():
    if os.path.exists(ARGV): os.remove(ARGV)
for f_ in ("vrc", "fail", "hold", "vhold"):
    if os.path.exists(flag(f_)): os.remove(flag(f_))

args = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--member-list", ML,
        "--member-lifecycle", LCT, "--vault-admin", VA, "--vault-registry", REG, "--maint-lock", LOCK, "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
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

M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
def final(i, arch, **k): return req("member.delete.final", sid, dict({"id": i, "archive": arch, "confirm": i}, **k))
def stepup_left(): return req("session.check", sid)["result"]["stepup_remaining"]
def audit_lines(): return [json.loads(l) for l in open(AUDIT).read().splitlines()]
sid = login()
# ① 정적: vault 인자는 선택·"1" 만
chk("① member.delete.final 은 vault 인자를 받는다(선택 항목)", "vault" in M.OPS["member.delete.final"].args and not M.OPS["member.delete.final"].args["vault"].required)
# ② member.lifecycle 이 «vault 가 있는 회원» 목록을 함께 준다(레지스트리 읽기 — 값은 ID 뿐)
r = req("member.lifecycle", sid, {})
chk("② lifecycle: vaults 목록(레지스트리의 ID 들, 항목 없는 hank 는 제외)", r["ok"] and r["result"]["vaults"] == ["dave", "iris", "zed"] and "hank" not in r["result"]["vaults"])
os.rename(REG, REG + ".off")
chk("② 레지스트리가 없으면 vaults 는 빈 목록(lifecycle 은 그대로 성공)", req("member.lifecycle", sid, {})["result"]["vaults"] == []); os.rename(REG + ".off", REG)
# ③ 위조값 → step-up 소비 전 거부·도구 0
su(sid); left = stepup_left()
chk("③ vault 위조값(0·2·true·빈 값·여러 글자·숫자형)은 bad_request", all(err(final("dave", ARCH_DAVE, vault=v)) == "bad_request" for v in ("0", "2", "true", "", "11", " 1", "1\n", 1)))
chk("③ 위조값 거부는 step-up 을 소비하지 않고 도구도 부르지 않음", stepup_left() == left and not calls())
# ④ vault=1 인데 도구·레지스트리를 믿을 수 없으면 거부(코드 미소비)
os.rename(VA, VA + ".off"); su(sid)
r = final("dave", ARCH_DAVE, vault="1")
chk("④ vault 도구가 없으면 vault_tool 거부·코드 미소비·도구 0", err(r) == "vault_tool" and "vault 도구를 확인할 수 없어" in r["msg"] and stepup_left() > 0 and not calls())
r0 = final("dave", ARCH_DAVE)
chk("④ 체크를 해제(vault 없음)하면 같은 상황에서도 삭제는 진행(보관으로 남김)", r0["ok"]); wait_job(sid, r0["result"]["job"])
os.rename(VA + ".off", VA); clear()
os.chmod(VA, 0o777); su(sid)
chk("④ 쓰기 가능한(신뢰 못 하는) vault 도구도 vault_tool", err(final("dave", ARCH_DAVE, vault="1")) == "vault_tool" and stepup_left() > 0); os.chmod(VA, 0o755)
os.chmod(REG, 0o666); su(sid)
chk("④ 쓰기 가능한 레지스트리도 vault_tool(모르는 채로 지우지 않음)", err(final("dave", ARCH_DAVE, vault="1")) == "vault_tool" and stepup_left() > 0); os.chmod(REG, 0o644)
open(REG, "w").write("not json"); su(sid)
chk("④ 레지스트리가 깨져 있으면 vault_tool", err(final("dave", ARCH_DAVE, vault="1")) == "vault_tool" and stepup_left() > 0); put_reg([{"id": "dave", "enabled": True}, {"id": "iris", "retired": True}, {"id": "zed"}])
chk("④ 거부들로 도구 실행 0", not calls())
# ⑤ vault 없는 회원(hank)에 vault=1 → 무시(purge 없음)
su(sid); r = final("hank", ARCH_HANK, vault="1"); res = wait_job(sid, r["result"]["job"])
chk("⑤ hank(vault 없음)·vault=1: 삭제만·purge 호출 0·purge False", res["state"] == "done" and calls() == [f"lc final-delete hank --archive {ARCH_HANK} --confirm hank"] and res["purge"] is False)
chk("⑤ 감사 args purge_vault=0", any(l["event"] == "job_start" and l["op"] == "member.delete.final" and l["args"].get("id") == "hank" and l["args"].get("purge_vault") == "0" for l in audit_lines()))
clear()
# ⑥ vault 체크 없음 → purge 없음
su(sid); r = final("dave", ARCH_DAVE); res = wait_job(sid, r["result"]["job"])
chk("⑥ dave·vault 인자 없음: 삭제만(purge 0)", res["state"] == "done" and calls() == [f"lc final-delete dave --archive {ARCH_DAVE} --confirm dave"] and res["purge"] is False and res["purge_rc"] is None)
chk("⑥ 감사 purge_vault=0", [l["args"].get("purge_vault") for l in audit_lines() if l["event"] == "job_start" and l["args"].get("id") == "dave"][-1] == "0"); clear()
# ⑦ 정상: 삭제 → 같은 job 에서 purge
su(sid); r = final("dave", ARCH_DAVE, vault="1"); res = wait_job(sid, r["result"]["job"])
chk("⑦ dave·vault=1: 삭제 뒤 purge <ID> --yes 를 같은 job 에서(순서 고정)", res["state"] == "done" and res["rc"] == 0 and calls() == [f"lc final-delete dave --archive {ARCH_DAVE} --confirm dave", "va purge dave --yes"])
chk("⑦ job.status: purge True·purge_rc 0·purge_why None·로그에 두 도구 출력", res["purge"] is True and res["purge_rc"] == 0 and res["purge_why"] is None and "삭제 완료" in res["log"] and "OK purge" in res["log"])
ls = audit_lines()
chk("⑦ 감사: job_start purge_vault=1 · job_purge 결과 ok · job_end ok", [l["args"]["purge_vault"] for l in ls if l["event"] == "job_start" and l["args"].get("id") == "dave"][-1] == "1"
    and any(l["event"] == "job_purge" and l["result"] == "ok" and l["rc"] == 0 for l in ls) and any(l["event"] == "job_end" and l["op"] == "member.delete.final" and l["result"] == "ok" for l in ls))
clear()
# ⑧ purge 실패 → 회원 삭제는 끝난 것(job done)·사유 코드는 purge_rc 에만
for rc in (1, 2, 75, 9):
    put("vrc", str(rc)); su(sid); r = final("dave", ARCH_DAVE, vault="1"); res = wait_job(sid, r["result"]["job"])
    chk("⑧ purge rc=%d: job 은 done(rc 0)·purge_rc=%d" % (rc, rc), res["state"] == "done" and res["rc"] == 0 and res["purge"] is True and res["purge_rc"] == rc and calls()[-1] == "va purge dave --yes")
    chk("⑧ rc=%d 감사 job_purge fail·job_end ok" % rc, any(l["event"] == "job_purge" and l["result"] == "fail" and l["rc"] == rc for l in audit_lines()))
    clear()
os.remove(flag("vrc"))
# ⑨ 삭제 실패 → purge 시도 안 함
open(flag("fail"), "w").close(); su(sid); r = final("dave", ARCH_DAVE, vault="1"); res = wait_job(sid, r["result"]["job"]); os.remove(flag("fail"))
chk("⑨ final-delete 실패(rc 1): job failed·purge 호출 0·purge_rc None", res["state"] == "failed" and calls() == [f"lc final-delete dave --archive {ARCH_DAVE} --confirm dave"] and res["purge_rc"] is None)
clear()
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

def detail(i): return http("GET", "/member/" + i, {"Cookie": CK})
def su_n(): return sum(1 for l in audit_lines() if l["event"] == "stepup_ok")
dd, dh, di = detail("dave"), detail("hank"), detail("iris")
CHECKBOX = re.compile(r'<input[^>]*type="checkbox"[^>]*name="vault"[^>]*>')
m = CHECKBOX.search(dd["body"])
chk("⑩ vault 가 있는 회원(dave): 체크박스 name=vault value=1 · 기본 체크", m is not None and 'value="1"' in m.group(0) and " checked" in m.group(0))
chk("⑩ 체크박스 라벨이 영구 삭제임을 알림", "vault" in dd["body"] and "영구 삭제" in dd["body"].split('name="vault"')[1][:400])
chk("⑩ vault 없는 회원(hank)·레지스트리에 없는 회원에는 체크박스 없음", CHECKBOX.search(dh["body"]) is None)
chk("⑩ 이미 보관 상태인 vault 가 있는 회원(iris)도 체크박스(기본 체크)", CHECKBOX.search(di["body"]) is not None)
chk("⑩ placeholder 에 정답 ID 가 없음(D5): 확인 입력 칸", 'placeholder="dave"' not in dd["body"] and 'placeholder="hank"' not in dh["body"])
td = csrf_of(dd); n_ = len(calls()); s0 = su_n()
# 위조 → 400·step-up 호출 0·도구 0
rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave", vault="2")
chk("⑩ 웹: vault=2 위조 → 400·step-up 호출 없음·도구 0", rr["status"] == 400 and su_n() == s0 and len(calls()) == n_)
rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave", vault="")
chk("⑩ 웹: vault= (빈 값) 위조 → 400·step-up 호출 없음", rr["status"] == 400 and su_n() == s0 and len(calls()) == n_)
# vault 도구 미신뢰 → 고정 문구 400(코드 미소비는 도우미 단계: 코드 소비 전 거부)
os.rename(VA, VA + ".off")
rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave", vault="1")
chk("⑩ 웹: vault 도구 못 믿음 → 고정 문구·삭제 도구 0", rr["status"] in (400, 409) and "vault 도구를 확인할 수 없어 vault 함께 삭제를 진행할 수 없습니다. 체크를 해제하면 vault 는 보관 상태로 두고 회원만 삭제할 수 있습니다" in rr["body"] and len(calls()) == n_)
os.rename(VA + ".off", VA)
# 정상: 체크 → job → 완료 화면
su_before = su_n()
rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave", vault="1"); loc = rr["h"].get("location", "")
chk("⑩ 웹: vault=1 정상 → job 이동", rr["status"] == 303 and loc.startswith("/jobs/")); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 웹: 완료 화면에 «함께 영구 삭제» 안내·회원 상세 링크 없음", "최종 삭제 완료" in pg["body"] and "vault 도 함께 영구 삭제했습니다" in pg["body"] and 'href="/member/dave"' not in pg["body"] and calls()[-1] == "va purge dave --yes")
clear()
# purge 실패 화면: rc 별 고정 문구 + 서버 명령, 도구 출력(비밀 경로)은 화면에 없음
FIX = {1: "vault 도구가 영구 삭제를 거부했거나 중간에 실패했습니다", 2: "서버 도구가 purge 를 지원하지 않습니다", 75: "정비 작업이나 다른 작업이 실행 중이라 vault 영구 삭제를 시작하지 못했습니다"}
for rc, why in FIX.items():
    put("vrc", str(rc)); rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave", vault="1"); loc = rr["h"]["location"]; wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
    chk("⑩ 웹: purge rc=%d 화면 — «회원 삭제는 끝났습니다. vault 는 보관 상태(retired)로 남았습니다» + 고정 사유 + 서버 명령" % rc,
        "회원 삭제는 끝났습니다. vault 는 보관 상태(retired)로 남았습니다" in pg["body"] and why in pg["body"] and "sudo tst-vault-admin purge dave --plan" in pg["body"] and "sudo tst-vault-admin purge dave --yes" in pg["body"])
    clear()
os.remove(flag("vrc"))
# vault 체크 없이 → 평소 화면(이 문구 없음)
rr = post("/member/dave/delete-final", CK, csrf=td, code=code_now(), archive=ARCH_DAVE, confirm="dave"); loc = rr["h"]["location"]; wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK})
chk("⑩ 웹: vault 체크 없이 삭제 → vault 문구 없음·purge 0", "최종 삭제 완료" in pg["body"] and "vault" not in pg["body"].split("<h1>")[1].split("</h1>")[0] and "va purge" not in "\n".join(calls()))

time.sleep(0.3)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
blob = b"".join(open(f, "rb").read() for f in (hout.name, herr.name, wout.name, werr.name)) + open(AUDIT, "rb").read()
chk("⑪ 도우미·웹 로그·감사에 비밀번호·도구 출력(/srv/secret) 0건", PW.encode() not in blob and b"/srv/secret" not in blob)
chk("⑪ 감사 키는 허용 목록만", all(set(l) <= set(C.AUDIT_KEYS) for l in audit_lines()))
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
