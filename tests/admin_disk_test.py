#!/usr/bin/env python3
"""디스크 정리 웹 시험(1.9.9). 실행: python3 -I kit/tests/admin_disk_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 disk-clean 을 실제 도우미가 실행하고, 실제 웹 프로세스에 HTTP 를 보낸다. (h) 현황 읽기·버튼 1개+TOTP 1회·backups/archives 는 확인 문구 입력·보관 설정 경고와 확인 문구
+ 도우미 사전 검사(지문 변경·정비 락·진행 중 작업·확인 문구)는 step-up 을 소비하지 않는다."""
import sys; sys.dont_write_bytecode = True
import fcntl, json, os, re, shutil, socket, subprocess, tempfile, time
from urllib.parse import urlencode

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-adisk-"); os.chmod(TMP, 0o755)
LIB = os.path.join(TMP, "libexec"); os.mkdir(LIB, 0o755)
for n in ("admin_common.py", "admin_pam.py"): shutil.copy(os.path.join(SRC, "libexec/@@PFX@@-admin", n), LIB); os.chmod(os.path.join(LIB, n), 0o644)
HELPER = os.path.join(TMP, "tst-admin-helper"); shutil.copy(os.path.join(SRC, "sbin/@@PFX@@-admin-helper"), HELPER); os.chmod(HELPER, 0o755)
WEB = os.path.join(TMP, "tst-admin-web")
open(WEB, "w", encoding="utf-8").write(open(os.path.join(SRC, "sbin/@@PFX@@-admin-web"), encoding="utf-8").read().replace("@@PFX@@", "tst").replace("@@BRAND@@", "TestBrand"))
import importlib.util
spec = importlib.util.spec_from_file_location("admin_common", os.path.join(LIB, "admin_common.py")); C = importlib.util.module_from_spec(spec); spec.loader.exec_module(C)
PW = "pw-" + C.new_secret()[:14].lower() + "-Zq"; SECRET = C.new_secret()
TOTP_FILE, AUDIT, SOCK, UID, LOCK = os.path.join(TMP, "admin-totp"), os.path.join(TMP, "audit.log"), os.path.join(TMP, "h.sock"), os.getuid(), os.path.join(TMP, "maint.lock")
C.dump_totp_file(TOTP_FILE, SECRET, [C.hash_recovery(c, os.urandom(16)) for c in C.new_recovery_codes(2)], 0)
PAMMOD = os.path.join(TMP, "fakepam.py"); open(PAMMOD, "w").write("def authenticate(user, password, service):\n    return user == 'admin1' and password == %r\n" % PW); os.chmod(PAMMOD, 0o644)
CD = os.path.join(TMP, "ctl"); os.mkdir(CD); RUNLOG = os.path.join(CD, "run.log")
def it(n, dl, prot=(), refuse=None, confirm=None, fp=None):
    return {"item": n, "total_bytes": 50 * 2**30, "free_bytes": None if n == "backups" else len(dl) * 2**30, "delete": [{"name": x, "bytes": 2**30} for x in dl], "protect": [{"name": a, "why": b} for a, b in prot],
            "refuse": refuse, "note": None, "fp": fp or ("%016x" % (abs(hash(n)) % 16**16)), "confirm": confirm}
ST = {"version": 1, "maint_busy": False, "disk": {"path": "/x", "free": 30 * 2**30, "total": 500 * 2**30}, "min_free_gb": 60, "keep_storage_gb": 10, "keep_images": 2,
      "items": {"images": it("images", ["tst-dev:0.6.0", "<script>alert(1)</script>"], [("tst-dev:0.6.4", "현재 stable(포인터)"), ("tst-dev:0.6.3", "직전 stable(되돌리기 기록)")], fp="1111111111111111"),
                "canary": it("canary", ["canary-0.6.4-a"], fp="2222222222222222"), "buildcache": it("buildcache", [], refuse="승격 전 RC 가 있습니다(0.6.5-rc1)", fp="3333333333333333"),
                "backups": it("backups", ["s3 2026-12-11", "s4 2026-12-08"], [("s0 2026-12-20", "가장 최근 백업")], confirm="백업 2개 삭제", fp="4444444444444444"),
                "archives": it("archives", ["TST-GOLDEN-IMAGES-20261101.tar.zst"], confirm="아카이브 1개 삭제", fp="5555555555555555")},
      "settings": {"archives_keep": 2, "archives_keep_source": "기본값", "backup_days": 30, "backup_days_source": "기본값"}}
