#!/usr/bin/env python3
"""golden-auto 모듈 시험(1) — 컨트롤러 <접두어>-golden-auto 와 판정 도구 <접두어>-member-busy 를 렌더(접두어 tst)해 모듈로 읽고,
가짜 원클릭(golden shim)·회원 갱신·docker·웹훅·메일로 흐름 전체를 돌린다. 시각은 고정(일요일 01:10, 서버 시간대 Asia/Seoul 가정).
운영 파일·서버·네트워크를 쓰지 않는다. root 불필요.   실행: python3 -I kit/tests/golden_auto_test.py
VM·실서버에서만 확인되는 것: systemd 타이머 실제 발화·KillMode=mixed 신호 전달, 실제 RC 빌드·승격, Paseo 세션 복구(회원 컨테이너 다시 만들기 뒤)."""
import sys; sys.dont_write_bytecode = True
import contextlib, fcntl, importlib.machinery, importlib.util, io, json, os, shutil, signal, tempfile, threading, time, urllib.error

os.environ["TZ"] = "Asia/Seoul"; time.tzset()
HERE = os.path.dirname(os.path.abspath(__file__)); KIT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(KIT, "lib"))
import devmaru_render as RD      # noqa: E402

TMP = tempfile.mkdtemp(prefix="ga-ctl."); P = [0, 0]
SRC = os.path.join(TMP, "src"); OUT = os.path.join(TMP, "out")
os.makedirs(SRC + "/host/sbin")
for n in ("@@PFX@@-golden-auto", "@@PFX@@-member-busy"):
    shutil.copy(os.path.join(KIT, "tree/host/sbin", n), SRC + "/host/sbin/" + n)
left, bad = RD.render_tree(SRC, OUT, RD.values(dict(PFX="tst", BRAND="Tst", DOMAIN="example.org")))
CTL = OUT + "/host/sbin/tst-golden-auto"; BUSY = OUT + "/host/sbin/tst-member-busy"
SUN_0110 = time.mktime((2026, 12, 20, 1, 10, 0, 0, 0, -1))      # 2026-12-20 은 일요일
H = 3600; D = 86400


def T(name, ok):
    P[0 if ok else 1] += 1
    print("  %s %s" % ("통과" if ok else "실패", name))


def wexe(path, text):
    open(path, "w").write(text); os.chmod(path, 0o755); return path


def load(path, name):
    ld = importlib.machinery.SourceFileLoader(name, path)
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, ld)); ld.exec_module(m); return m


print("== 0. 렌더·문법·공개 검사 단어")
T("렌더: 미해결 토큰 없음 · 문법 오류 없음", not left and not bad)
src_all = open(CTL).read() + open(BUSY).read()
T("접두어 경로: /var/lib/tst/golden-auto · /etc/tst/golden-auto · tst-dev 태그", all(x in src_all for x in ("/var/lib/tst/golden-auto", "/etc/tst/golden-auto", "^tst-dev:", "/var/lib/tst/member-busy")))

BIN = os.path.join(TMP, "bin"); os.makedirs(BIN)
DB = os.path.join(TMP, "docker.json")
wexe(BIN + "/docker", r'''#!/usr/bin/env python3
"""가짜 docker — FAKE_DOCKER_DB(JSON) 상태로 답하고 호출을 calls 에 적는다"""
import json, os, sys
DB = os.environ["FAKE_DOCKER_DB"]; db = json.load(open(DB)); a = sys.argv[1:]; db.setdefault("calls", []).append(a)
def done(rc=0, out=""):
    json.dump(db, open(DB, "w"), indent=1)
    if out: print(out)
    sys.exit(rc)
def fmt(args):
    for i, x in enumerate(args):
        if x in ("--format", "-f") and i + 1 < len(args): return args[i + 1]
def plain(args):
    v = fmt(args); return [x for x in args if not x.startswith("-") and x != v]
C = db.setdefault("containers", {}); IM = db.setdefault("images", {}); cmd = a[0] if a else ""
if cmd == "image" and a[1] == "inspect":
    n = plain(a[2:])[0]
    if n in IM: done(0, IM[n])
    done(1)
if cmd == "inspect":
    f = fmt(a[1:]); out = []
    for n in plain(a[1:]):
        c = C.get(n) or next((x for x in C.values() if x.get("id") == n), None)
        if c is None: done(1)
        out.append({"{{.State.Status}}": c["status"], "{{.Image}}": c["image"]}[f])
    done(0, "\n".join(out))
if cmd == "top":
    n = a[1]
    if n not in C or C[n]["status"] != "running" or n not in db.get("top", {}): done(1)
    done(0, db["top"][n])
if cmd == "ps":
    if "-aq" in a: done(0, "\n".join(c["id"] for c in C.values()))
    done(0, "\n".join(n for n, c in C.items() if c["status"] == "running"))
if cmd == "images":
    done(0, "\n".join("%s %s" % (t, i) for t, i in IM.items() if t.startswith(a[-1] + ":") or db.get("images_all")))
if cmd == "rmi":
    t = a[1]
    if t not in IM: done(1)
    iid = IM[t]
    if sum(1 for v in IM.values() if v == iid) == 1 and any(c["image"] == iid for c in C.values()): done(1)
    del IM[t]; done()
done(2)
''')
os.environ.update(PATH=BIN + ":" + os.environ["PATH"], FAKE_DOCKER_DB=DB, GA_TEST="1")
G = os.path.join(TMP, "g")

# 가짜 golden shim: 동작은 G/ 의 파일로 정한다(킷 golden-update-all 과 같은 출력 형식: [N/5] 단계 줄 · 중단: · RESULT:)
wexe(os.path.join(TMP, "shim"), r'''#!/bin/bash
G=%s
echo "$*" >> $G/shim.log
case "$1 $2" in
  "check --json") cat $G/check.json;;
  "update-all --yes") cp "$4" $G/pins-seen.json; echo "GITHUB_TOKEN=${GITHUB_TOKEN:-}" > $G/ua-env
     case $(cat $G/uamode) in
       promote) echo "[1/5] 사전 확인"; echo "[4/5] 승격"; echo "GOLDEN_IMAGE=tst-dev:1.5.1" > $G/pointer
                echo '{"from":"tst-dev:1.5.0","to":"tst-dev:1.5.1"}' > $G/gu/last-promote.json; echo "[5/5] 회원 컨테이너 갱신 건너뜀(--no-members)"; echo "RESULT: DONE";;
       stop5) echo "중단: ⑤ RC·selftest·canary·승격 PASS — selftest 실패(종료 코드 3)"; echo "RESULT: STOPPED ⑤"; exit 3;;
       stop1) echo "중단: ① ★major·평가 관문(손 항목은 보류) — 고정 목록과 다름"; echo "RESULT: STOPPED ①"; exit 3;;
       old) echo "사용: ..."; exit 2;;
     esac;;
esac
''' % G)
wexe(os.path.join(TMP, "mua"), r'''#!/bin/bash
G=%s
echo "$*" >> $G/mua.log
if [ "$1" = --check ]; then echo "  members:   3"; echo "  busy:      1"; echo "  outdated:  $(cat $G/outdated)"; echo "  current:   1"; exit 0; fi
for u in $(cat $G/waiting); do echo "Waiting (busy, not touched): $u"; done
echo "Updated: $(cat $G/updated)"
[ -e $G/drop ] && python3 -c "import json,os;d=json.load(open(os.environ['FAKE_DOCKER_DB']));d['containers']['dev-bob']['status']='exited';json.dump(d,open(os.environ['FAKE_DOCKER_DB'],'w'))"
exit $(cat $G/muarc)
''' % G)
wexe(os.path.join(TMP, "mail"), '#!/bin/bash\n{ echo "ARGS $*"; cat; echo; } >> %s/mail.log\nexit $(cat %s/mailrc 2>/dev/null || echo 0)\n' % (G, G))
open(os.path.join(TMP, "rc.py"), "w").write('AUTO = {"Claude Code": [], "Codex": [], "Paseo": [], "pnpm": [], "Bun": [], "XlsxWriter": []}\n')

