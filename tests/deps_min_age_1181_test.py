#!/usr/bin/env python3
"""1.18.1 공급망 숙성 48시간 규칙 시험 — 숙성 시간은 Golden Dockerfile 의 ARG DEPS_MIN_AGE_HOURS 한 곳에서 정하고,
빌드(npm --before·uv --exclude-newer)와 golden-auto 채택 기준이 같은 값을 쓰는지 본다. 운영 파일·네트워크 없음.
   실행: python3 -I kit/tests/deps_min_age_1181_test.py"""
import sys; sys.dont_write_bytecode = True
import contextlib, importlib.machinery, importlib.util, io, json, os, re, shutil, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__)); KIT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(KIT, "lib"))
import devmaru_render as RD      # noqa: E402

P = [0, 0]


def T(name, ok):
    P[0 if ok else 1] += 1
    print("  %s %s" % ("통과" if ok else "실패", name))


rd = lambda p: open(os.path.join(KIT, p), encoding="utf-8").read()
DF = rd("tree/golden/Dockerfile"); GA = rd("tree/host/sbin/@@PFX@@-golden-auto")

print("== 1. 값은 Dockerfile ARG 한 곳")
args = re.findall(r"(?m)^ARG DEPS_MIN_AGE_HOURS=(\d+)\s*$", DF)
T("Dockerfile: ARG DEPS_MIN_AGE_HOURS=48 한 줄", args == ["48"])
uses = [ln for ln in DF.splitlines() if "npm_config_before=" in ln or "UV_EXCLUDE_NEWER=" in ln]
T("npm --before·uv --exclude-newer 줄(%d개)이 모두 ${DEPS_MIN_AGE_HOURS} 를 씀" % len(uses),
  len(uses) >= 5 and all('-${DEPS_MIN_AGE_HOURS} hours' in ln for ln in uses))
T("golden-auto 에 숫자로 박은 숙성 시간 없음(MIN_AGE_H = 72 같은 줄)", not re.search(r"(?m)^MIN_AGE\w*\s*=\s*\d", GA))
T("문서·스크립트에 옛 «숙성 72시간» 문구 없음", not any(re.search(r"(숙성|게시 뒤) ?72 ?시간", rd(p)) for p in
  ("docs/GOLDEN-AUTO.md", "README.md", "docs/OVERVIEW.md", "tree/host/sbin/@@PFX@@-golden-auto", "tree/host/scripts/@@PFX@@-golden-rc")))

print("== 2. golden-auto 채택 기준 = Dockerfile 값")
TMP = tempfile.mkdtemp(prefix="age48."); SRC = TMP + "/src"; OUT = TMP + "/out"
os.makedirs(SRC + "/host/sbin"); shutil.copy(os.path.join(KIT, "tree/host/sbin/@@PFX@@-golden-auto"), SRC + "/host/sbin/")
RD.render_tree(SRC, OUT, RD.values(dict(PFX="tst", BRAND="Tst", DOMAIN="example.org")))
ld = importlib.machinery.SourceFileLoader("ga", OUT + "/host/sbin/tst-golden-auto")
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("ga", ld)); ld.exec_module(m)
m.DOCKERFILE = os.path.join(KIT, "tree/golden/Dockerfile")
T("킷 Dockerfile 에서 읽은 값 48", m.min_age_h() == 48)
NOW = time.time(); m.now = lambda: NOW; m.PLAN = True; m.notify = lambda *a, **k: None
m.auto_names = lambda: {"Codex", "pnpm"}


class R:
    returncode = 0
    stdout = json.dumps({"upstream": [{"name": "Codex", "state": "new", "pinned": "0.1.0", "latest": "0.1.1"},
                                      {"name": "pnpm", "state": "new", "pinned": "1.0.0", "latest": "1.0.1"}]})


m.golden = lambda *a, **k: R()


def cand(arg, ages):
    open(TMP + "/Dockerfile", "w").write("" if arg is None else "ARG DEPS_MIN_AGE_HOURS=%s\n" % arg)
    m.DOCKERFILE = TMP + "/Dockerfile"
    m.published = lambda n, v: (NOW - ages[n] * 3600, None)
    run = {}
    with contextlib.redirect_stdout(io.StringIO()):
        try:
            m.stage_candidates(run, {})
        except m.Stop as e:
            return "STOP " + str(e.args)
    return run


r = cand(48, {"Codex": 49, "pnpm": 47})
T("48: 49시간 → 채택 · 47시간 → 숙성 대기", r["pins"] == {"Codex": "0.1.1"} and any("pnpm 1.0.1" in a for a in r["aging"]))
r = cand(24, {"Codex": 25, "pnpm": 23})
T("ARG 를 24 로 바꾸면 기준도 24(25시간 채택 · 23시간 대기)", r["pins"] == {"Codex": "0.1.1"} and any("pnpm" in a for a in r["aging"]))
r = cand(None, {"Codex": 99, "pnpm": 99})
T("ARG 를 못 읽으면 채택하지 않고 멈춤(주의)", isinstance(r, str) and "DEPS_MIN_AGE_HOURS" in r)

shutil.rmtree(TMP)
print("통과 %d · 실패 %d" % tuple(P))
sys.exit(1 if P[1] else 0)
