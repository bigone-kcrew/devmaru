#!/usr/bin/env python3
"""디스크 정리(1.9.9) CLI 시험 — 실제 <접두어>-disk-clean·backup-retention 원본을 가짜 root·가짜 docker·가짜 restic 으로 돌린다. 실행: python3 -I kit/tests/disk_clean_test.py
(a) status 분류 (b) plan=run 일치·plan 뒤 상태 변경 거부 (c) 보호 항목은 어떤 조합에서도 남는다(무작위 조합) (d) buildcache 거부 조건 (e) backups 최소 3개·최신 보존
(f) 일괄 prune 계열 호출 0 (g) 정비 락 사용 중 거부 (i) 이관 묶음을 열지 않음(감사 훅). 실제 docker·restic 동작·실제 용량 계산은 확인하지 않는다(VM·실서버에서만)."""
import sys; sys.dont_write_bytecode = True
import fcntl, json, os, random, re, shutil, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))
SB = os.path.join(ROOT, "kit/tree/host/sbin")
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)

T = tempfile.mkdtemp(prefix="tst-disk-"); FR = os.path.join(T, "fr"); BIN = os.path.join(FR, "bin")
for d in ("bin", "opt/tst/config", "var/lib/tst/golden-update", "srv/tst/canary", "srv/tst/backups/docker-images", "srv/tst/backups/restic", "etc/tst/secrets", "usr/local/sbin", "run", "docker"):
    os.makedirs(os.path.join(FR, d), exist_ok=True)
open(os.path.join(FR, "srv/tst/backups/restic/config"), "w").close(); open(os.path.join(FR, "etc/tst/secrets/restic-repository-password"), "w").write("PW\n")
SITE = os.path.join(FR, "etc/tst/site.env"); open(SITE, "w").write("BRAND=x\n")
LOCK = os.path.join(FR, "run/tst-maintenance.lock")

def fake(src, dst, extra=lambda s: s):
    s = open(os.path.join(SB, src), encoding="utf-8").read().replace("@@PFX_UP@@", "TST").replace("@@PFX@@", "tst")
    s = re.sub(r'f"/(srv|etc|var/lib|run|opt|usr/local/sbin)/\{PFX\}', lambda m: 'f"%s/%s/{PFX}' % (FR, m[1]), s)
    s = s.replace("os.geteuid() != 0", "False")
    s = re.sub(r'"PATH": "[^"]*"', '"PATH": "%s"' % BIN, s)
    s = s.replace('DOCKER_ROOT = "/var/lib/docker"', 'DOCKER_ROOT = "%s/docker"' % FR)
    p = os.path.join(FR, "usr/local/sbin", dst); open(p, "w", encoding="utf-8").write(extra(s)); os.chmod(p, 0o755); return p
fake("@@PFX@@-backup-retention", "tst-backup-retention")
HOOK = 'import sys; sys.addaudithook(lambda e, a: e == "open" and str(a[0]).endswith(".mig") and __import__("os")._exit(99))\n'
def mk_tool(min_free):
    return fake("@@PFX@@-disk-clean", "tst-disk-clean", lambda s: s.replace("MIN_FREE_GB = 60 ", "MIN_FREE_GB = %d " % min_free).replace("import sys; sys.dont_write_bytecode = True\n", "import sys; sys.dont_write_bytecode = True\n" + HOOK, 1))
TOOL = mk_tool(10 ** 9)      # 기본: 디스크가 부족한 상태(빌드 캐시 정리가 필요)