NPM = {"https://registry.npmjs.org/@openai%2fcodex": {"time": {"0.2.1": "2026-12-15T00:00:00.000Z"}, "versions": {"0.2.1": {}}},
       "https://registry.npmjs.org/@anthropic-ai%2fclaude-code": {"time": {"2.2.0": "2026-12-19T15:00:00.000Z"}, "versions": {"2.2.0": {}}},
       "https://registry.npmjs.org/@getpaseo%2fcli": {"time": {"0.22.1": "2026-12-14T00:00:00Z"}, "versions": {"0.22.1": {}}},
       "https://registry.npmjs.org/pnpm": {"time": {"10.1.1": "2026-12-01T00:00:00Z"}, "versions": {"10.1.1": {"deprecated": "broken"}}},
       "https://api.github.com/repos/oven-sh/bun/releases/latest": {"tag_name": "bun-v1.4.3", "published_at": "2026-12-01T00:00:00Z"},
       "https://api.github.com/rate_limit": {"resources": {"core": {"remaining": 60}}},
       "https://pypi.org/pypi/XlsxWriter/3.3.0/json": {"info": {"yanked": False}, "urls": [{"upload_time_iso_8601": "2026-12-01T01:02:03.456789Z"}]}}
UP = [{"name": "Codex", "state": "new", "pinned": "0.2.0", "latest": "0.2.1"},               # 숙성 5일 → 채택
      {"name": "Claude Code", "state": "new", "pinned": "2.1.9", "latest": "2.2.0"},         # 마이너지만 10시간 → 숙성 대기
      {"name": "Paseo", "state": "new", "pinned": "0.21.5", "latest": "0.22.1"},             # 0.x 마이너 → 평가 관문(PASEO_EVALUATED)
      {"name": "pnpm", "state": "new", "pinned": "10.1.0", "latest": "10.1.1"},              # deprecated → 건너뜀
      {"name": "Bun", "state": "new", "pinned": "1.4.2", "latest": "1.4.3"},                 # GitHub 태그 bun-v → 채택
      {"name": "XlsxWriter", "state": "new", "pinned": "3.2.9", "latest": "3.3.0"},          # PyPI → 채택
      {"name": "Vercel", "state": "major", "pinned": "50.1.0", "latest": "51.0.0"},          # ★major → 건너뜀
      {"name": "glab", "state": "new", "pinned": "1.140.0", "latest": "1.141.0"},            # 손 핀 → 건너뜀
      {"name": "ui-ux-pro-max", "state": "moved", "pinned": "a", "latest": "b"}]
SENT = []
GH = {"remaining": 60}


def setup(**kw):
    """새 환경 + 새 모듈. kw 로 기본값을 바꾼다"""
    if os.path.exists(G):
        shutil.rmtree(G)
    os.makedirs(G + "/gu"); os.makedirs(G + "/conf/veto.d")
    files = {"check.json": json.dumps({"current": {}, "upstream": kw.get("up", UP)}), "uamode": kw.get("uamode", "promote"),
             "pointer": "GOLDEN_IMAGE=tst-dev:1.5.0\n", "outdated": "2", "waiting": "alice", "updated": "1", "muarc": "0",
             "mins.conf": "PASEO_EVALUATED=%s\n" % kw.get("evaluated", "0.21.5"), "Dockerfile": "ARG DEPS_MIN_AGE_HOURS=%s\n" % kw.get("age", 48), "meminfo": "MemTotal:       32000000 kB\nMemAvailable:   21540732 kB\n",
             "conf/golden-auto.conf": kw.get("conf", "NOTIFY_EMAIL=\nMEM_START_GIB=0\nMEM_ABORT_GIB=0\n")}
    files.update(kw.get("files", {}))
    for k, v in files.items():
        open(os.path.join(G, k), "w").write(v)
    json.dump({"images": {"tst-dev:1.4.8": "sha256:A", "tst-dev:1.4.9": "sha256:B", "tst-dev:1.5.0": "sha256:C", "tst-dev:1.5.0-rc1": "sha256:C",
                          "tst-dev:1.5.1-rc1": "sha256:D", "tst-dev:1.5.1": "sha256:E", "other/tool:keep": "sha256:Z"},
               "containers": {"dev-alice": {"id": "c1", "image": "sha256:C", "status": "running"}, "dev-bob": {"id": "c2", "image": "sha256:C", "status": "running"}}},
              open(DB, "w"))
    m = load(CTL, "ga")
    m.STATE, m.CONF, m.NOTIFY_CFG, m.LOCK, m.MAIL = G + "/state", G + "/conf", G + "/notify.json", G + "/lock", TMP + "/mail"
    m.GOLDEN, m.RC_SRC, m.MUA, m.MINS, m.POINTER, m.GU = TMP + "/shim", TMP + "/rc.py", TMP + "/mua", G + "/mins.conf", G + "/pointer", G + "/gu"
    m.OWNER_UID, m.POLL, m.MEMINFO, m.DOCKERFILE = os.getuid(), 0.05, G + "/meminfo", G + "/Dockerfile"
    json.dump(kw.get("notify", {"notify_url": "http://127.0.0.1:5678/webhook/ops", "notify_token_file": G + "/tok"}), open(G + "/notify.json", "w"))
    open(G + "/tok", "w").write("시험값")
    clock = [kw.get("t", SUN_0110)]
    m.now = lambda: clock[0]
    m.sleep = lambda s: clock.__setitem__(0, clock[0] + s)
    NPM["https://api.github.com/rate_limit"]["resources"]["core"]["remaining"] = kw.get("gh", 60)
    m.http_json = lambda url: NPM[url] if url in NPM else (_ for _ in ()).throw(OSError("없음"))
    del SENT[:]

    def post(url, tok, text):
        if os.path.exists(G + "/notify-fail"):
            raise OSError("웹훅 꺼짐")
        SENT.append(text)
    m.post = post
    m._clock = clock
    os.environ.pop("GITHUB_TOKEN", None)
    return m


def call(m, *argv):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        rc = m.main(list(argv))
    return rc, out.getvalue()


def st(m):
    return json.load(open(m.STATE + "/state.json"))


def rd(n):
    p = os.path.join(G, n)
    return open(p).read() if os.path.exists(p) else ""


at = lambda h, mi: time.mktime((2026, 12, 20, h, mi, 0, 0, 0, -1))

