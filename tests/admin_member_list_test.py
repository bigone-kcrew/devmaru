#!/usr/bin/env python3
"""member-list 시험(T7). 실행: python3 -I kit/tests/admin_member_list_test.py  (표준 라이브러리만, /tmp 아래만 쓴다)
가짜 id·가짜 docker(호출 기록)·가짜 회원 홈·가짜 메타로 JSON 스키마를 확인한다. 실제 docker 는 T18(VM)."""
import sys; sys.dont_write_bytecode = True
import json, os, re, shutil, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "kit/tree/host/sbin/@@PFX@@-member-list")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

TMP = tempfile.mkdtemp(prefix="tst-ml-"); os.chmod(TMP, 0o755)
TOOL = os.path.join(TMP, "tst-member-list"); open(TOOL, "w", encoding="utf-8").write(open(SRC, encoding="utf-8").read().replace("@@PFX@@", "tst")); os.chmod(TOOL, 0o755)
USERS, META, ENVF, LOG, FLAG, OB, SEC = (os.path.join(TMP, x) for x in ("users", "meta", "dev-container.env", "docker.log", "flag", "onb", "sec"))
os.makedirs(USERS); os.makedirs(META); os.makedirs(OB); os.makedirs(SEC)
for u, fs in (("alice", ("README.md", "pairing-url.txt", "pairing.json")), ("bob", ("README.md",)), ("dora", ("README.md", "pairing.png"))):
    os.makedirs(os.path.join(OB, u)); [open(os.path.join(OB, u, f), "w").close() for f in fs]
open(os.path.join(SEC, "alice.password"), "w").write("not-read-" + "me")
os.symlink("/etc", os.path.join(OB, "erin"))      # 온보딩 폴더가 심볼릭 링크면 «폴더 없음»
GOLD, OLDID = "sha256:" + "a" * 64, "sha256:" + "b" * 64
TITLE = "secret-" + "conversation-title"      # 가짜 tmux 세션 이름(도구가 이름을 요청하면 이것이 출력에 새어 나온다)
for u in ("alice", "bob", "carol", "dora", "erin", "frank", "ghost_no_account", ".hidden", "Bad_Name"): os.makedirs(os.path.join(USERS, u))
open(os.path.join(USERS, "afile"), "w").close()
open(ENVF, "w").write(f"# 가짜\nUSER_ROOT_BASE={USERS}\nGOLDEN_IMAGE=tst-dev:1.0\nOTHER='x y'\n")
def w(name, text): open(os.path.join(META, name), "w", encoding="utf-8").write(text)
w("alice.json", json.dumps({"username": "alice", "email": "alice@example.org", "created_at": "2026-11-01T09:30:00Z"}))
w("alice.limits", "DEV_MEMORY_LIMIT=8g\nDEV_CPU_LIMIT=3.5\nDEV_MEMORY_SWAP=4g; rm -rf /\n# 주석\nEVIL=1\n")
w("bob.json", json.dumps({"username": "bob", "email": "bob@example.org", "created_at": "2026-11-02T00:00:00Z"})); w("bob.suspended", "")
w("carol.json", json.dumps({"username": "carol", "email": "not an email", "created_at": "yesterday"}))
w("erin.json", json.dumps({"username": "erin", "email": "erin@example.org", "created_at": "2026-11-03T00:00:00Z"}))
w("frank.json", "{not json"); os.symlink("/etc/hostname", os.path.join(META, "dora.json")); os.symlink("/etc/hostname", os.path.join(META, "dora.limits"))
BIN = os.path.join(TMP, "bin"); os.makedirs(BIN)
def stub(name, body): p = os.path.join(BIN, name); open(p, "w").write("#!/bin/sh\n" + body + "\n"); os.chmod(p, 0o755); return p
ID = stub("id", f'case "$2" in alice|bob|carol|dora|erin|frank) case "$1" in -u) echo 1001;; -g) echo 2002;; esac;; *) exit 1;; esac')
DOCKER = stub("docker", f'''echo "docker $*" >> {LOG}
case "$1" in
  version) [ -e {FLAG}.down ] && exit 1; echo 27.0;;
  image) echo {GOLD};;
  container) [ -e {FLAG}.down ] && exit 1; n="$5"
    case "$n" in dev-alice) echo "running {GOLD}";; dev-bob) echo "exited {OLDID}";; dev-dora) echo "running {OLDID}";; dev-erin) echo "running {GOLD}";; dev-frank) echo "paused {GOLD}";; *) exit 1;; esac;;
  exec) n="$2"; case "$*" in *"-F x"*) f=x;; *) f={TITLE};; esac
    case "$n" in dev-alice) echo $f; echo $f; echo $f;; dev-dora) exit 1;; dev-erin) exit 125;; esac;;
esac
exit 0''')

def run(*extra):
    r = subprocess.run([sys.executable, "-I", TOOL, "--users-root", USERS, "--meta-dir", META, "--env-file", ENVF, "--onboarding-dir", OB, "--secrets-dir", SEC, "--docker", DOCKER, "--id-bin", ID] + list(extra), capture_output=True, text=True)
    return r