PY = sys.executable
DSTATE, DLOG = os.path.join(FR, "dstate.json"), os.path.join(FR, "docker.log")
open(os.path.join(BIN, "docker"), "w").write("#!%s\n" % PY + r'''
import json, sys, os
S, L = %r, %r
a = sys.argv[1:]; open(L, "a").write("docker " + " ".join(a) + "\n")
st = json.load(open(S)); im, ct = st["images"], st["containers"]
def save(): json.dump(st, open(S, "w"))
def tags(i): return [t for t in im[i]["tags"]]
if a[:2] == ["ps", "-aq"]: print("\n".join(c["id"] for c in ct)); sys.exit(0)
if a[0] == "inspect": print("\n".join(next(c["image"] for c in ct if c["id"] == x) for x in a[3:])); sys.exit(0)
if a[:2] == ["ps", "-a"]: print("\n".join("%%s\t%%s (virtual 3GB)" %% (c["name"], c.get("size", "0B")) for c in ct)); sys.exit(0)
if a[:2] == ["image", "ls"] and a[2] == "--no-trunc":
    for i, x in im.items():
        for t in x["tags"] or ["<none>:<none>"]: print("%%s\t%%s\t%%s" %% (i, t.rsplit(":", 1)[0], t.rsplit(":", 1)[1]))
    sys.exit(0)
if a[:2] == ["image", "ls"]: print("\n".join(t.rsplit(":", 1)[1] for x in im.values() for t in x["tags"] if t.rsplit(":", 1)[0] == a[2])); sys.exit(0)
if a[:2] == ["image", "inspect"]: print("\n".join("%%s %%d" %% (i, im[i]["size"]) for i in a[4:] if i in im)); sys.exit(0)
if a[:2] == ["system", "df"]: print("Images\t10GB\t1GB\nBuild Cache\t%%s\t%%s" %% (st["cache"], st["cache"])); sys.exit(0)
if a[:2] == ["image", "rm"]:
    r = a[2]
    if r == st.get("fail_rm"): print("Error: fake failure", file=sys.stderr); sys.exit(1)
    i = r if r in im else next((k for k, x in im.items() if r in x["tags"]), None)
    if i is None: print("Error: No such image", file=sys.stderr); sys.exit(1)
    if r in im and im[i]["tags"]: print("Error: image is referenced in multiple repositories", file=sys.stderr); sys.exit(1)
    if r != i and len(im[i]["tags"]) > 1: im[i]["tags"].remove(r); save(); sys.exit(0)
    if any(c["image"] == i for c in ct): print("Error: conflict: image is being used by container", file=sys.stderr); sys.exit(1)
    del im[i]; save(); sys.exit(0)
if a[:2] == ["rm", "-f"]: st["containers"] = [c for c in ct if c["name"] != a[2]]; save(); sys.exit(0)
if a[:3] == ["builder", "prune", "--help"]: print({"new": "Options:\n  -f, --force\n      --reserved-space bytes   Amount of disk space always allowed to keep for cache", "old": "Options:\n  -f, --force\n      --keep-storage bytes   Amount of disk space to keep for cache", "none": "Options:\n  -a, --all\n  -f, --force"}[st.get("dk", "new")]); sys.exit(0)
if a[:2] == ["builder", "prune"]: st["cache"] = "10GB"; save(); sys.exit(0)
print("fake docker: 모르는 명령", a, file=sys.stderr); sys.exit(1)
''' % (DSTATE, DLOG)); os.chmod(os.path.join(BIN, "docker"), 0o755)
for c in ("rm", "python3"): os.symlink(shutil.which(c), os.path.join(BIN, c))      # backup-retention 은 #!/usr/bin/env python3

SNAPS, RLOG = os.path.join(FR, "snaps.json"), os.path.join(FR, "restic.log")
open(os.path.join(BIN, "restic"), "w").write("#!%s\n" % PY + r'''
import json, sys
S, L = %r, %r
a = sys.argv[1:]; open(L, "a").write("restic " + " ".join(a) + "\n")
d = json.load(open(S)); sn = d["snaps"]
def opt(n): return a[a.index(n) + 1] if n in a else None
if a[0] == "snapshots": print(json.dumps([s for s in sn if s["tags"] == [opt("--tag")]])); sys.exit(0)
if a[0] == "forget" and "--dry-run" in a:
    sel = sorted((s for s in sn if s["tags"] == [opt("--tag")]), key=lambda s: s["time"], reverse=True)
    if not sel: print("null"); sys.exit(0)      # 빈 저장소(실제 restic 도 JSON 배열이 아닌 출력 — VM 실측 «해석하지 못했습니다»)
    rm = [s for s in sel if s["id"] in d.get("force_remove", [])] or sel[int(opt("--keep-last")):][:d.get("n_remove", 99)]
    print(json.dumps([{"keep": [s for s in sel if s not in rm], "remove": rm or None}])); sys.exit(0)
if a[0] == "forget":
    ids = [x for x in a[1:] if not x.startswith("--")]; d["snaps"] = [s for s in sn if s["id"] not in ids]; json.dump(d, open(S, "w")); sys.exit(0)
sys.exit(1)
''' % (SNAPS, RLOG)); os.chmod(os.path.join(BIN, "restic"), 0o755)

def run(*a):
    r = subprocess.run([PY, "-I", TOOL] + list(a), capture_output=True, text=True, env={"PATH": BIN + ":/usr/bin:/bin", "TST_MAINT_LOCK": LOCK})
    return r.returncode, r.stdout + r.stderr
def js(*a):
    rc, o = run(*a)
    try: return json.loads(o)
    except ValueError: print(o); raise