def put_st(d): json.dump(d, open(os.path.join(CD, "st.json"), "w"))
put_st(ST)
DC = os.path.join(TMP, "tst-disk-clean")
open(DC, "w").write("#!%s\n" % sys.executable + r'''
import json, sys, os, time
CD = %r; a = sys.argv[1:]; st = json.load(open(CD + "/st.json"))
if a == ["status", "--json"]: print(json.dumps(st)); sys.exit(0)
if a[0] == "plan": print(json.dumps(st["items"][a[1]])); sys.exit(0)
open(CD + "/run.log", "a").write(" ".join(a) + "\n")
if a[0] in ("run", "rc"):
    print("계획 [x] 지문"); print("성공: [%%s] 1개 정리" %% a[1])
    while os.path.exists(CD + "/hold"): time.sleep(0.1)
    print("RESULT: DONE"); sys.exit(0)
if a[0] == "set":
    if a[2] == "1": print("거부: 범위", file=sys.stderr); sys.exit(2)
    print("성공: 보관 변경"); sys.exit(0)
sys.exit(2)
''' % CD); os.chmod(DC, 0o755)

a = ["--socket", SOCK, "--allow-uid", str(UID), "--admin-user", "admin1", "--audit-log", AUDIT, "--totp-file", TOTP_FILE, "--libexec", LIB, "--disk-clean", DC, "--golden", DC, "--golden-disk-path", TMP, "--golden-min-free-gb", "0", "--maint-lock", LOCK,
     "--pam-service", "tst-admin", "--fail-delay", "0", "--allow-test-hooks", "--pam-module", PAMMOD]
hp = subprocess.Popen([sys.executable, "-I", HELPER] + a, stdout=open(SOCK + ".out", "w"), stderr=open(SOCK + ".err", "w"), stdin=subprocess.DEVNULL)
for _ in range(100):
    c = socket.socket(socket.AF_UNIX)
    try: c.connect(SOCK); c.close(); break
    except OSError: c.close(); time.sleep(0.05)
def req(op, sid=None, args=None):
    o = {"op": op, "src_ip": "10.0.0.5", "via": "local"}
    if sid is not None: o["sid"] = sid
    if args is not None: o["args"] = args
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
def runs():
    try: return open(RUNLOG).read().splitlines()
    except OSError: return []
def wait_job(sid, jid, secs=20):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = req("job.status", sid, {"job": jid})
        if r.get("ok") and r["result"]["state"] in ("done", "failed"): return r["result"]
        time.sleep(0.1)
def hold(on):
    p = os.path.join(CD, "hold")
    if on: open(p, "w").close()
    elif os.path.exists(p): os.remove(p)

chk("세션 없이 disk op → no_session·도구 0", all(err(req(o, None, x)) == "no_session" for o, x in (("disk.status", {}), ("disk.clean", {"item": "images", "fp": "1" * 16}), ("disk.settings", {"key": "backup_days", "value": "7"}))) and not runs())
sid = login()
import importlib.machinery
M = importlib.machinery.SourceFileLoader("helper_mod", HELPER).load_module()
chk("op 등록: status 는 읽기(step-up 없음)·clean·settings 는 step-up + 사전 검사·settings 는 heavy", not M.OPS["disk.status"].stepup and M.OPS["disk.clean"].stepup and M.OPS["disk.clean"].check
    and M.OPS["disk.settings"].stepup and M.OPS["disk.settings"].heavy and M.OPS["disk.settings"].check)
r = req("disk.status", sid); d = (r.get("result") or {}).get("data") or {}
chk("(h) status: 항목 5개·지문·보호 이유·설정", r["ok"] and set(d["items"]) == set(M.DISK_ITEMS) and d["items"]["images"]["fp"] == "1111111111111111" and d["items"]["images"]["protect"][0]["why"].startswith("현재")
    and d["settings"]["backup_days"] == 30 and d["items"]["buildcache"]["refuse"] and d["items"]["backups"]["confirm"] == "백업 2개 삭제")
