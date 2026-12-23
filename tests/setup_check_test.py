#!/usr/bin/env python3
"""setup-check 시험. 실행: python3 -I kit/tests/setup_check_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 root(FS 접두)·가짜 docker·curl·systemctl·ss·ip·getent·ufw·점검 도구만 쓴다 — 실제 Docker·네트워크는 건드리지 않는다.
검증: 항목별 ✅/⬜/⚠/❔ 판정 · --json 스키마 · 모듈 미선택 시 항목 생략 · 읽기 전용(허용된 docker 하위 명령만, 파일 변화 없음) · 비밀 미출력 · 종료 코드."""
import sys; sys.dont_write_bytecode = True
import hashlib, json, os, shutil, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host/sbin/@@PFX@@-setup-check")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-sc-"); FR = os.path.join(TMP, "fr"); ST = os.path.join(FR, "state"); CALLS = os.path.join(FR, "calls.log")
src = open(SRC, encoding="utf-8").read()
TOOL = os.path.join(TMP, "tst-setup-check")
body = src.replace("@@PFX@@", "tst").replace('FS = ""', f'FS = "{FR}"').replace("if os.geteuid() != 0:", "if False:")
open(TOOL, "w", encoding="utf-8").write(body); os.chmod(TOOL, 0o755)
chk("시험 훅·환경변수 읽기·shell=True 없음", "os.environ" not in src and "getenv" not in src and "shell=True" not in src)

# 비밀(쪼갠 가짜) — 파일에 들어 있지만 출력 어디에도 나오면 안 된다
S_PG, S_SMTP, S_SFTP, S_TOTP = "PGPASS" + "FAKE001", "SMTPPW" + "FAKE002", "SFTPW" + "FAKE003", "TOTPSEC" + "FAKE004"
S_MAIL, S_DOC, S_ONB = "alice" + "@example.org", "DOCTORSECRET" + "005", "ONBTOKEN" + "006"
SECRETS = (S_PG, S_SMTP, S_SFTP, S_TOTP, S_MAIL, S_DOC, S_ONB, "alice-id-x")

def w(rel, text="", mode=0o644):
    if mode == 0o755 and not text.startswith("#!"): text = "#!/bin/sh\n" + text
    p = os.path.join(FR, rel); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, "w", encoding="utf-8").write(text); os.chmod(p, mode); return p
def st(name, text=""): w("state/" + name, text)