def dlog():
    try: return open(DLOG).read().splitlines()
    except OSError: return []
def mut(): return [l for l in dlog() if re.match(r"docker (image rm|rm |builder|system prune|image prune|container prune|volume prune)", l) and not l.endswith(" --help")]
def state(): return json.load(open(DSTATE))
def put_state(images, containers, cache="30GB", ptr="tst-dev:0.6.4", prev="tst-dev:0.6.3", pend=None, dk="new"):
    json.dump({"images": images, "containers": containers, "cache": cache, "dk": dk}, open(DSTATE, "w"))
    open(os.path.join(FR, "opt/tst/config/dev-container.env"), "w").write("GOLDEN_IMAGE=%s\nX=1\n" % ptr)
    lp, sp = os.path.join(FR, "var/lib/tst/golden-update/last-promote.json"), os.path.join(FR, "var/lib/tst/golden-update/state.json")
    for p_, v in ((lp, {"from": prev, "to": ptr} if prev else None), (sp, pend)):
        if v: json.dump(v, open(p_, "w"))
        elif os.path.exists(p_): os.remove(p_)
    if os.path.exists(DLOG): os.remove(DLOG)
GB = 10 ** 9
def I(tags, size=GB): return {"tags": tags, "size": size}
BASE = {"sha256:A": I(["tst-dev:0.6.4", "tst-dev:0.6.4-rc2"], 5 * GB), "sha256:A1": I(["tst-dev:0.6.4-rc1"]), "sha256:B": I(["tst-dev:0.6.3"]), "sha256:C": I(["tst-dev:0.6.2"]),
        "sha256:D": I(["tst-dev:0.6.1"]), "sha256:E": I(["tst-dev:0.6.0"], 3 * GB), "sha256:F": I(["tst-dev:0.5.9"]), "sha256:G": I(["tst-dev:0.5.8"], 2 * GB), "sha256:H": I(["tst-dev:0.6.5-rc1"]),
        "sha256:I": I(["tst-dev:office"]), "sha256:J": I([], 7 * GB), "sha256:K": I([]), "sha256:Z": I(["kordoc:1"])}
CTS = [{"id": "c1", "name": "dev-alice", "image": "sha256:F"}, {"id": "c2", "name": "dev-bob", "image": "sha256:A"}, {"id": "c3", "name": "x", "image": "sha256:K"},
       {"id": "c4", "name": "canary-0.6.4-a", "image": "sha256:A", "size": "1.5GB"}, {"id": "c5", "name": "canary-0.6.4-b", "image": "sha256:A", "size": "500MB"},
       {"id": "c6", "name": "canary-0.6.5-a", "image": "sha256:H", "size": "1GB"}]
def base(**k): put_state(json.loads(json.dumps(BASE)), json.loads(json.dumps(CTS)), **k)

# ---------- (a) status 분류 ----------
base()
for v in ("0.6.1", "0.6.2", "0.6.3", "0.6.4", "0.6.5", "notver"):
    os.makedirs(os.path.join(FR, "srv/tst/canary", v, "a/home"), exist_ok=True); open(os.path.join(FR, "srv/tst/canary", v, "a/home/f"), "w").write("x" * 1000)
os.symlink("/etc", os.path.join(FR, "srv/tst/canary/0.5.0"))
json.dump({"snaps": [{"id": "s%d" % i + "0" * 30, "short_id": "s%d" % i, "time": "2026-12-%02dT03:00:00Z" % (20 - i * 3), "tags": ["tst-dr"]} for i in range(6)]
          + [{"id": "img1", "short_id": "img1", "time": "2026-01-01T00:00:00Z", "tags": ["tst-img"]}]}, open(SNAPS, "w"))
AR = os.path.join(FR, "srv/tst/backups/docker-images")
for n in ("20261101-010101", "20261115-010101", "20261201-010101", "20261205-010101"):
    f = os.path.join(AR, "TST-GOLDEN-IMAGES-%s.tar.zst" % n); open(f, "w").write("z" * 100); open(f + ".sha256", "w").write("h"); open(f + ".images.txt", "w").write("i")
MIG = os.path.join(FR, "srv/tst/backups")
for k, n in enumerate(("a", "b", "c")):
    f = os.path.join(MIG, "migrate-tst-host-2026120%d.mig" % k); open(f, "w").write("SECRET" * 10); os.utime(f, (1e9 + k * 100, 1e9 + k * 100))