print("== 1. 시간 창·멈춤 조건(HOLD·veto.d)")
m = setup()
T("창: 00:40 안 · 00:39 밖 · 04:24 안 · 04:25 밖", m.in_window(at(0, 40)) and not m.in_window(at(0, 39)) and m.in_window(at(4, 24)) and not m.in_window(at(4, 25)))
T("veto.d 비었음 → None", m.veto() is None)
open(G + "/conf/veto.d/site", "w").write("reason=주말 색인\nexpires=%d\n" % (SUN_0110 + 3 * H))
T("VETO expires 가 미래 → 유효(사유 포함)", "주말 색인" in (m.veto() or ""))
open(G + "/conf/veto.d/site", "w").write("reason=x\nexpires=%d\n" % (SUN_0110 - 60))
T("VETO 만료 → 무시", m.veto() is None)
open(G + "/conf/veto.d/site", "w").write("expires=내일\n")
T("VETO expires 가 숫자가 아니면 유효(보수적)", "읽지 못해" in (m.veto() or ""))
open(G + "/conf/veto.d/site", "w").write("")
T("VETO 내용 없음(expires 없음) → 있기만 해도 유효", (m.veto() or "").startswith("VETO site"))
os.remove(G + "/conf/veto.d/site"); os.symlink(G + "/nowhere", G + "/conf/veto.d/linked")
T("veto.d 의 깨진 링크(다른 시스템의 VETO 파일을 가리킴) → 못 읽으니 유효", "linked" in (m.veto() or ""))
open(G + "/nowhere", "w").write("expires=%d\n" % (SUN_0110 - 1))
T("링크 대상의 expires 가 지났으면 무효", m.veto() is None)

print("== 2. HOLD·VETO·디스크·창 밖")
m = setup(); open(G + "/conf/HOLD", "w").write("")
rc, out = call(m, "run")
T("HOLD → 종료 0 · «이번 주 실행 안 함» 정보 한 줄 · 원클릭 안 부름 · 하트비트용 기록", rc == 0 and len(SENT) == 1 and "정보] 이번 주 실행 안 함 — HOLD" in SENT[0]
  and rd("shim.log") == "" and st(m)["last_weekly_result"] == "skipped")
m = setup(); open(G + "/conf/veto.d/x", "w").write("reason=y\nexpires=%d\n" % (SUN_0110 + H))
rc, out = call(m, "run")
T("VETO → 실행 안 함(정보)", rc == 0 and "VETO x" in SENT[0] and rd("shim.log") == "")
m = setup(); m.MIN_FREE_GIB = 10 ** 9
rc, out = call(m, "run")
T("루트 여유 부족 → 긴급 · 종료 3 · 원클릭 안 부름", rc == 3 and "긴급] 루트 여유" in SENT[0] and rd("shim.log") == "")
m = setup(t=at(14, 0))
rc, out = call(m, "run")
T("창 밖(14:00) 수동 실행 → 종료 3 · 아무것도 안 부름", rc == 3 and rd("shim.log") == "" and not SENT)

print("== 3. 주간 흐름 전체(정상)")
m = setup()
rc, out = call(m, "run")
pins = json.loads(rd("pins-seen.json") or "{}")
T("종료 0 · 상태 done", rc == 0 and st(m)["run"]["status"] == "done")
T("채택 = 숙성 48시간(Dockerfile ARG) 지난 AUTO 패치·마이너만(Codex·Bun·XlsxWriter)", pins == {"Codex": "0.2.1", "Bun": "1.4.3", "XlsxWriter": "3.3.0"})
sk = " ".join(st(m)["run"]["skipped"])
T("건너뜀: ★major·손 핀·deprecated·Paseo 평가 전(NEEDS_HUMAN)", all(x in sk for x in ("Vercel", "★major", "glab", "손 핀", "pnpm", "deprecated", "Paseo 0.22.1", "NEEDS_HUMAN")))
T("숙성 대기: Claude Code 2.2.0(10시간)", any("Claude Code 2.2.0" in a for a in st(m)["run"]["aging"]))
sl = rd("shim.log").splitlines()
T("순서: check --json --refresh → update-all --yes --pin-file <pins> --no-members", [ln.split(" /")[0] for ln in sl] == ["check --json --refresh", "update-all --yes --pin-file"]
  and sl[-1].endswith("--no-members"))
dl = rd("mua.log").split()
T("회원 갱신: --skip-busy --deadline <오늘 04:20>", dl[:2] == ["--skip-busy", "--deadline"] and int(dl[2]) == int(at(4, 20)))
T("대기 회원은 state(0600)에만 이름으로 · 알림·감사 기록에는 이름 없음", "alice" in st(m)["members"]["waiting"]
  and not any("alice" in s for s in SENT) and "alice" not in open(m.STATE + "/audit.jsonl").read())
lv = [s.split("]")[0].split("·")[1] for s in SENT]
T("알림: 정보(시작) · 주의(건너뜀) · 정보(완료 요약)", lv == ["정보", "주의", "정보"] and "승격 1.5.0 → 1.5.1" in SENT[-1] and "회원 갱신 1명" in SENT[-1])
T("승격 기록·점검 정상", st(m)["run"]["promoted"]["to"] == "tst-dev:1.5.1" and st(m)["last_check"]["ok"] is True)
T("상태·감사·로그 파일 0600 · 폴더 0700", all(oct(os.stat(p).st_mode & 0o777) == "0o600" for p in (m.STATE + "/state.json", m.STATE + "/audit.jsonl", m.STATE + "/pins.json"))
  and oct(os.stat(m.STATE).st_mode & 0o777) == "0o700" and all(oct(os.stat(m.STATE + "/logs/" + f).st_mode & 0o777) == "0o600" for f in os.listdir(m.STATE + "/logs")))
T("웹훅 토큰 값이 상태·감사·출력 어디에도 없음", "시험값" not in out + rd("state/state.json") + rd("state/audit.jsonl"))
T("메일 주소가 없으면 메일 도구를 부르지 않음", rd("mail.log") == "")
m = setup(evaluated="0.22.1")
rc, out = call(m, "run")
T("Paseo 새 판 = PASEO_EVALUATED(사람이 평가함) → Paseo 0.22.1 도 채택", json.loads(rd("pins-seen.json"))["Paseo"] == "0.22.1")
m = setup(conf="NOTIFY_EMAIL=ops@example.org\n")
rc, out = call(m, "run")
ml = rd("mail.log")
T("NOTIFY_EMAIL 이 있으면 알림마다 메일(notice --email --subject 등급)", ml.count("ARGS notice --email ops@example.org --subject Golden 자동 업데이트") == len(SENT) == 3
  and "주의" in ml and "[Golden 자동·정보] 완료" in ml)
m = setup(conf="NOTIFY_EMAIL=ops@example.org\n", notify={}, files={"mailrc": "1"})
rc, out = call(m, "run")
T("웹훅 없음 + 메일 실패 → 흐름은 끝까지 · 감사 기록에 mail_error", rc == 0 and st(m)["run"]["status"] == "done" and '"mail_error": "종료 코드 1"' in rd("state/audit.jsonl"))
m = setup(); os.makedirs(G + "/conf", exist_ok=True); open(G + "/conf/github.token", "w").write("tok-시험"); os.chmod(G + "/conf/github.token", 0o600)
m.gh_token = lambda: "tok-시험"
rc, out = call(m, "run")
T("github.token 이 있으면 원클릭에 GITHUB_TOKEN 으로 넘김(golden check·rc 가 읽음) · 출력에는 값 없음", rd("ua-env").strip() == "GITHUB_TOKEN=tok-시험" and "tok-시험" not in out)
os.environ.pop("GITHUB_TOKEN", None)