r = run(); d = json.loads(r.stdout); m = {x["id"]: x for x in d["members"]}
chk("종료 0·최상위 키는 members", r.returncode == 0 and list(d) == ["members"])
chk("회원 = 홈 폴더 ∩ id 성공(계정 없는 폴더·점 폴더·규칙 밖 이름·일반 파일 제외)", sorted(m) == ["alice", "bob", "carol", "dora", "erin", "frank"])
KEYS = {"id", "email", "created", "state", "container", "image", "tmux", "limits", "suspended", "onboarding"}
chk("모든 행이 정확히 10개 키", all(set(x) == KEYS for x in d["members"]))
a = m["alice"]
chk("alice: 이메일·생성일·실행·CURRENT·tmux 3", (a["email"], a["created"], a["state"], a["container"], a["image"], a["tmux"], a["suspended"]) == ("alice@example.org", "2026-11-01T09:30:00Z", "running", "dev-alice", "CURRENT", 3, False))
chk("한도: 유효한 값만(주입·모르는 키 무시), 키 이름 memory/swap/cpus", a["limits"] == {"memory": "8g", "cpus": "3.5"})
b = m["bob"]
chk("bob: 정지 컨테이너·OLD·tmux null(실행 중 아님)·정지 표시·한도 없음 null", (b["state"], b["image"], b["tmux"], b["suspended"], b["limits"]) == ("exited", "OLD", None, True, None))
c = m["carol"]
chk("carol: 컨테이너 없음 → state missing·image null·tmux null, 이메일·생성일 형식 불량은 null", (c["state"], c["image"], c["tmux"], c["email"], c["created"]) == ("missing", None, None, None, None))
chk("dora: tmux 서버 없음(종료 1) → 0 · 메타·한도가 심볼릭 링크면 null", (m["dora"]["tmux"], m["dora"]["email"], m["dora"]["limits"]) == (0, None, None))
chk("erin: docker exec 가 실패(125) → tmux 만 null, 나머지는 정상", (m["erin"]["tmux"], m["erin"]["state"], m["erin"]["email"]) == (None, "running", "erin@example.org"))
chk("frank: 메타 JSON 깨짐 → email·created null, 나머지 정상(paused)", (m["frank"]["email"], m["frank"]["created"], m["frank"]["state"]) == (None, None, "paused"))
chk("온보딩: alice 는 파일 2개·초기 비밀번호 대기, bob 은 봉인됨, dora 는 파일 1개", (m["alice"]["onboarding"], m["bob"]["onboarding"], m["dora"]["onboarding"]) == ({"dir": True, "files": 2, "sealed": False, "password_pending": True}, {"dir": True, "files": 0, "sealed": True, "password_pending": False}, {"dir": True, "files": 1, "sealed": False, "password_pending": False}))
chk("온보딩: 폴더가 없거나 심볼릭 링크면 dir false·sealed false", m["carol"]["onboarding"] == {"dir": False, "files": 0, "sealed": False, "password_pending": False} and m["erin"]["onboarding"]["dir"] is False)
chk("초기 비밀번호 파일 내용이 출력에 0건", "not-read-" + "me" not in r.stdout)
chk("tmux 세션 이름이 출력에 0건", TITLE not in r.stdout and TITLE not in r.stderr)
log = open(LOG).read()
chk("tmux 는 고정 형식 -F x 로만 부르고 이름 형식(#S)·member-tmux-status 를 쓰지 않음", "tmux list-sessions -F x" in log and "#S" not in log and "tmux-status" not in log)
inspects = [l for l in log.splitlines() if " inspect " in l]
chk("docker inspect 는 전부 필드 지정(-f)이고 logs·전체 inspect 없음", inspects and all(" -f " in l for l in inspects) and "docker logs" not in log and not re.search(r"inspect (?!-f|.* -f )", log))
chk("exec 는 회원 uid/gid·HOME 고정 인자(셸 문자열 없음)", "setpriv --reuid=1001 --regid=2002 --init-groups -- env HOME=/home/alice USER=alice LOGNAME=alice tmux" in log)
chk("인자 없는 실행과 --json 이 같은 JSON", run("--json").stdout == r.stdout)
chk("출력은 한 줄 ASCII JSON", r.stdout.count("\n") == 1 and r.stdout.isascii())

# 소스 일부 실패: docker 데몬이 죽었으면 state·image·tmux 는 null(없음으로 오해하지 않는다), 메타·한도·정지는 그대로
open(FLAG + ".down", "w").close()
r2 = run(); m2 = {x["id"]: x for x in json.loads(r2.stdout)["members"]}
chk("docker 중단: 종료 0·회원 6명 유지", r2.returncode == 0 and len(m2) == 6)
chk("docker 중단: state·tmux 는 null, missing 아님", all(x["state"] is None and x["tmux"] is None for x in m2.values()))
chk("docker 중단: 메타·한도·정지 표시는 정상", m2["alice"]["email"] == "alice@example.org" and m2["alice"]["limits"] == {"memory": "8g", "cpus": "3.5"} and m2["bob"]["suspended"] is True)
os.remove(FLAG + ".down")
# Golden 포인터를 못 읽으면 image 만 null
open(ENVF, "w").write(f"USER_ROOT_BASE={USERS}\n")
m3 = {x["id"]: x for x in json.loads(run().stdout)["members"]}
chk("Golden 포인터 없음: image 만 null, 상태는 정상", all(x["image"] is None for x in m3.values()) and m3["alice"]["state"] == "running")
# 홈 폴더 목록을 못 읽으면 실패(빈 목록으로 오해하지 않게)
r4 = run("--users-root", os.path.join(TMP, "nope"))
chk("회원 홈 폴더가 없으면 종료 1·표준 출력 없음", r4.returncode == 1 and r4.stdout == "" and "실패" in r4.stderr)
r5 = subprocess.run([sys.executable, "-I", TOOL, "--users-root", USERS, "--meta-dir", META, "--env-file", ENVF, "--docker", DOCKER, "--id-bin", ID, "--x"], capture_output=True, text=True)
chk("모르는 인자는 거부", r5.returncode == 2)
shutil.rmtree(TMP, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