os.symlink("/etc/passwd", os.path.join(MIG, "migrate-tst-link.mig"))
rc, o = run("status", "--json"); d = json.loads(o); it = d["items"]
chk("(a) status --json 성공·항목 5개·읽기 전용(변경 호출 0)", rc == 0 and set(it) == {"images", "canary", "buildcache", "backups", "archives"} and not mut() and not any(l.startswith("restic forget") and "--dry-run" not in l for l in open(RLOG).read().splitlines()))
im = it["images"]; prot = {x["name"]: x["why"] for x in im["protect"]}; dele = {x["name"] for x in im["delete"]}
chk("(a) images 보호: 현재·직전(기록)·RC·형식 밖·컨테이너·같은 ID·최근 2개", prot.get("tst-dev:0.6.4", "").startswith("현재") and prot.get("tst-dev:0.6.3", "").startswith("직전") and "RC" in prot.get("tst-dev:0.6.5-rc1", "")
    and "형식 밖" in prot.get("tst-dev:office", "") and "컨테이너" in prot.get("tst-dev:0.5.9", "") and "현재" in prot.get("tst-dev:0.6.4-rc2", "") + prot.get("tst-dev:0.6.4", "")
    and "보관" in prot.get("tst-dev:0.6.2", "") and "보관" in prot.get("tst-dev:0.6.1", ""))
chk("(a) images 삭제 대상: 0.6.0·0.5.8·옛 RC(0.6.4-rc1)·사용 안 하는 dangling 1개", dele == {"tst-dev:0.6.0", "tst-dev:0.5.8", "tst-dev:0.6.4-rc1", "<none> J"} and im["free_bytes"] == 13 * GB, )
chk("(a) dangling 사용 중 1개는 보호(이름 없이 개수)·다른 저장소(kordoc) 는 대상 아님", any(x["name"] == "dangling 1개" for x in im["protect"]) and not any("kordoc" in x for x in dele | set(prot)))
chk("(a) 회원 컨테이너 이름은 출력에 없음", "dev-alice" not in o and "dev-bob" not in o)
cn = it["canary"]; cd_ = {x["name"] for x in cn["delete"]}; cp = {x["name"]: x["why"] for x in cn["protect"]}
chk("(a) canary: 승격된 버전 컨테이너·보존 밖 데이터 삭제 / RC 버전·최근 2개 데이터 보호 / 형식 밖·링크 무시", cd_ == {"canary-0.6.4-a", "canary-0.6.4-b", "canary/0.6.1", "canary/0.6.2", "canary/0.6.3"}
    and "RC" in cp.get("canary-0.6.5-a", "") and "RC" in cp.get("canary/0.6.5", "") and "보존" in cp.get("canary/0.6.4", "") and not any("notver" in x or "0.5.0" in x for x in cd_ | set(cp)))
chk("(a) canary 확보 용량 = 컨테이너 2GB + 데이터", cn["free_bytes"] == 2 * GB + 3000)
bc = it["buildcache"]; chk("(a) buildcache: 승격 전 RC 0.6.5-rc1 이 있어 거부", bc["refuse"] and "승격 전 RC" in bc["refuse"] and not bc["delete"])
bk = it["backups"]; bp = {x["name"].split()[0]: x["why"] for x in bk["protect"]}
chk("(a) backups: 최신·최소 3개 보호, 나머지 3개 삭제 대상, 다른 태그 제외", bp.get("s0") == "가장 최근 백업" and "최소 3개" in bp.get("s1", "") and "최소 3개" in bp.get("s2", "")
    and {x["name"].split()[0] for x in bk["delete"]} == {"s3", "s4", "s5"} and "img1" not in o and bk["free_bytes"] is None and bk["confirm"] == "백업 3개 삭제")
ac = it["archives"]; ad = {x["name"] for x in ac["delete"]}
chk("(a) archives: 종류별 최신 2개 보존·옛 것 삭제·링크 제외·확인 문구", ad == {"TST-GOLDEN-IMAGES-20261101-010101.tar.zst", "TST-GOLDEN-IMAGES-20261115-010101.tar.zst", "migrate-tst-host-20261200.mig"}
    and ac["free_bytes"] == 2 * 102 + 60 and ac["confirm"] == "아카이브 3개 삭제" and "migrate-tst-link.mig" not in o)
chk("(a) 설정: 보관 30일(기본값)·아카이브 2개(기본값)", d["settings"] == {"archives_keep": 2, "archives_keep_source": "기본값", "backup_days": 30, "backup_days_source": "기본값"})
chk("(a) 출력에 내부 키(경로·ID) 없음", '"paths"' not in o and '"key"' not in o and "s0000" not in o)
rc, o = run("status"); chk("(a) 사람용 status", rc == 0 and "[images]" in o and "보호  tst-dev:0.6.4" in o)