print("== 4. 멈춤·실패")
m = setup(uamode="stop5")
rc, out = call(m, "run")
T("원클릭 ⑤ 실패(RC·selftest·canary·승격 FAIL) → 긴급 · 종료 1 · 회원 갱신 안 함", rc == 1 and any("긴급] promote 단계: 원클릭 실패" in s for s in SENT) and rd("mua.log") == "")
m = setup(uamode="stop1")
rc, out = call(m, "run")
T("원클릭 ① 멈춤(목록과 다름) → 주의 · 종료 3", rc == 3 and any("주의] promote 단계: 원클릭 멈춤" in s for s in SENT))
m = setup(uamode="old")
rc, out = call(m, "run")
T("--pin-file 을 모르는 옛 원클릭(사용법·종료 2) → 긴급 · 포인터 그대로", rc == 1 and any("원클릭 실패(종료 코드 2)" in s for s in SENT))
m = setup(gh=20)
rc, out = call(m, "run")
T("GitHub 남은 조회 부족 → 주의 · 판정 조회도 안 함", rc == 3 and "check --json" not in rd("shim.log"))
m = setup(); m.http_json = lambda url: (_ for _ in ()).throw(OSError("x")) if "rate_limit" in url else NPM[url]
rc, out = call(m, "run")
T("GitHub 한도 조회 실패는 막지 않음(원클릭 ② 가 다시 판정)", "update-all --yes" in rd("shim.log"))
m = setup(up=UP + [{"name": "Node (NodeSource)", "state": "error"}])
rc, out = call(m, "run")
T("업스트림 조회 실패 행 → 주의 · 이번 주 건너뜀", rc == 3 and "update-all" not in rd("shim.log"))
m = setup(); m._clock[0] = at(2, 0)
rc, out = call(m, "run")
T("02:00 시작 → RC 예상 150분이 04:25 를 넘김 → RC 시작 안 함(주의)", rc == 3 and "update-all --yes" not in rd("shim.log") and any("RC 를 시작하지 않습니다" in s for s in SENT))
m = setup(); m.run_until = lambda *a, **k: (-15, "hardstop")
rc, out = call(m, "run")
T("하드 스톱으로 원클릭을 끊음(포인터 그대로) → 긴급 · 종료 1", rc == 1 and any("긴급] promote 단계: 하드 스톱 04:25" in s for s in SENT))
m = setup(files={"muarc": "1"})
rc, out = call(m, "run")
T("회원 갱신 실패(종료 1) → 긴급 · 종료 4(승격은 됨)", rc == 4 and any("긴급] members 단계: 회원 갱신 실패" in s for s in SENT))
m = setup(files={"muarc": "75"})
rc, out = call(m, "run")
T("정비 락 사용 중(75) → 주의 후 점검·정리까지 진행 · 요약에 «회원 갱신 미룸»", rc == 0 and "회원 갱신 미룸" in SENT[-1])
m = setup(); open(G + "/drop", "w").write("")
rc, out = call(m, "run")
T("회원 갱신 뒤 실행 중 개발 컨테이너가 줄면 긴급", rc == 4 and any("컨테이너가 줄었습니다" in s for s in SENT))

print("== 5. 이어하기·락·--plan")
m = setup()
os.makedirs(m.STATE, mode=0o700)
json.dump({"run": {"id": "x", "started": SUN_0110 - H, "stage": "members", "status": "running", "prev": "tst-dev:1.5.0",
                   "promoted": {"from": "tst-dev:1.5.0", "to": "tst-dev:1.5.1", "at": SUN_0110 - 600}, "pins": {"Codex": "0.2.1"}}}, open(m.STATE + "/state.json", "w"))