ALLOWED_DOCKER = ("inspect", "exec")
def build(modules, **site):
    shutil.rmtree(FR, ignore_errors=True); os.makedirs(ST)
    env = {"BRAND": "TestBrand", "DOMAIN": "example.org", "PORTAL_LABEL": "portal", "MODULES": modules, "SMB_TRANSPORTS": "quic:1443", "ADMIN_WEB_PORT": "8433", "MAIL_MODE": "smtp", "MEMBER_SSH_GATE": "1"}; env.update(site); env = {k: v for k, v in env.items() if v is not None}
    w("etc/tst/site.env", "".join(f"{k}={v}\n" for k, v in env.items()))
    w("usr/bin/docker", f'''#!/bin/sh
echo "docker $*" >> {CALLS}
case "$1" in
  inspect) f={ST}/ctr_$4; [ -e "$f" ] && cat "$f" || exit 1;;
  exec) [ "$3 $4" = "ollama list" ] && [ -e {ST}/ollama_list ] && cat {ST}/ollama_list || exit 1;;
  *) echo "FORBIDDEN docker $*" >> {CALLS}; exit 1;;
esac''', 0o755)
    w("usr/bin/curl", f'''#!/bin/sh
echo "curl $*" >> {CALLS}
for last; do :; done
case "$last" in
  https://portal.*) k=portal;; *:5678/*) k=n8n;; *:8080/*) k=files;; *:3001/*) k=kuma;; *:9090/*) k=cockpit;; *) k=other;;
esac
case "$*" in *"--unix-socket /run/tst-admin-web/web.sock"*) k=admin; case "$*" in *"Host: admin.example.org"*) ;; *) printf 421; exit 0;; esac;; esac   # 관리 화면(M4: 유닉스 소켓)은 허용된 Host 가 아니면 421
[ -e {ST}/http_$k ] && cat {ST}/http_$k || printf 000''', 0o755)
    w("usr/bin/systemctl", f'''#!/bin/sh
echo "systemctl $*" >> {CALLS}
[ "$1" = is-active ] && {{ for last; do :; done; [ -e {ST}/down_$last ] && exit 3; exit 0; }}
echo "FORBIDDEN systemctl $*" >> {CALLS}; exit 1''', 0o755)
    w("usr/bin/ss", f'echo "ss $*" >> {CALLS}\n[ "$1" = -lun ] && cat {ST}/ss_udp 2>/dev/null; [ "$1" = -ltn ] && cat {ST}/ss_tcp 2>/dev/null; exit 0', 0o755)
    w("usr/bin/ip", "echo '2: eth0    inet 192.168.0.5/24 brd 192.168.0.255 scope global eth0'", 0o755)
    w("usr/bin/getent", f'echo "getent $*" >> {CALLS}\n[ -e {ST}/getent ] && cat {ST}/getent || exit 2', 0o755)
    w("usr/sbin/ufw", f'echo "ufw $*" >> {CALLS}\n[ "$1" = status ] && [ -e {ST}/ufw ] && cat {ST}/ufw || exit 1', 0o755)
    w("usr/local/sbin/tst-doctor", f'echo "doctor $*" >> {CALLS}\ncat {ST}/doctor.json', 0o755)
    w("usr/local/sbin/tst-member-list", f'[ -e {ST}/members.json ] && cat {ST}/members.json || exit 1', 0o755)
    w("usr/local/sbin/tst-ssh-port", f'[ -e {ST}/sshport.json ] && cat {ST}/sshport.json || exit 1', 0o755)
    w("usr/local/sbin/tst-onboard-deliver", f'echo "onboard $*" >> {CALLS}\ncat {ST}/onboard.out; exit $(cat {ST}/onboard.rc)', 0o755)
    for rel, sec in (("opt/tst/config/env/postgres.env", S_PG), ("etc/tst/secrets/smtp.env", S_SMTP), ("opt/tst/compose/sftpgo/.env", S_SFTP), ("etc/tst/secrets/admin-totp", S_TOTP)): w(rel, f"SECRET={sec}\n", 0o600)
    w("etc/tst/agent-authorized_keys", "restrict,pty ssh-ed25519 AAAAFAKE alice-id-x\n\nrestrict,pty ssh-ed25519 AAAAFAKE2 k2\n")
    os.makedirs(os.path.join(FR, "srv/tst/backups/restic")); w("srv/tst/backups/restic/config", "x"); w("var/lib/tst/backup-last.status", "result=PASS\nrestic_repo_password=" + S_PG + "\n")
    w("state/doctor.json", json.dumps({"status": "pass", "warnings": 0, "checks": [{"status": "ok", "message": "성공 " + S_DOC}]}))
    w("state/members.json", json.dumps({"members": [{"id": "alice-id-x", "email": S_MAIL}]}))
    w("state/sshport.json", json.dumps({"consistent": True, "notes": []}))
    w("state/onboard.out", "채널 screen 정상 " + S_ONB + "\n"); w("state/onboard.rc", "0")
    for c in ("postgres", "n8n", "sftpgo", "kordoc", "markitdown", "crawl4ai", "crawl4ai-api", "tst-ollama", "uptime-kuma"): st("ctr_" + c, "healthy")
    for k in ("portal", "n8n", "files", "kuma", "cockpit", "admin"): st("http_" + k, "200" if k != "n8n" else "302")
    st("ollama_list", "NAME ID SIZE MODIFIED\nllama3:8b abc 4GB now\n")
    st("ss_udp", "UNCONN 0 0 0.0.0.0:1443 0.0.0.0:*\n"); st("getent", "192.168.0.5 STREAM smb.example.org\n")
    st("ufw", "Status: active\n\nTo Action From\n1443/udp ALLOW Anywhere\n")
    open(CALLS, "w").close()