# ---------- (b) plan = run ----------
base(); p = js("plan", "images", "--json")
rc, o = run("run", "images", "--yes", "--expect", p["fp"]); rms = [l.split()[3] for l in dlog() if l.startswith("docker image rm")]
chk("(b) run 성공·지운 것 = 계획 목록(태그 지정·ID 지정)", rc == 0 and set(rms) == {"tst-dev:0.6.0", "tst-dev:0.5.8", "tst-dev:0.6.4-rc1", "sha256:J"} and len(rms) == 4)
chk("(b) run 출력은 집계만(이름 없음)·상세는 0600 로그", "0.5.8" not in o and "RESULT: DONE" in o and oct(os.stat(os.path.join(FR, "var/lib/tst/disk-clean")).st_mode & 0o777) == "0o700"
    and all(oct(os.stat(os.path.join(FR, "var/lib/tst/disk-clean", f)).st_mode & 0o777) == "0o600" for f in os.listdir(os.path.join(FR, "var/lib/tst/disk-clean"))))
chk("(b) 다시 plan → 지울 것 없음", js("plan", "images", "--json")["delete"] == [] and run("run", "images", "--yes")[0] == 0)
base(); p = js("plan", "images", "--json"); s = state(); s["images"]["sha256:Y"] = I(["tst-dev:0.4.0"]); json.dump(s, open(DSTATE, "w"))
rc, o = run("run", "images", "--yes", "--expect", p["fp"]); chk("(b) plan 뒤 이미지가 늘면 거부(rc 3)·삭제 0", rc == 3 and "바뀌었습니다" in o and not mut())
base(); p = js("plan", "images", "--json"); s = state(); s["containers"].append({"id": "c9", "name": "dev-carol", "image": "sha256:E"}); json.dump(s, open(DSTATE, "w"))
rc, o = run("run", "images", "--yes", "--expect", p["fp"]); chk("(b) plan 뒤 회원 컨테이너가 옛 이미지를 쓰기 시작하면 거부·삭제 0", rc == 3 and not mut())
base(); p = js("plan", "canary", "--json"); rc, o = run("run", "canary", "--yes", "--expect", p["fp"])
chk("(b) canary run: 컨테이너 docker rm -f 이름 지정·데이터 삭제·RC canary 그대로", rc == 0 and sorted(l for l in mut()) == ["docker rm -f canary-0.6.4-a", "docker rm -f canary-0.6.4-b"]
    and sorted(os.listdir(os.path.join(FR, "srv/tst/canary"))) == ["0.5.0", "0.6.4", "0.6.5", "notver"] and any(c["name"] == "canary-0.6.5-a" for c in state()["containers"]))
chk("(b) 심볼릭 링크 canary(0.5.0 → /etc) 는 따라가지 않음", os.path.islink(os.path.join(FR, "srv/tst/canary/0.5.0")) and os.path.exists("/etc/passwd"))
p = js("plan", "archives", "--json"); f0 = os.path.join(AR, "TST-GOLDEN-IMAGES-20261101-010101.tar.zst"); open(f0, "a").write("more")
rc, o = run("run", "archives", "--yes", "--expect", p["fp"]); chk("(b) archives: plan 뒤 파일 크기가 바뀌면 거부·삭제 0", rc == 3 and os.path.exists(f0))
base(); rc, o = run("run", "images", "--yes", "--expect", "0" * 16); chk("(b) 틀린 지문 → rc 3·삭제 0", rc == 3 and not mut())
rc, o = run("run", "images", "--yes", "--expect", "zz"); chk("(b) 지문 형식 오류 → rc 2", rc == 2)
base(); s = state(); s["fail_rm"] = "tst-dev:0.5.8"; json.dump(s, open(DSTATE, "w")); rc, o = run("run", "images", "--yes")
chk("(b) 도중 실패 → 그 자리에서 멈춤(rc 1)·나머지 미삭제·보고", rc == 1 and "멈췄습니다" in o and "RESULT: FAILED" in o and len([l for l in dlog() if l.startswith("docker image rm")]) <= 4 and "tst-dev:0.5.8" not in o.split("—")[0])
base(); rc, o = subprocess.run([PY, "-I", TOOL, "run", "images"], capture_output=True, text=True, input="n\n", env={"PATH": BIN + ":/usr/bin:/bin", "TST_MAINT_LOCK": LOCK}).returncode, ""
chk("(b) --yes 없이 «n» → 아무것도 지우지 않음", rc == 0 and not mut())

