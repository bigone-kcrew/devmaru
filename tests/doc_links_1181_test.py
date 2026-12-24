#!/usr/bin/env python3
"""문서 링크 검사(1.18.1 README 정비) — README.md·AGENTS.md·docs/*.md 의 상대 링크가 가리키는 파일이 있는지,
#앵커가 대상 .md 의 제목(GitHub 규칙)과 맞는지 본다. 외부 주소(http·mailto)는 보지 않는다. 네트워크 없음.
   실행: python3 -I kit/tests/doc_links_1181_test.py"""
import sys; sys.dont_write_bytecode = True
import glob, os, re

KIT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LINK = re.compile(r"\]\(([^)\s]+)\)|<img[^>]*\ssrc=\"([^\"]+)\"")
P = [0, 0]


def anchors(path):
    out = set()
    for ln in open(path, encoding="utf-8"):
        m = re.match(r"#{1,6} (.+)", ln)
        if m:
            t = re.sub(r"`|\*\*", "", m.group(1).strip()).lower()
            out.add(re.sub(r"[^\w\- ]", "", t).replace(" ", "-"))
    return out


files = [os.path.join(KIT, f) for f in ("README.md", "AGENTS.md")] + sorted(glob.glob(os.path.join(KIT, "docs", "*.md")))
bad = []
for f in files:
    text = re.sub(r"```.*?```", "", open(f, encoding="utf-8").read(), flags=re.S)   # 코드 블록 안은 링크가 아님
    for m in LINK.finditer(text):
        u = m.group(1) or m.group(2)
        if re.match(r"[a-z]+:", u) or u.startswith("<"):
            continue
        path, _, frag = u.partition("#")
        tgt = os.path.normpath(os.path.join(os.path.dirname(f), path)) if path else f
        rel = os.path.relpath(f, KIT)
        if not os.path.exists(tgt):
            bad.append("%s → %s (파일 없음)" % (rel, u))
        elif frag and tgt.endswith(".md") and frag.lower() not in anchors(tgt):
            bad.append("%s → %s (앵커 없음)" % (rel, u))
for b in bad:
    print("  실패 " + b)
P[0 if not bad else 1] += 1
print("  %s 상대 링크 %d개 문서 검사(깨진 링크 %d)" % ("통과" if not bad else "실패", len(files), len(bad)))
readme = open(os.path.join(KIT, "README.md"), encoding="utf-8").read()
for name, ok in (("README 는 짧게(120줄 이하)", readme.count("\n") <= 120),
                 ("README 에 5개 절(무엇·누구·3단계 설치·첫 할 일·더 읽을 문서)", all(h in readme for h in ("## 이게 무엇인가요", "## 누구를 위한 것인가요", "## 설치 — 3단계", "## 설치가 끝나면", "## 더 읽을 문서"))),
                 ("옮긴 하위 문서가 README 에서 링크됨", "docs/OVERVIEW.md" in readme and "docs/ADMIN-WEB.md" in readme)):
    P[0 if ok else 1] += 1
    print("  %s %s" % ("통과" if ok else "실패", name))
print("통과 %d · 실패 %d" % tuple(P))
sys.exit(1 if P[1] else 0)