def tree_hash():
    h = hashlib.sha256()
    for r, ds, fs in sorted(os.walk(FR)):
        if r.startswith(ST) or os.path.join(FR, "calls.log") == r: continue
        for f in sorted(fs):
            if f == "calls.log": continue
            p = os.path.join(r, f); h.update(p.encode()); h.update(open(p, "rb").read())
    return h.hexdigest()

def run(*args):
    r = subprocess.run([sys.executable, "-I", TOOL, *args], capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout, r.stderr
def js(*args):
    rc, out, err = run("--json", *args); return rc, json.loads(out), out + err
def sts(d): return {i["id"]: i["status"] for i in d["items"]}

ALL = "postgres caddy golden portal n8n files kordoc markitdown crawl4ai ollama uptime-kuma cockpit mail smb backup agent admin"

# ── ① 모두 정상: 완료 + 수동 항목만 → 종료 0 ──
build(ALL); h0 = tree_hash()
rc, d, raw = js(); s = sts(d)
chk("① 종료 코드 0(할 일·문제 없음, 수동 확인만 남음)", rc == 0 and d["summary"]["todo"] == 0 and d["summary"]["warn"] == 0 and d["summary"]["manual"] > 0)
chk("① JSON 스키마: version·brand·domain·summary·items", set(d) == {"version", "brand", "domain", "summary", "items"} and d["version"] == 1 and d["brand"] == "TestBrand" and d["domain"] == "example.org")
chk("① 항목 키 6개·상태는 4가지·id 중복 없음", all(set(i) == {"id", "group", "status", "title", "detail", "action"} and i["status"] in ("ok", "todo", "warn", "manual") for i in d["items"]) and len({i["id"] for i in d["items"]}) == len(d["items"]))
chk("① summary 합계 = 항목 수", sum(d["summary"].values()) == len(d["items"]))
for k in ("doctor", "portal", "first_member", "disk", "firewall", "ssh_port", "pg_container", "pg_password", "n8n_up", "files_up", "files_admin_pw", "kuma_up", "cockpit_up", "ollama_container", "ollama_models",
          "mail_conf", "admin_units", "admin_totp", "admin_up", "onboard_channels", "smb_dns", "smb_listen_1443", "smb_fw_1443", "agent_keys", "backup_repo", "backup_last", "kordoc_kordoc", "markitdown_markitdown", "crawl4ai_crawl4ai", "crawl4ai_crawl4ai-api"):
    chk(f"① {k} = ok", s.get(k) == "ok")
chk("① 근거 없는 항목은 ❔: n8n 소유자·Uptime Kuma 초기 설정·시험 메일·저장소 암호 서버 밖 보관", all(s.get(k) == "manual" for k in ("n8n_owner", "kuma_setup", "mail_test", "backup_offsite")))
chk("① 회원은 명수만(1명)", next(i for i in d["items"] if i["id"] == "first_member")["detail"] == "1명")
chk("① 읽기 전용: 운영 파일 트리 변화 없음·docker 는 inspect·exec 만·systemctl 은 is-active 만", tree_hash() == h0 and "FORBIDDEN" not in open(CALLS).read())
chk("① 관리 화면 응답은 유닉스 소켓으로 확인(M4 — TCP 8433 호출 없음)", "--unix-socket /run/tst-admin-web/web.sock" in open(CALLS).read() and ":8433" not in open(CALLS).read() and s.get("admin_up") == "ok")
chk("① 모든 docker 호출이 허용 하위 명령(inspect·exec)", all(l.split()[1] in ALLOWED_DOCKER for l in open(CALLS).read().splitlines() if l.startswith("docker ")))
chk("① 비밀 미출력(JSON): 가짜 비밀·이메일·회원 ID 0건", not any(x in raw for x in SECRETS))
rc, out, err = run(); chk("① 사람용 출력: 비밀 0건·아이콘·결과 줄·종료 0", rc == 0 and not any(x in out + err for x in SECRETS) and "✅" in out and "❔" in out and "결과: 완료" in out and "[n8n]" in out)

# ── ①-b 백업 보관 정책 항목(보관 도구의 status --json 을 읽는다) ──
chk("①-b 보관 도구가 없으면 항목 없음(옛 설치도 그대로)", "backup_retention" not in s)
for last, want in (({"result": "OK", "removed": "3", "kept": "3"}, "ok"), (None, "ok"), ({"result": "FAIL"}, "warn")):
    w("usr/local/sbin/tst-backup-retention", "echo '%s'" % json.dumps({"days": 30, "source": "기본값", "keep_last": 3, "tag": "tst-dr", "snapshots": 6, "problem": None, "last": last}), 0o755)
    rc, d, raw = js(); it = next((i for i in d["items"] if i["id"] == "backup_retention"), None)
    chk(f"①-b 마지막 정리 {last and last['result']} → {want}·보관 일수·스냅샷 수 표시", it is not None and it["status"] == want and "보관 30일(기본값)" in it["detail"] and "스냅샷 6개" in it["detail"])
    if want == "warn": chk("①-b 실패 항목에 다음 행동(run)", "tst-backup-retention run" in it["action"])

# ── ② 문제·할 일 판정 ──
build(ALL)
st("ctr_postgres", "unhealthy"); st("ctr_n8n", "starting"); os.remove(os.path.join(ST, "ctr_kordoc"))
os.remove(os.path.join(ST, "http_portal")); st("http_files", "503"); os.remove(os.path.join(FR, "opt/tst/config/env/postgres.env")); open(os.path.join(FR, "opt/tst/compose/sftpgo/.env"), "w").close()
w("state/members.json", json.dumps({"members": [{"id": "x", "email": S_MAIL}][:0]})); os.remove(os.path.join(FR, "etc/tst/secrets/admin-totp")); st("ollama_list", "NAME ID SIZE MODIFIED\n")
os.remove(os.path.join(FR, "etc/tst/secrets/smtp.env")); os.remove(os.path.join(FR, "etc/tst/agent-authorized_keys")); os.remove(os.path.join(FR, "srv/tst/backups/restic/config")); os.remove(os.path.join(FR, "var/lib/tst/backup-last.status"))
st("down_tst-admin-web"); st("ufw", "Status: inactive\n"); os.remove(os.path.join(ST, "ss_udp")); os.remove(os.path.join(ST, "getent"))
w("state/sshport.json", json.dumps({"consistent": False, "notes": ["포트 어긋남"]})); w("state/onboard.out", "실패: 채널 link " + S_ONB + "\n실패: 두 번째\n"); w("state/onboard.rc", "1")
w("state/doctor.json", json.dumps({"status": "fail", "warnings": 2, "checks": [{"status": "fail", "message": "실패 " + S_DOC}, {"status": "warn", "message": "경고"}, {"status": "warn", "message": "경고2"}]}))
st("http_admin", "000")
rc, d, raw = js(); s = sts(d); det = {i["id"]: i for i in d["items"]}
chk("② 종료 코드 3(할 일·문제 있음, 정보용)", rc == 3)
exp = {"doctor": "warn", "portal": "warn", "first_member": "todo", "firewall": "todo", "ssh_port": "warn", "pg_container": "warn", "pg_password": "warn", "n8n_up": "ok", "files_up": "warn", "files_admin_pw": "warn",
       "ollama_models": "todo", "mail_conf": "todo", "admin_units": "warn", "admin_totp": "todo", "admin_up": "warn", "onboard_channels": "warn", "smb_dns": "todo", "smb_listen_1443": "warn", "agent_keys": "todo",
       "backup_repo": "todo", "backup_last": "todo", "kordoc_kordoc": "warn"}
for k, v in exp.items(): chk(f"② {k} = {v}", s.get(k) == v)
chk("② 시작 중 컨테이너는 warn(n8n 컨테이너는 목록에 없음 → n8n_up 은 응답으로만 판정)", s.get("n8n_up") == "ok")
chk("② doctor 상세는 개수만(원문·가짜 비밀 없음)", det["doctor"]["detail"] == "실패 1 · 경고 2" and S_DOC not in raw)
chk("② 방화벽이 꺼져 있으면 SMB 방화벽 규칙 항목은 만들지 않음", "smb_fw_1443" not in s)
chk("② 문제 항목에는 다음 행동 명령(action)이 있다", all(det[k]["action"] for k in ("first_member", "admin_totp", "agent_keys", "mail_conf", "backup_last")) and "tst-admin-setup totp-enroll" in det["admin_totp"]["action"])
chk("② 비밀 미출력(문제 상태에서도): 가짜 비밀·이메일 0건", not any(x in raw for x in SECRETS))
rc, out, err = run(); chk("② 사람용 출력: ⬜·⚠ 와 → 안내, 비밀 0건", "⬜" in out and "⚠" in out and "→ sudo tst-admin-setup totp-enroll" in out and not any(x in out + err for x in SECRETS))

# ── ③ 모듈 미선택 시 항목 생략 ──
build("postgres caddy golden portal"); rc, d, raw = js(); s = sts(d)
chk("③ 선택하지 않은 모듈(n8n·files·ollama·mail·smb·agent·backup·admin 등) 항목 없음", not any(k.startswith(p) for k in s for p in ("n8n", "files", "kuma", "cockpit", "ollama", "mail", "smb", "agent", "backup", "admin", "kordoc", "markitdown", "crawl4ai")))
chk("③ 공통·postgres 항목은 있음", {"doctor", "portal", "first_member", "pg_container", "pg_password"} <= set(s))
chk("③ 호출 기록에 선택하지 않은 서비스 응답 확인 없음(5678·8080·3001·9090)", not any(p in open(CALLS).read() for p in (":5678", ":8080", ":3001", ":9090")))

# ── ④ --no-doctor: doctor 를 돌리지 않고 ❔ ──
build(ALL); rc, d, raw = js("--no-doctor")
chk("④ --no-doctor: doctor 항목 manual·doctor 도구 호출 0", sts(d)["doctor"] == "manual" and "doctor " not in open(CALLS).read())
build(ALL); js(); chk("④ 기본은 doctor --json 을 1회 호출", open(CALLS).read().count("doctor --json") == 1)

# ── ⑤ 자동 확인이 안 되는 것은 ❔ ──
build(ALL); os.remove(os.path.join(ST, "ufw")); os.remove(os.path.join(ST, "members.json")); os.remove(os.path.join(ST, "sshport.json")); os.remove(os.path.join(ST, "ollama_list")); st("getent", "203.0.113.9 STREAM smb\n")
rc, d, raw = js(); s = sts(d)
chk("⑤ ufw 없음·회원 목록 실패·ssh-port 실패·ollama 목록 실패·DNS 주소 불일치 → manual(추측하지 않음)", all(s[k] == "manual" for k in ("firewall", "first_member", "ssh_port", "ollama_models", "smb_dns")) and rc == 0)
build(ALL); w("state/doctor.json", "not json"); rc, d, raw = js(); chk("⑤ doctor 결과를 읽지 못하면 manual", sts(d)["doctor"] == "manual")
build(ALL, MAIL_MODE="n8n"); rc, d, raw = js(); chk("⑤ MAIL_MODE=n8n 이면 SMTP 파일 판정을 하지 않고 manual", sts(d)["mail_conf"] == "manual" and "mail_test" not in sts(d))
build(ALL); st("ufw", "Status: active\n\nTo Action From\n22/tcp ALLOW Anywhere\n"); rc, d, raw = js(); chk("⑤ 방화벽이 켜졌는데 SMB 포트 허용 규칙을 못 찾으면 todo", sts(d)["smb_fw_1443"] == "todo")

# ── ⑧ 회원 SSH 관문(1.17.1): 켜짐 ok, 키 없음·0 → warn 1줄 + 켜는 명령 ──
build(ALL); rc, d, raw = js(); chk("⑧ MEMBER_SSH_GATE=1 → ssh_gate ok", sts(d).get("ssh_gate") == "ok")
for val in (None, "0"):
    build(ALL, MEMBER_SSH_GATE=val); rc, d, raw = js(); it_ = next((i for i in d["items"] if i["id"] == "ssh_gate"), None)
    chk(f"⑧ MEMBER_SSH_GATE={val} → warn 1줄·켜는 명령", it_ is not None and it_["status"] == "warn" and "MEMBER_SSH_GATE=1" in it_["action"] and "--only 20" in it_["action"] and sum(1 for i in d["items"] if i["status"] == "warn") == 1)

# ── ⑦ 초기 비밀번호 만료(집계만 — 회원 이름 비출력): member-password 도구가 있을 때만 항목 ──
def pwtool(body): w("usr/local/sbin/tst-member-password", f'echo "pw $*" >> {CALLS}\n' + body, 0o755)
def pwjson(days, expired, due, imminent): return "cat <<'EOF'\n" + json.dumps({"days": days, "counts": {"expired": expired, "due": due, "imminent": imminent}, "members": {"alice-id-x": {"state": "expired"}}}) + "\nEOF"
build(ALL); rc, d, raw = js(); chk("⑦ 도구가 없는(옛) 설치는 초기 비밀번호 항목을 내지 않는다", "initial_password" not in sts(d))
build(ALL); pwtool(pwjson(7, 0, 0, 1)); rc, d, raw = js(); it_ = next(i for i in d["items"] if i["id"] == "initial_password")
chk("⑦ 만료 없음 → ok·기한·임박 수만 표시", it_["status"] == "ok" and "7일" in it_["detail"] and "1명" in it_["detail"] and rc == 0)
build(ALL); pwtool(pwjson(7, 1, 1, 0)); rc, d, raw = js(); it_ = next(i for i in d["items"] if i["id"] == "initial_password")
chk("⑦ 만료(잠금)·만료 대상이 있으면 todo·합계 2명·다음 행동", it_["status"] == "todo" and "2명" in it_["detail"] and "member-password" in it_["action"] and rc == 3)
chk("⑦ 회원 이름·ID 는 출력에 없다(집계만)", "alice-id-x" not in raw)
build(ALL); pwtool(pwjson(0, 0, 0, 0)); rc, d, raw = js(); chk("⑦ INITIAL_PASSWORD_DAYS=0 → ok(꺼짐)", sts(d)["initial_password"] == "ok" and "꺼짐" in next(i for i in d["items"] if i["id"] == "initial_password")["title"])
build(ALL); pwtool("exit 1"); rc, d, raw = js(); chk("⑦ 도구가 실패하면 manual(추측하지 않음)", sts(d)["initial_password"] == "manual")
build(ALL); pwtool(pwjson(7, 0, 0, 0)); h1 = tree_hash(); js(); chk("⑦ 읽기 전용(status --json 만 호출·파일 변화 없음)", tree_hash() == h1 and [l for l in open(CALLS).read().splitlines() if l.startswith("pw ")] == ["pw status --json"] * 1)

# ── ⑥ 사용법·오류 종료 코드 ──
build(ALL); rc, out, err = run("--bogus"); chk("⑥ 모르는 옵션 → 종료 2·사용법(표준 오류)", rc == 2 and "사용:" in err and out == "")
os.remove(os.path.join(FR, "etc/tst/site.env")); rc, out, err = run(); chk("⑥ 설치되지 않음(site.env 없음) → 종료 1", rc == 1 and "설치되지 않았습니다" in err)
rc = subprocess.run([sys.executable, "-I", SRC.replace("@@PFX@@", "@@PFX@@")], capture_output=True).returncode
chk("⑥ root 가 아니면 종료 1(원본 그대로 실행)", rc == 1 if os.geteuid() != 0 else True)

shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