chk("(h) 읽기는 변경 도구 0", not runs())
C_ = lambda **k: req("disk.clean", sid, dict({"item": "images", "fp": "1111111111111111"}, **k))
chk("step-up 없이 clean → stepup_required·도구 0", err(C_()) == "stepup_required" and not runs())
chk("인자 검증: 모르는 항목·지문 형식·추가 키 → bad_request", err(C_(item="all")) == "bad_request" and err(C_(fp="xyz")) == "bad_request" and err(C_(force="1")) == "bad_request")
su(sid); chk("지문이 다르면(화면 이후 상태 변경) changed·코드 미소비·도구 0", err(C_(fp="9" * 16)) == "changed" and left(sid) > 0 and not runs())
chk("거부 사유 있는 항목(buildcache) → wrong_state·코드 미소비", err(req("disk.clean", sid, {"item": "buildcache", "fp": "3333333333333333"})) == "wrong_state" and left(sid) > 0)
B = lambda c=None: req("disk.clean", sid, dict({"item": "backups", "fp": "4444444444444444"}, **({"confirm": c} if c is not None else {})))
chk("backups: 확인 문구 없음·틀림 → confirm_mismatch(원하는 문구 동봉)·코드 미소비", all(err(B(c)) == "confirm_mismatch" for c in (None, "", "백업 3개 삭제", "s3")) and B()["want"] == "백업 2개 삭제" and left(sid) > 0 and not runs())
lk = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(lk, fcntl.LOCK_EX)
chk("정비 락 사용 중 → busy(maint)·코드 미소비·도구 0", err(C_()) == "busy" and C_().get("why") == "maint" and left(sid) > 0 and not runs() and req("disk.status", sid)["result"]["maint_busy"] is True)
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
hold(True); r = C_(); jid = r["result"]["job"]; time.sleep(0.3)
chk("clean → job·고정 인자(run images --yes --expect 지문)", r["ok"] and runs() == ["run images --yes --expect 1111111111111111"])
su(sid); r2 = req("disk.clean", sid, {"item": "canary", "fp": "2222222222222222"}); chk("진행 중 디스크 정리가 있으면 다른 항목도 busy(dup)·코드 미소비", err(r2) == "busy" and r2["why"] == "dup" and left(sid) > 0)
chk("Golden 과 상호 배제: 디스크 정리 중 golden.rc → busy·도구 0", err(req("golden.rc", sid, {})) == "busy" and len(runs()) == 1)
hold(False); res = wait_job(sid, jid)
hold(True); su(sid); gj = req("golden.rc", sid, {})["result"]["job"]; time.sleep(0.3); su(sid)
r2 = req("disk.clean", sid, {"item": "canary", "fp": "2222222222222222"}); chk("Golden 작업 중 disk.clean → busy(dup)·코드 미소비", err(r2) == "busy" and r2["why"] == "dup" and left(sid) > 0 and runs()[-1] == "rc --yes")
hold(False); wait_job(sid, gj); chk("job 완료·로그", res["state"] == "done" and "RESULT: DONE" in res["log"] and res["op"] == "disk.clean")
au = [json.loads(l) for l in open(AUDIT)]; chk("감사: job_start·job_end(disk.clean, args item)", any(l["event"] == "job_start" and l["op"] == "disk.clean" and l["args"] == {"item": "images"} for l in au) and any(l["event"] == "job_end" and l["op"] == "disk.clean" for l in au))
su(sid); r = B("백업 2개 삭제"); wait_job(sid, r["result"]["job"]); chk("backups: 정확한 문구면 job", runs()[-1] == "run backups --yes --expect 4444444444444444")
S_ = lambda v, c=None: req("disk.settings", sid, dict({"key": "backup_days", "value": v}, **({"confirm": c} if c is not None else {})))
su(sid); chk("설정: 줄이기(30→7) 확인 문구 없으면 confirm_mismatch·코드 미소비", err(S_("7")) == "confirm_mismatch" and S_("7")["want"] == "보관 줄이기" and left(sid) > 0)
r = S_("7", "보관 줄이기"); chk("설정: 확인 문구 있으면 set backup-days 7", r["ok"] and runs()[-1] == "set backup-days 7")
su(sid); r = S_("60"); chk("설정: 늘리기는 확인 문구 없이", r["ok"] and runs()[-1] == "set backup-days 60")
su(sid); r = req("disk.settings", sid, {"key": "archives_keep", "value": "1", "confirm": "보관 줄이기"}); chk("설정: 도구 거부(rc 2) → rejected", err(r) == "rejected")