open(G + "/pointer", "w").write("GOLDEN_IMAGE=tst-dev:1.5.1\n")
rc, out = call(m, "run")
T("끝나지 않은 실행(1시간 전 · members 단계) → 그 단계부터 이어 함(후보 계산·원클릭 다시 안 함)", rc == 0 and rd("shim.log") == "" and "이어서 시작" in SENT[0] and rd("mua.log") != "")
m = setup()
os.makedirs(m.STATE, mode=0o700)
json.dump({"run": {"id": "x", "started": SUN_0110 - 7 * D, "stage": "members", "status": "running"}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "run")
T("지난주에 끊긴 실행은 이어 하지 않고 새로 시작", "check --json --refresh" in rd("shim.log"))
m = setup()
os.makedirs(m.STATE, mode=0o700)
json.dump({"run": {"id": "x", "started": SUN_0110 - H, "stage": "promote", "status": "running", "pins": {"Codex": "0.2.1"}, "prev": "tst-dev:1.5.0"}}, open(m.STATE + "/state.json", "w"))
open(m.STATE + "/pins.json", "w").write('{"Codex": "0.2.1"}')
open(G + "/pointer", "w").write("GOLDEN_IMAGE=tst-dev:1.5.1\n"); open(G + "/uamode", "w").write("none")
rc, out = call(m, "run")
T("promote 중 끊긴 뒤 이어하기: 그새 포인터가 바뀌었으면 적어 둔 이전 포인터로 승격을 알아봄", st(m)["run"].get("promoted", {}).get("from") == "tst-dev:1.5.0")
m = setup()
fd = open(G + "/lock", "w"); fcntl.flock(fd, fcntl.LOCK_EX)
rc, out = call(m, "run")
fd.close()
T("다른 실행이 락을 쥐고 있으면 건너뜀(종료 0 · 아무것도 안 부름)", rc == 0 and "진행 중" in out and rd("shim.log") == "")
m = setup(); urls = []
m.http_json = lambda url: (urls.append(url), NPM[url])[1] if url in NPM else (_ for _ in ()).throw(OSError("없음"))
rc, out = call(m, "run", "--plan")
T("run --plan: 상태 폴더 안 만듦 · 알림 0 · 원클릭 실행 없음 · 캐시 기준(check --json, --refresh 없음)", rc == 0 and not os.path.exists(m.STATE) and not SENT
  and "update-all" not in rd("shim.log") and rd("shim.log").strip() == "check --json")
T("run --plan: GitHub 호출 0회(npm·PyPI 만) · Bun 은 «실제 실행 때»", not any("api.github.com" in u for u in urls) and "Bun 1.4.3(숙성 확인은 실제 실행 때" in out)
m = setup(t=at(14, 0))
rc, out = call(m, "run", "--plan")
T("run --plan 은 창 밖에서도 계획을 보여 줌", rc == 0 and "실행 예정" in out)

print("== 6. 매일 회원 재시도·7일 대기·하트비트")
m = setup(t=SUN_0110 + 2 * H)
os.makedirs(m.STATE, mode=0o700)
json.dump({"members": {"waiting": {"alice": SUN_0110 - 8 * D}}, "last_check": {"ok": True}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "members")
T("매일 03:10: 갱신 필요 있음 → --skip-busy 실행 · 8일 대기 회원 → 주의(인원만)", rc == 0 and "--skip-busy" in rd("mua.log")
  and any("주의] 회원 1명이 7일 넘게" in s for s in SENT) and not any("alice" in s for s in SENT))
n0 = len(SENT); rc, out = call(m, "members")
T("같은 날 다시 돌아도 7일 알림은 한 번만", len(SENT) == n0)
m = setup(t=SUN_0110 + 2 * H, files={"outdated": "0"})
os.makedirs(m.STATE, mode=0o700); json.dump({"last_check": {"ok": True}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "members")
T("갱신 필요 0 → --skip-busy 안 부름", rc == 0 and "--skip-busy" not in rd("mua.log"))
m = setup(t=SUN_0110 + 2 * H); open(G + "/conf/HOLD", "w").write("")
rc, out = call(m, "members")
T("HOLD 면 매일 재시도도 안 함", rc == 0 and rd("mua.log") == "")
m = setup()
os.makedirs(m.STATE, mode=0o700)
json.dump({"last_weekly_end": SUN_0110 + 2 * H, "last_weekly_result": "done"}, open(m.STATE + "/state.json", "w"))
m._clock[0] = time.mktime((2026, 12, 21, 8, 30, 0, 0, 0, -1))
rc, out = call(m, "heartbeat")
T("하트비트(월 08:30): 일요일 03:10 완료 기록 → 정상 · 알림 없음", rc == 0 and not SENT)
json.dump({"last_weekly_end": SUN_0110 - 7 * D}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "heartbeat")
T("하트비트: 지난 일요일 기록 없음 → 긴급 · 종료 1", rc == 1 and "긴급] 하트비트" in SENT[0])

print("== 7. 알림 outbox")
m = setup(); open(G + "/notify-fail", "w").write("")
m.notify("warn", "하나"); m.notify("crit", "둘")
T("웹훅 실패 → outbox 에 2건 · 흐름은 계속", not SENT and len(open(m.STATE + "/outbox.jsonl").read().splitlines()) == 2)
os.remove(G + "/notify-fail"); m.notify("info", "셋")
T("다음 알림 때 밀린 것을 보냄(긴급은 앞에) · outbox 비움", [s.split("] ")[1] for s in SENT] == ["둘", "하나", "셋"] and open(m.STATE + "/outbox.jsonl").read() == "")
json.dump({"notify_url": ""}, open(G + "/notify.json", "w")); m.notify("info", "넷")
T("[일반화] notify_url 이 비면 보내지도 쌓지도 않음(로그·감사만 — 나중에 켜도 옛 알림이 쏟아지지 않게)", not SENT[3:] and "넷" not in rd("state/outbox.jsonl")
  and '"webhook": false' in rd("state/audit.jsonl"))
m = setup(); os.makedirs(m.STATE, mode=0o700)
open(m.STATE + "/outbox.jsonl", "w").write(json.dumps("OLD 거부되는 메시지") + "\n" + json.dumps("OLD2 보통") + "\n")
def post4(u, t, text):
    if "OLD 거부" in text:
        raise urllib.error.HTTPError(u, 400, "Bad Request", {}, None)
    SENT.append(text)
m.post = post4
m.notify("crit", "새 긴급")
T("4xx 는 outbox.rejected 로 · 나머지는 계속 보냄 · 새 긴급이 먼저", [x.split("] ")[-1] for x in SENT] == ["새 긴급", "OLD2 보통"]
  and open(m.STATE + "/outbox.jsonl").read() == "" and "OLD 거부" in open(m.STATE + "/outbox.rejected.jsonl").read())
def post_s(u, t, text):
    if "OLD 거부" in text:
        raise Exception("HTTP 400")
    SENT.append(text)
m = setup(); os.makedirs(m.STATE, mode=0o700); m.post = post_s
open(m.STATE + "/outbox.jsonl", "w").write(json.dumps("OLD 거부") + "\n")
for i in range(3):
    m.notify("crit", "긴급 %d" % i)
T("«HTTP 400» 문자열 오류도 영구 거부로 → 긴급 3건 모두 전송 · outbox 0", len(SENT) == 3 and open(m.STATE + "/outbox.jsonl").read() == "")

print("== 8. 검사 파일(guards.d) — 시작 조건·단계 검사(사이트 슬롯)")
m = setup(); gd = G + "/conf/guards.d"; os.makedirs(gd)
wexe(gd + "/30-site", "#!/bin/sh\necho \"guard: phase=$GA_PHASE args=$#\" >> %s/guard.log\nexit 0\n" % G)
T("통과하는 검사 → None(인자 없이 · GA_PHASE 로 단계 전달)", m.guards("rc") is None and rd("guard.log").strip() == "guard: phase=rc args=0")
wexe(gd + "/40-fail", "#!/bin/sh\necho 'guard: count=9 max=3'\nexit 1\n")
T("실패하는 검사 → 사유 마지막 줄", "검사 40-fail 실패(1): guard: count=9 max=3" in (m.guards("rc") or ""))
t0 = m._clock[0]; why = m.guards_retry("rc")
T("실패면 5분 간격 3번 보고 멈춤", why and m._clock[0] - t0 == 600)
os.remove(gd + "/40-fail"); wexe(gd + "/50-bad", "#!/bin/sh\nexit 0\n"); os.chmod(gd + "/50-bad", 0o775)
T("그룹 쓰기 가능 파일 → 규칙 위반으로 거부", "규칙 위반: 50-bad" in (m.guards("rc") or ""))
os.remove(gd + "/50-bad"); os.symlink("/bin/true", gd + "/60-link")
T("심볼릭 링크 → 거부", "규칙 위반: 60-link" in (m.guards("rc") or ""))
m = setup(); gd = G + "/conf/guards.d"; os.makedirs(gd)
wexe(gd + "/10-start", "#!/bin/sh\n[ \"$GA_PHASE\" = start ] || exit 0\nn=$(cat %s/n 2>/dev/null || echo 0); echo $((n+1)) > %s/n\n[ $n -ge 2 ] && exit 0\necho 'other job running'; exit 1\n" % (G, G))
rc, out = call(m, "run")
T("시작 조건(GA_PHASE=start): 통과할 때까지 2분 간격으로 기다렸다가 시작", rc == 0 and out.count("시작 조건 대기") == 2 and "update-all --yes" in rd("shim.log"))
m = setup(); gd = G + "/conf/guards.d"; os.makedirs(gd)
wexe(gd + "/10-start", "#!/bin/sh\n[ \"$GA_PHASE\" = start ] || exit 0\necho 'other job running'; exit 1\n")
rc, out = call(m, "run")
T("02:30 까지 안 되면 그 주 건너뜀 · 주의 «이번 주 건너뜀» · 원클릭 안 부름", rc == 0 and rd("shim.log") == "" and any("주의] 이번 주 건너뜀" in x for x in SENT)
  and st(m)["last_weekly_result"] == "start-gate" and m._clock[0] >= at(2, 30))
rc, out = call(m, "run", "--plan")
T("--plan 은 시작 조건을 기다리지 않음(검사 파일도 부르지 않음)", rc == 0 and "시작 조건 대기" not in out and "검사 파일 10-start — 실제 실행 때" in out)
m = setup(t=SUN_0110 + 2 * H); gd = G + "/conf/guards.d"; os.makedirs(gd)
wexe(gd + "/10-start", "#!/bin/sh\n[ \"$GA_PHASE\" = start ] || exit 0\nexit 1\n")
os.makedirs(m.STATE, mode=0o700); json.dump({"last_check": {"ok": True}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "members")
T("매일 03:10 도 시작 조건이 안 되면 시작하지 않음(기다리지 않음)", rc == 0 and rd("mua.log") == "" and "시작 조건" in out)

print("== 9. 이미지 정리")
m = setup()
os.makedirs(m.STATE, mode=0o700)
open(G + "/gu/last-promote.json", "w").write('{"from": "tst-dev:1.4.9", "to": "tst-dev:1.5.0"}')
s = {"last_check": {"ok": True}}
out = io.StringIO()
with contextlib.redirect_stdout(out):
    g1 = m.cleanup(s)
T("처음 본 날에는 지우지 않음(밀려난 시각만 기록)", g1 == [] and set(s["images"]["noncurrent"]) == {"tst-dev:1.4.8", "tst-dev:1.4.9", "tst-dev:1.5.1-rc1", "tst-dev:1.5.1"})
m._clock[0] += 8 * D
open(G + "/conf/keep-images.list", "w").write("# 보관\ntst-dev:1.5.1\n")
with contextlib.redirect_stdout(out):
    g2 = m.cleanup(s)
imgs = json.load(open(DB))["images"]
T("8일 뒤: 1.4.8·1.5.1-rc1 만 지움 · 현재 1.5.0·그 RC 태그·직전 1.4.9·보관 목록 1.5.1·남의 이미지 보존", sorted(g2) == ["tst-dev:1.4.8", "tst-dev:1.5.1-rc1"]
  and all(t in imgs for t in ("tst-dev:1.4.9", "tst-dev:1.5.0", "tst-dev:1.5.0-rc1", "tst-dev:1.5.1", "other/tool:keep")))
T("docker rmi 는 강제(-f) 없이", all(c[0] != "rmi" or c == ["rmi", c[1]] for c in json.load(open(DB))["calls"]))
m = setup(); s = {"last_check": {"ok": False}, "images": {"noncurrent": {"tst-dev:1.4.8": SUN_0110 - 30 * D}}}
with contextlib.redirect_stdout(out):
    g3 = m.cleanup(s)
T("마지막 점검이 정상이 아니면 지우지 않음", g3 == [] and "tst-dev:1.4.8" in json.load(open(DB))["images"])
m = setup(); d = json.load(open(DB)); d["containers"]["dev-old"] = {"id": "c9", "image": "sha256:A", "status": "exited"}; json.dump(d, open(DB, "w"))
s = {"last_check": {"ok": True}, "images": {"noncurrent": {"tst-dev:1.4.8": SUN_0110 - 30 * D}}}
with contextlib.redirect_stdout(out):
    g4 = m.cleanup(s)
T("멈춘 컨테이너라도 쓰는 이미지(1.4.8)는 지우지 않음", "tst-dev:1.4.8" not in g4)
m = setup(); s = {"last_check": {"ok": True}, "images": {"noncurrent": {"tst-dev:1.4.8": SUN_0110 - 30 * D}}}
m.PLAN = True
with contextlib.redirect_stdout(out):
    g5 = m.cleanup(s)
T("--plan 정리: 대상만 보여 주고 rmi 없음", g5 == [] and not any(c[0] == "rmi" for c in json.load(open(DB))["calls"]))
m = setup(); d = json.load(open(DB)); d["images_all"] = True
d["images"].update({"tst-postgres:18": "sha256:G", "n8nio/n8n:3.5.6": "sha256:N", "tst-kordoc:1": "sha256:K", "tst-dev-old:1.0.0": "sha256:Q"}); json.dump(d, open(DB, "w"))
s = {"last_check": {"ok": True}, "images": {"noncurrent": {t: SUN_0110 - 30 * D for t in d["images"]}}}
with contextlib.redirect_stdout(out):
    g6 = m.cleanup(s)
T("이미지 목록에 다른 서비스 이미지가 섞여 와도 지우는 것은 tst-dev:X.Y.Z[-rcN] 뿐", sorted(g6) == ["tst-dev:1.4.8", "tst-dev:1.5.1", "tst-dev:1.5.1-rc1"]
  and all(t in json.load(open(DB))["images"] for t in ("tst-postgres:18", "n8nio/n8n:3.5.6", "tst-kordoc:1", "tst-dev-old:1.0.0", "other/tool:keep")))
m = setup(); m.pointer = lambda: "tst-dev:1.5.1-rc1"
with contextlib.redirect_stdout(io.StringIO()):
    g = m.cleanup({"last_check": {"ok": True}})
T("포인터가 RC 태그 → 예외 없이 정리 건너뜀", g == [])

print("== 10. 숙성 확인·하드 스톱 실행기·사용법")
m = setup()
T("npm: 게시 시각 · deprecated", m.published("Codex", "0.2.1") == (m.iso_epoch("2026-12-15T00:00:00Z"), None) and m.published("pnpm", "10.1.1")[1] == "deprecated")
T("GitHub: bun-v 태그 · 최신 릴리스가 다른 판이면 모름", m.published("Bun", "1.4.3")[1] is None and "바뀜" in m.published("Bun", "1.4.2")[1])
T("PyPI: 소수점 초 포함 시각", m.published("XlsxWriter", "3.3.0")[0] == m.iso_epoch("2026-12-01T01:02:03Z"))
T("출처 없는 이름 → 모름", m.published("Vercel", "1.0.0") == (None, "숙성 확인 출처 없음"))
m.now = time.time
lg = os.path.join(TMP, "ru.log")
t0 = time.time(); rc, killed = m.run_until(["sleep", "20"], lg, time.time() - 1, time.time() - 1)
T("하드 스톱 지난 뒤 실행기 → 바로 끊음(SIGTERM)", killed and time.time() - t0 < 5)
st4 = wexe(TMP + "/step4.sh", "#!/bin/bash\necho '[1/5] 사전 확인'\necho '[4/5] 승격 — x'\nsleep 1\n")
rc, killed = m.run_until([st4], lg, time.time() + 0.4, time.time() + 30)      # 하드 스톱은 [4/5] 줄이 찍힌 «뒤»
T("원클릭 로그의 마지막 단계가 [4/5](승격)면 유예 시각까지 끊지 않음", not killed and rc == 0 and m.last_step(lg) == "4")
for bad in ([], ["run", "--x"], ["status", "--plan"], ["nope"], ["run", "--scheduled", "x"]):
    T("사용법 %s → 2" % (bad or "없음"), call(m, *bad)[0] == 2)
rc, out = call(setup(), "status")
T("status: 읽기 전용(상태 폴더 안 만듦) · 알림 대상 표시", rc == 0 and "마지막 주간 실행" in out and "알림 대상         웹훅 있음 · 메일 없음" in out and not os.path.exists(G + "/state"))

print("== 11. 독립 리뷰 회귀(원본 시험에서 이식)")
LP = '{"from": "tst-dev:1.5.0", "to": "tst-dev:1.5.1"}'
def daily(stt, **kw):
    m = setup(t=SUN_0110 + 2 * H, **kw); os.makedirs(m.STATE, mode=0o700); json.dump(stt, open(m.STATE + "/state.json", "w")); return m
m = daily({"run": {"status": "failed", "reason": "원클릭 실패"}, "last_check": {"ok": True}})
rc, out = call(m, "members")
T("[1] 마지막 주간 실행 failed → 매일 회원 갱신 안 함 · 주의", rc == 3 and "--skip-busy" not in rd("mua.log") and any("주의] 매일 회원 갱신 안 함" in x for x in SENT))
m = daily({"last_check": {"ok": False}})
rc, out = call(m, "members")
T("[1] 마지막 승격 점검 실패 → 안 함", rc == 3 and rd("mua.log") == "")
m = daily({"last_check": {"ok": True}}); open(G + "/gu/last-promote.json", "w").write(LP)
rc, out = call(m, "members")
T("[1] 포인터(1.5.0)가 last-promote(1.5.1)와 다름 → 안 함", rc == 3 and rd("mua.log") == "" and any("포인터" in x for x in SENT))
m = daily({})
rc, out = call(m, "members")
T("[1] 설치 직후(기록 없음) → 안 함 · 알림 없음(조용히)", rc == 3 and rd("mua.log") == "" and not SENT)
m = daily({"last_check": {"ok": True}})
m.MUA = wexe(TMP + "/mua2", "#!/bin/bash\necho \"$*\" >> %s/mua.log\necho '  missing:   2'; echo '  outdated:  0'\n" % G)
rc, out = call(m, "members")
T("[7] --check 의 missing 2 → 주의(인원만)", any("개발 컨테이너가 없는 회원 2명" in x for x in SENT))
m = setup()
try:
    m.on_term(signal.SIGTERM, None); ok = False
except m.Stop as e:
    ok = e.level == "crit"
T("[2] SIGTERM(자식 없음) → 긴급 Stop", ok and m._TERM[0])
m = setup(); m._TERM[0] = True; lg = os.path.join(TMP, "t.log")
rc, why = m.run_until(["sleep", "20"], lg, time.time() + 999, 0)
T("[2] SIGTERM 이 이미 있으면 새 자식을 시작하지 않음(sigterm)", why == "sigterm" and rc is None)
m = setup(); m.now = time.time; threading.Timer(0.3, lambda: m._TERM.__setitem__(0, True)).start()
rc, why = m.run_until(["sleep", "20"], lg, time.time() + 999, 0)
T("[2] 원클릭 실행 중 SIGTERM → 프로세스 그룹 끊음", why == "sigterm" and rc is not None and rc < 0)
m = setup(); m.now = time.time
threading.Timer(0.5, lambda: m._TERM.__setitem__(0, True)).start()
sc = wexe(TMP + "/atomic.sh", "#!/bin/bash\nQ=0; trap 'Q=1' TERM\nfor i in 1 2 3; do (( Q )) && { echo deferred $i; continue; }; sleep 1; echo done $i; done\n")
rc, why = m.run_until([sc], lg, time.time() + 999, member_atomic=True)
o = open(lg).read()
T("[2] 회원 갱신은 셸에만 SIGTERM → 지금 일(1)은 끝내고 나머지는 미룸 · 강제 종료 없음", why == "sigterm" and rc == 0 and "done 1" in o and "deferred 3" in o)
m = setup(); m.now = time.time
open(G + "/conf/HOLD", "w").write("")
rc, why = m.run_until(["sleep", "20"], lg, time.time() + 999, 0)
T("[3] 원클릭 도중 HOLD → 끊음(stopper)", why == "stopper")
os.remove(G + "/conf/HOLD"); threading.Timer(0.4, lambda: open(G + "/conf/HOLD", "w").close()).start()      # HOLD 는 [4/5] 줄이 찍힌 «뒤»
rc, why = m.run_until([st4], lg, time.time() + 999, time.time() + 60)
T("[3] 승격 단계([4/5])면 HOLD 가 있어도 끝날 때까지 기다림", why is None and rc == 0)
m = setup(); m.run_until = lambda *a, **k: (-15, "stopper")
calls = [0]
def stp():
    calls[0] += 1
    return "HOLD(시험)" if calls[0] > 3 else None
m.stopper = stp
rc, out = call(m, "run")
T("[3] stopper 로 끊긴 원클릭 → 주의 · 상태 running + pending(같은 날 이어 하기 가능) · 종료 3", rc == 3 and st(m)["run"]["status"] == "running"
  and "pending" in st(m)["run"] and any("원클릭 도중" in x for x in SENT))
m = setup(); gd = G + "/conf/guards.d"; os.makedirs(gd)
wexe(gd + "/10-once", "#!/bin/sh\n[ \"$GA_PHASE\" = rc ] || exit 0\n[ -e %s/g1 ] && [ -e %s/g2 ] && exit 0\n[ -e %s/g1 ] && touch %s/g2; touch %s/g1; exit 1\n" % ((G,) * 5))
m._clock[0] = at(1, 50)
rc, out = call(m, "run")
T("[8] 01:50 시작 → 검사 재시도(5분×2) 뒤 02:00 에 예산 다시 계산 → RC 시작 안 함", rc == 3 and "update-all --yes" not in rd("shim.log")
  and any("RC 를 시작하지 않습니다" in x for x in SENT))
m = setup(up=[{"name": "Codex", "state": "same", "pinned": "0.2.1", "latest": "0.2.1"}])
os.makedirs(m.STATE, mode=0o700); json.dump({"last_check": {"ok": False, "to": "tst-dev:1.5.0"}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "run")
T("[10] 승격 없는 주 → 점검은 «해당 없음» · 지난 점검(실패)을 정상으로 덮지 않음", st(m)["last_check"]["ok"] is False and st(m)["last_verify"]["result"] == "해당 없음")
m = setup(); os.makedirs(m.STATE, mode=0o700); json.dump({}, open(m.STATE + "/state.json", "w"))
m._clock[0] = time.mktime((2026, 12, 21, 8, 30, 0, 0, 0, -1)); open(G + "/notify-fail", "w").write("")
rc, out = call(m, "heartbeat")
T("[12] 하트비트 실패 + 알림도 실패 → ALERT 파일(0600)·heartbeat.ok=false · 종료 1(OnFailure)", rc == 1 and "하트비트" in open(m.STATE + "/ALERT").read()
  and oct(os.stat(m.STATE + "/ALERT").st_mode & 0o777) == "0o600" and st(m)["heartbeat"]["ok"] is False)
os.remove(G + "/notify-fail")
rc, out = call(m, "onfailure", "tst-golden-auto-heartbeat.service")
T("[12] onfailure <유닛> → ALERT 한 줄 더 · 긴급(밀린 outbox 도 함께)", rc == 0 and open(m.STATE + "/ALERT").read().count("\n") == 2
  and any("유닛 tst-golden-auto-heartbeat.service 실패" in x for x in SENT) and any("하트비트" in x for x in SENT))
T("[12] onfailure 인자 검사", call(m, "onfailure", "a b")[0] == 2 and call(m, "onfailure")[0] == 2)
rc, out = call(m, "status")
T("[12] status 가 ALERT 를 보여 줌", "로컬 경고(ALERT)  2줄" in out)

print("== 12. 메모리 기준(선택 — golden-auto.conf, 기본 0 = 보지 않음)")
m = setup(files={"meminfo": "MemAvailable:   1000000 kB\n"})
rc, out = call(m, "run")
T("기본(0)이면 메모리가 적어도 RC 시작", "update-all --yes" in rd("shim.log"))
m = setup(conf="MEM_START_GIB=14\nMEM_ABORT_GIB=10\n", files={"meminfo": "MemAvailable:   12000000 kB\n"})
rc, out = call(m, "run")
T("MEM_START_GIB=14 · 11.4 GiB → RC 시작 안 함 · 주의 · 다음 날 이어 하기 표시", rc == 3 and "update-all --yes" not in rd("shim.log")
  and st(m)["run"]["status"] == "running" and st(m)["run"]["pending_kind"] == "memory" and any("주의] promote 단계: 서버 메모리 여유" in x for x in SENT))
m = setup(conf="MEM_START_GIB=abc\n")
T("잘못된 값은 0(보지 않음)", m.conf_gib("MEM_START_GIB") == 0.0 and m.conf_gib("없는키") == 0.0)
m = setup(conf="MEM_ABORT_GIB=10\n"); m.now = time.time; open(G + "/meminfo", "w").write("MemAvailable:   9000000 kB\n")
rc, why = m.run_until(["sleep", "20"], lg, time.time() + 999, 0)
T("MEM_ABORT_GIB=10 · RC 도중 8.6 GiB → 원클릭을 끊음(memory)", why == "memory")
open(G + "/meminfo", "w").write("MemAvailable:   20000000 kB\n"); threading.Timer(0.4, lambda: open(G + "/meminfo", "w").write("MemAvailable:   9000000 kB\n")).start()
rc, why = m.run_until([st4], lg, time.time() + 999, time.time() + 60)
T("승격 단계([4/5])면 메모리가 낮아도 끝나기를 기다림", why is None)
rc, why = m.run_until(["true"], lg, time.time() + 999, member_atomic=True)
T("회원 갱신은 메모리로 끊지 않음(회원 1명 단위 유지)", why is None)
m = setup(); m.run_until = lambda *a, **k: (-15, "memory")
rc, out = call(m, "run")
T("메모리로 끊긴 원클릭 → 주의(긴급 아님) · pending_kind=memory", rc == 3 and st(m)["run"]["pending_kind"] == "memory" and not any("긴급]" in x for x in SENT))
MON_0110 = time.mktime((2026, 12, 21, 1, 10, 0, 0, 0, -1))
m = setup(t=MON_0110)
os.makedirs(m.STATE, mode=0o700)
json.dump({"run": {"id": "x", "started": SUN_0110 + 1200, "stage": "promote", "status": "running", "pending_kind": "memory", "pins": {"Codex": "0.2.1"},
                   "prev": "tst-dev:1.5.0"}, "last_weekly_end": SUN_0110 + 1500, "last_weekly_result": "running"}, open(m.STATE + "/state.json", "w"))
open(m.STATE + "/pins.json", "w").write('{"Codex": "0.2.1"}')
rc, out = call(m, "run", "--scheduled")
T("월요일 01:10(--scheduled): 메모리로 멈춘 실행을 이어 함(원클릭 실행)", "update-all --yes" in rd("shim.log") and "이어서 시작" in SENT[0])
T("월요일 이어 하기는 일요일 기록(last_weekly_end)을 덮지 않음 → 하트비트 정상", st(m)["last_weekly_end"] == SUN_0110 + 1500 and "last_resume_end" in st(m))
m = setup(t=MON_0110)
rc, out = call(m, "run", "--scheduled")
T("월요일 01:10 · 이어 할 것 없음 → 아무것도 안 함 · 알림 없음", rc == 0 and rd("shim.log") == "" and not SENT)
m = setup(t=MON_0110 + D)
os.makedirs(m.STATE, mode=0o700)
json.dump({"run": {"id": "x", "started": SUN_0110, "stage": "promote", "status": "running", "pending_kind": "memory"}}, open(m.STATE + "/state.json", "w"))
rc, out = call(m, "run", "--scheduled")
T("화요일(36시간 넘음) → 이어 하지 않음", rc == 0 and rd("shim.log") == "")

print("== 13. 작업 중 판정(<접두어>-member-busy)")
b = load(BUSY, "mb"); b.STATE = os.path.join(TMP, "busy")
T("ps 시간 파싱: 1-02:03:04 · 05:06 · 07", b.secs("1-02:03:04") == 93784 and b.secs("05:06") == 306 and b.secs("07") == 7)
now_ = 10000.0
procs = {"1": (5, 9000, "Paseo"), "2": (1, 9000, "node")}
T("기준 표본 없음 → 작업 중(no-baseline)", b.judge(procs, None, now_) == (True, "no-baseline"))
T("새 에이전트(claude 5분 전 시작) → 작업 중", b.judge({"3": (0, 300, "claude")}, None, now_)[0] is True)
base = {"t": now_ - 1000, "p": {"1": [0, "Paseo"], "2": [0, "node"]}}
T("Paseo 데몬 CPU 는 빼고 15분 합 1초 → 작업 중 아님(대기 세션)", b.judge({"1": (500, 9000, "Paseo"), "2": (1, 9000, "node")}, base, now_)[0] is False)
T("node 가 40 CPU초 → 작업 중", b.judge({"2": (40, 9000, "node")}, base, now_)[0] is True)
T("tmux 는 판정에 쓰지 않음(tmux 프로세스 CPU 제외)", b.judge({"5": (100, 9000, "tmux: server")}, base, now_)[0] is False)
d = json.load(open(DB)); d["containers"] = {"dev-a": {"id": "c1", "image": "x", "status": "running"}, "dev-s": {"id": "c2", "image": "x", "status": "exited"},
                                            "dev-p": {"id": "c3", "image": "x", "status": "paused"}}
d["top"] = {"dev-a": "PID %CPU ELAPSED TIME COMMAND\n10 0.0 2-00:00:00 00:00:01 node\n11 0.0 2-00:00:00 00:00:03 Paseo\n"}; json.dump(d, open(DB, "w"))
with contextlib.redirect_stdout(io.StringIO()):
    r_s = b.check("dev-s"); r_p = b.check("dev-p"); r_a1 = b.check("dev-a")
T("멈춘 컨테이너 → 작업 중 아님(10) · paused 등 상태 모름 → 작업 중(0) · 처음 판정은 표본 없음 → 작업 중(0)", r_s == 10 and r_p == 0 and r_a1 == 0)
sm = json.load(open(os.path.join(b.STATE, "dev-a.json")))
sm[0]["t"] -= 1000; json.dump(sm, open(os.path.join(b.STATE, "dev-a.json"), "w"))
with contextlib.redirect_stdout(io.StringIO()):
    r_a2 = b.check("dev-a")
T("15~35분 전 표본이 있고 CPU 변화 없음 → 작업 중 아님(10)", r_a2 == 10)
T("표본 파일 0600 · 폴더 0700 · 프로세스 이름·CPU 만(인자 없음)", oct(os.stat(os.path.join(b.STATE, "dev-a.json")).st_mode & 0o777) == "0o600"
  and oct(os.stat(b.STATE).st_mode & 0o777) == "0o700" and set(json.load(open(os.path.join(b.STATE, "dev-a.json")))[0]["p"]["10"]) <= {0, 1, "node"})
with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
    T("사용법: 잘못된 컨테이너 이름 → 2", b.main(["check", "../x"]) == 2 and b.main([]) == 2)

shutil.rmtree(TMP)
print("통과 %d · 실패 %d" % tuple(P))
sys.exit(1 if P[1] else 0)