# ---------- (c) 무작위 조합: 보호 항목은 절대 지워지지 않는다 ----------
rnd = random.Random(1999); bad = []
for n in range(60):
    vers = sorted({"0.%d.%d" % (rnd.randint(4, 6), rnd.randint(0, 9)) for _ in range(rnd.randint(1, 8))}, key=lambda v: tuple(map(int, v.split("."))))
    imgs = {}
    for k, v in enumerate(vers):
        i = "sha256:%02d%s" % (n, k); imgs[i] = I(["tst-dev:" + v] + (["tst-dev:%s-rc1" % v] if rnd.random() < .3 else []))
        if rnd.random() < .2: imgs["sha256:r%02d%d" % (n, k)] = I(["tst-dev:%s-rc%d" % (v, rnd.randint(2, 3))])
    if rnd.random() < .3:      # 같은 이미지에 두 버전 태그(현재·직전 중복 경계)
        ks = list(imgs); a_, b_ = rnd.choice(ks), rnd.choice(ks); imgs[a_]["tags"] += imgs.pop(b_)["tags"] if a_ != b_ else []
    for k in range(rnd.randint(0, 3)): imgs["sha256:d%02d%d" % (n, k)] = I([])
    allt = [t for x in imgs.values() for t in x["tags"]]; st_ = [t for t in allt if re.fullmatch(r"tst-dev:[0-9.]+", t)]
    ptr = rnd.choice(st_); prev = rnd.choice(st_ + [None, ptr])
    cts = [{"id": "c%d" % k, "name": "dev-m%d" % k, "image": rnd.choice(list(imgs))} for k in range(rnd.randint(0, 4))]
    put_state(imgs, cts, ptr=ptr, prev=prev)
    sv = tuple(map(int, ptr.split(":")[1].split(".")))
    must = {ptr} | ({prev} if prev else set()) | {t for t in allt if re.fullmatch(r"tst-dev:([0-9.]+)-rc\d+", t) and tuple(map(int, t.split(":")[1].split("-")[0].split("."))) > sv}
    used = {c["image"] for c in cts}
    rc, o = run("run", "images", "--yes")
    left = state()["images"]; lt = {t for x in left.values() for t in x["tags"]}
    lost = [t for t in must if t not in lt] + [i for i in used if i not in left]
    lower = sorted((t for t in st_ if tuple(map(int, t.split(":")[1].split("."))) < sv), key=lambda t: tuple(map(int, t.split(":")[1].split("."))))
    if lower and lower[-1] not in lt: lost.append(lower[-1])
    if rc != 0 or lost or any(" -f" in l or "--force" in l for l in dlog() if l.startswith("docker image rm")): bad.append((n, rc, lost, o[-300:]))
chk("(c) 무작위 60개 조합: 현재·직전·실행 중(회원 컨테이너)·승격 전 RC·바로 아래 버전은 한 번도 지워지지 않음 %s" % (bad[:1],), not bad)
put_state({"sha256:A": I(["tst-dev:0.6.4", "tst-dev:0.6.3"]), "sha256:B": I(["tst-dev:0.6.0"])}, [{"id": "c1", "name": "dev-a", "image": "sha256:A"}], ptr="tst-dev:0.6.4", prev="tst-dev:0.6.3")
p = js("plan", "images", "--json"); chk("(c) 경계: 현재=직전=실행 중 같은 이미지 → 그 이미지의 태그는 모두 보호", {x["name"] for x in p["delete"]} == set() and {"tst-dev:0.6.4", "tst-dev:0.6.3"} <= {x["name"] for x in p["protect"]})
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], ptr="garbage")
p = js("plan", "images", "--json"); chk("(c) 포인터를 못 읽으면 images 정리 거부", p["refuse"] and not p["delete"])