# 웹
with socket.socket() as s: s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]
HOST = f"adm.test:{PORT}"
wp = subprocess.Popen([sys.executable, "-I", WEB, "--port", str(PORT), "--socket", SOCK, "--allow-host", HOST, "--deadline", "5"], stdout=open(os.path.join(TMP, "wout"), "w"), stderr=open(os.path.join(TMP, "werr"), "w"), stdin=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(("127.0.0.1", PORT), 1).close(); break
    except OSError: time.sleep(0.05)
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
    return {"status": int(lns[0].split()[1]), "h": hd, "cookies": sc, "body": b.decode("utf-8", "replace")}
def post(path, cookie="", **kw):
    h = {"Content-Type": "application/x-www-form-urlencoded", "Origin": "https://" + HOST}
    if cookie: h["Cookie"] = cookie
    return http("POST", path, h, urlencode(kw).encode())
def csrf_of(r): m = re.search(r'name="csrf" value="([^"]+)"', r["body"]); return m.group(1) if m else ""
def ckval(r, name):
    for c in r["cookies"]:
        if c.startswith(name + "="): return c.split(";")[0].split("=", 1)[1]
def code_now(): reset_step(); return C.totp_code(SECRET, time.time())
def su_n(): return sum(1 for l in open(AUDIT).read().splitlines() if json.loads(l)["event"] == "stepup_ok")
r = http("GET", "/login"); pre = ckval(r, "__Host-tstlc")
r = post("/login", f"__Host-tstlc={pre}", user="admin1", password=PW, code=code_now(), csrf=csrf_of(r)); CK = f"__Host-tstadm={ckval(r, '__Host-tstadm')}"
g = http("GET", "/disk", {"Cookie": CK}); T = csrf_of(g); body = g["body"]
forms = re.findall(r'<form method="post" action="/disk/clean".*?</form>', body, re.S)
chk("(h) 탭: «서버» 그룹 아래 «디스크 정리» 탭(현재 화면 강조)·200", 'href="/golden">서버</a>' in http("GET", "/members", {"Cookie": CK})["body"] and '<a href="/disk" aria-current="page">디스크 정리</a>' in g["body"] and g["status"] == 200)
chk("(h) 현황: 항목 제목·지울 것·보호 이유·거부 사유·XSS 이스케이프", all(x in body for x in ("옛 Golden 이미지", "남은 canary", "빌드 캐시", "오래된 백업 스냅샷", "tst-dev:0.6.0", "직전 stable(되돌리기 기록)", "승격 전 RC 가 있습니다"))
    and "<script>alert(1)" not in body and "&lt;script&gt;" in body)
fi = {re.search(r'name="item" value="([a-z]+)"', f_)[1]: f_ for f_ in forms}
chk("(h) 정리 폼: 지울 것이 있고 거부 없는 항목만(buildcache 없음)", set(fi) == {"images", "canary", "backups", "archives"})
chk("(h) 안전 항목 폼: 버튼 1개·인증 코드 칸 1개·확인 문구 없음·계획 보기 없음", all(fi[n].count("<button") == 1 and fi[n].count('name="code"') == 1 and 'name="confirm"' not in fi[n] and "계획" not in fi[n] and "<details" not in fi[n] for n in ("images", "canary")))
chk("(h) backups·archives 폼: 확인 문구 입력(«백업 2개 삭제»)·인증 코드·버튼 1개", 'name="confirm" required' in fi["backups"] and "백업 2개 삭제" in fi["backups"] and "아카이브 1개 삭제" in fi["archives"] and fi["backups"].count("<button") == 1)
chk("(h) 보관 설정: 경고·지금 설정대로면 삭제될 개수·확인 문구 칸", "더 많이 지워집니다" in body and "지금 설정대로면 삭제될 개수 <b>2개</b>" in body and "지금 설정대로면 삭제될 개수 <b>1개</b>" in body and body.count('action="/disk/settings"') == 2 and "보관 줄이기" in body)
chk("(h) 인라인 스크립트·핸들러·style 없음", not re.search(r"<script(?![^>]*\bsrc=)", body) and not re.search(r"\son[a-z]+=", body) and " style=" not in body)
n_ = len(runs()); s0 = su_n()
r = post("/disk/clean", CK, csrf=T, item="images", fp="1111111111111111", code="%06d" % ((int(C.totp_code(SECRET, time.time())) + 1) % 10**6)); chk("(h) 코드가 틀리면 401·도구 0", r["status"] == 401 and len(runs()) == n_)
chk("(h) CSRF 없음 → 403·GET 으로 변경 불가", post("/disk/clean", CK, csrf="", item="images", fp="1" * 16, code=code_now())["status"] == 403 and http("GET", "/disk/clean", {"Cookie": CK})["status"] == 405 and len(runs()) == n_)
s0 = su_n(); r = post("/disk/clean", CK, csrf=T, item="backups", fp="4444444444444444", code=code_now())
chk("(h) backups 를 문구 없이 → 400·확인 문구 안내·도구 0", r["status"] == 400 and "백업 2개 삭제" in r["body"] and len(runs()) == n_)
s0 = su_n(); hold(True); r = post("/disk/clean", CK, csrf=T, item="images", fp="1111111111111111", code=code_now()); loc = r["h"].get("location", ""); time.sleep(0.3)
chk("(h) 버튼 한 번(POST 1회) → step-up 1회 → 바로 job", r["status"] == 303 and re.fullmatch(r"/jobs/[A-Za-z0-9_-]{22}", loc) is not None and su_n() == s0 + 1 and runs()[-1] == "run images --yes --expect 1111111111111111")
pg = http("GET", loc, {"Cookie": CK}); chk("(h) 진행 화면", "디스크 정리 진행 중" in pg["body"] and 'data-job="/jobs/' in pg["body"])
gg = http("GET", "/disk", {"Cookie": CK}); chk("(h) 진행 중에는 정리·설정 폼 숨김·작업 표", 'action="/disk/clean"' not in gg["body"] and 'action="/disk/settings"' not in gg["body"] and "로그 보기" in gg["body"])
hold(False); wait_job(sid, loc.rsplit("/", 1)[1]); pg = http("GET", loc, {"Cookie": CK}); chk("(h) 완료 화면·디스크 정리 화면으로 링크", "디스크 정리 완료" in pg["body"] and 'href="/disk"' in pg["body"])
st2 = json.loads(json.dumps(ST)); st2["items"]["images"]["fp"] = "6666666666666666"; put_st(st2)
T = csrf_of(http("GET", "/disk", {"Cookie": CK})); n_ = len(runs())
r = post("/disk/clean", CK, csrf=T, item="images", fp="1111111111111111", code=code_now()); chk("(h) 화면 이후 상태가 바뀌면 409·«바뀌었습니다»·도구 0", r["status"] == 409 and "바뀌었습니다" in r["body"] and len(runs()) == n_)
put_st(ST)
r = post("/disk/settings", CK, csrf=T, key="backup_days", value="7", confirm="", code=code_now()); chk("(h) 보관 줄이기를 문구 없이 → 400·도구 0", r["status"] == 400 and "보관 줄이기" in r["body"] and len(runs()) == n_)
r = post("/disk/settings", CK, csrf=T, key="backup_days", value="7", confirm="보관 줄이기", code=code_now()); chk("(h) 문구와 함께 → 저장·결과 표시", r["status"] == 200 and "저장했습니다" in r["body"] and runs()[-1] == "set backup-days 7")
r = post("/disk/settings", CK, csrf=T, key="backup_days", value="7;id", code=code_now()); chk("(h) 형식 오류 → 400", r["status"] == 400 and runs()[-1] == "set backup-days 7")
st3 = json.loads(json.dumps(ST)); st3["maint_busy"] = True; put_st(st3); lk = os.open(LOCK, os.O_RDWR); fcntl.flock(lk, fcntl.LOCK_EX); time.sleep(0.1)
req("disk.settings", sid, {"key": "x", "value": "1"})      # (캐시는 20초 — 락 표시는 도우미가 직접 본다)
gb = http("GET", "/disk", {"Cookie": CK}); chk("(h) 정비 락 중에는 버튼 숨김·안내", 'action="/disk/clean"' not in gb["body"] and "정비 작업" in gb["body"])
fcntl.flock(lk, fcntl.LOCK_UN); os.close(lk)
for p in (wp, hp):
    p.terminate()
    try: p.wait(5)
    except subprocess.TimeoutExpired: p.kill()
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