# ---------- (d) buildcache ----------
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB")
p = js("plan", "buildcache", "--json"); chk("(d) 디스크 부족·RC 없음 → 10GB 보관 기준 정리 계획(확보 20GB)", not p["refuse"] and p["free_bytes"] == 20 * GB and len(p["delete"]) == 1)
rc, o = run("run", "buildcache", "--yes", "--expect", p["fp"]); chk("(d) 실행(docker 29 help) = docker builder prune -f --reserved-space 10GB (전체 -a 없음)", rc == 0 and mut() == ["docker builder prune -f --reserved-space 10GB"])
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB", dk="old")
rc, o = run("run", "buildcache", "--yes"); chk("(d) 옛 docker help(--keep-storage 만) → docker builder prune -f --keep-storage 10GB", rc == 0 and mut() == ["docker builder prune -f --keep-storage 10GB"])
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB", dk="none")
rc, o = run("run", "buildcache", "--yes"); chk("(d) 두 플래그 모두 없음 → 거부 rc 2·prune 0(일괄 prune 폴백 없음)", rc == 2 and "정리하지 않습니다" in o and not mut())
put_state({"sha256:A": I(["tst-dev:0.6.4"]), "sha256:R": I(["tst-dev:0.6.5-rc1"])}, [], cache="30GB")
rc, o = run("run", "buildcache", "--yes"); chk("(d) RC 진행·승격 대기(승격 전 RC 태그) → 거부 rc 3·prune 0", rc == 3 and "승격" in o and not mut())
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB", pend={"stable": "0.6.4", "ver": "0.6.5", "rc": "tst-dev:0.6.5-rc1", "rc_ok": True})
rc, o = run("run", "buildcache", "--yes"); chk("(d) «RC 검증은 끝났고 승격 전»(state.json) → 거부·prune 0", rc == 3 and "승격 전" in o and not mut())
put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB", pend={"stable": "0.6.3", "ver": "0.6.4"})
chk("(d) 지난 stable 의 옛 state.json 은 승격 대기가 아님", not js("plan", "buildcache", "--json")["refuse"])
TOOL = mk_tool(0); put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="30GB")
p = js("plan", "buildcache", "--json"); rc, o = run("run", "buildcache", "--yes")
chk("(d) 디스크 여유 충분 → «필요 없음» 안내·prune 0", not p["delete"] and "필요가 없습니다" in p["note"] and rc == 0 and "정리할 것이 없습니다" in o and not mut())
TOOL = mk_tool(10 ** 9); put_state({"sha256:A": I(["tst-dev:0.6.4"])}, [], cache="8GB")
chk("(d) 캐시가 보관량 이하 → 할 일 없음", not js("plan", "buildcache", "--json")["delete"])

# ---------- (e) backups ----------
json.dump({"snaps": [{"id": "s%d" % i + "0" * 30, "short_id": "s%d" % i, "time": "2026-12-%02dT03:00:00Z" % (20 - i * 3), "tags": ["tst-dr"]} for i in range(6)]
          + [{"id": "img1", "short_id": "img1", "time": "2026-01-01T00:00:00Z", "tags": ["tst-img"]}]}, open(SNAPS, "w")); open(RLOG, "w").close()
p = js("plan", "backups", "--json"); rc, o = run("run", "backups", "--yes", "--expect", p["fp"])
left = [s["short_id"] for s in json.load(open(SNAPS))["snaps"]]; fl = [l for l in open(RLOG).read().splitlines() if l.startswith("restic forget") and "--dry-run" not in l]
chk("(e) run: 계획한 3개 ID 만 forget --prune·최신 3개와 다른 태그는 남음", rc == 0 and left == ["s0", "s1", "s2", "img1"] and len(fl) == 1 and fl[0].split()[2:5] == ["s3" + "0" * 30, "s4" + "0" * 30, "s5" + "0" * 30] and "--prune" in fl[0])
d = json.load(open(SNAPS)); d["force_remove"] = ["s0" + "0" * 30, "s1" + "0" * 30, "s2" + "0" * 30]; json.dump(d, open(SNAPS, "w"))
p = js("plan", "backups", "--json"); chk("(e) restic 정책이 최신 3개를 지우라 해도 보호(삭제 대상 0)", p["delete"] == [] and len(p["protect"]) == 3)
json.dump({"snaps": [{"id": "q%d" % i, "short_id": "q%d" % i, "time": "2026-12-0%dT00:00:00Z" % (i + 1), "tags": ["tst-dr"]} for i in range(2)]}, open(SNAPS, "w"))
p = js("plan", "backups", "--json"); chk("(e) 스냅샷 2개뿐 → 삭제 0·가장 최근은 «가장 최근 백업»", p["delete"] == [] and p["protect"][0]["why"] == "가장 최근 백업")
json.dump({"snaps": []}, open(SNAPS, "w")); rc, o = run("status")
chk("(e) 백업이 한 번도 없으면 «아직 백업 없음»(확인 못 함 아님)", rc == 0 and "아직 백업 없음" in o and "해석하지 못" not in o)
p = js("plan", "backups", "--json"); chk("(e) 백업 0개 → 삭제·보호 0", p["delete"] == [] and p["protect"] == [] and "error" not in p)
rc, o = run("plan", "backups", "--days", "3"); chk("(e) --days 범위 밖(3) → 거부 rc 2", rc == 2)

# ---------- (f) 일괄 prune 계열 ----------
alll = "\n".join(dlog()); src = open(os.path.join(SB, "@@PFX@@-disk-clean"), encoding="utf-8").read()
chk("(f) 이번 시험 전체의 docker 호출 기록에 일괄 prune 0(마지막 묶음)", not re.search(r"system prune|image prune|container prune|volume prune|prune -a|prune --all|-af\b", alll))
chk("(f) 소스에도 일괄 prune·강제 이미지 삭제 없음", not re.search(r'"system", "prune"|"image", "prune"|"prune", "-a|"--all"|"image", "rm", "-f"|"rmi"', src) and src.count('"builder", "prune"') == 2 and src.count('"builder", "prune", "-f"') == 1)

# ---------- (g) 정비 락 ----------
base(); fd = os.open(LOCK, os.O_CREAT | os.O_RDWR, 0o644); fcntl.flock(fd, fcntl.LOCK_EX); os.write(fd, b"golden-rc pid=1\n")
res = [run("run", x, "--yes")[0] for x in ("images", "canary", "buildcache", "backups", "archives")]
chk("(g) 정비 락 사용 중 → 모든 run 75·변경 0", res == [75] * 5 and not mut())
d = js("status", "--json"); chk("(g) status 는 동작하고 각 항목이 «정비 작업» 거부로 표시·삭제 대상 비움", d["maint_busy"] is True and all(d["items"][x].get("refuse") and not d["items"][x]["delete"] for x in d["items"] if "error" not in d["items"][x]))
fcntl.flock(fd, fcntl.LOCK_UN); os.close(fd)

# ---------- (i) 이관 묶음 미열람 + 보관 설정 ----------
p = js("plan", "archives", "--json"); rc, o = run("run", "archives", "--yes", "--expect", p["fp"])
chk("(i) archives run: 열지 않고(open 감사 훅 미발동) 최신 2개 밖만 삭제(동반 파일 포함)", rc == 0 and sorted(f for f in os.listdir(AR)) == sorted(
    ["TST-GOLDEN-IMAGES-%s.tar.zst%s" % (n, e) for n in ("20261201-010101", "20261205-010101") for e in ("", ".sha256", ".images.txt")]) and not os.path.exists(os.path.join(MIG, "migrate-tst-host-20261200.mig"))
    and os.path.exists(os.path.join(MIG, "migrate-tst-host-20261202.mig")) and os.path.islink(os.path.join(MIG, "migrate-tst-link.mig")))
rc, o = run("set", "archives-keep", "1", "--plan"); chk("(D) set --plan: 줄이면 경고·지워질 개수·설정 불변", rc == 0 and "더 많이 지워집니다" in o and "지워질 것 2개" in o and "DISK_ARCHIVES_KEEP" not in open(SITE).read())
rc, o = run("set", "archives-keep", "1"); chk("(D) set: site.env 에 기록·백업본 0600", rc == 0 and "DISK_ARCHIVES_KEEP=1" in open(SITE).read() and any(f.startswith("site.env.bak.") and os.stat(os.path.join(FR, "etc/tst", f)).st_mode & 0o777 == 0o600 for f in os.listdir(os.path.join(FR, "etc/tst"))))
chk("(D) 바뀐 보관 개수가 계획에 반영(1개)", js("status", "--json")["settings"]["archives_keep"] == 1 and len(js("plan", "archives", "--json")["delete"]) == 2)
chk("(D) 범위 밖·형식 오류 거부(rc 2)", all(run("set", "archives-keep", v)[0] == 2 for v in ("0", "101", "x", "-1", "1.5")))
rc, o = run("set", "backup-days", "45"); chk("(D) set backup-days → backup-retention set 위임", rc == 0 and "BACKUP_RETENTION_DAYS=45" in open(SITE).read())
chk("(D) 보관 일수 반영", js("status", "--json")["settings"]["backup_days"] == 45)
chk("사용법 오류 rc 2", all(run(*a)[0] == 2 for a in (("bogus",), ("run",), ("run", "nope"), ("plan", "images", "--days", "9"), ("run", "images", "--json"), ("set", "x", "1"), ())))
open(os.path.join(MIG, "probe.mig"), "w").close()
rc = subprocess.run([PY, "-I", "-c", HOOK + "open(%r)" % os.path.join(MIG, "probe.mig")]).returncode
chk("(i) 감사 훅 자체 시험(열면 99)", rc == 99)

shutil.rmtree(T, ignore_errors=True)
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
