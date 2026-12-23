#!/usr/bin/env bash
# 1.9.3 시험 — 포털 페이지가 조립된 채로 실린다(이전 릴리스는 {{FAVICON}}·{{NAV}} 등 조각이 그대로 배포됐다). VM 없이 돈다.
# kit/tree 복사 → 렌더(render.py, 접두어 devmaru) 결과의 portal/guide/skills/tools 를 본다.
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); X="$H/tests"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -a "$H/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I "$X/render.py" "$T/tree" "$T/r" --pfx devmaru --domain example.org >/dev/null || { echo "실패: render.py"; exit 1; }
python3 -I - "$T/r/portal" "$T/tree/portal" "$H/lib/wizard.html" <<'PY'
import os, re, sys
d, tree, wiz = sys.argv[1:]
P = F = 0
def chk(name, ok):
    global P, F
    print(("  성공: " if ok else "  실패: ") + name); P += bool(ok); F += not ok
# 페이지 → nav 에서 현재 위치여야 하는 항목(href 끝)
PAGES = {"portal": "example.org/", "guide": "/guide/", "skills": "/skills/", "tools": "/tools/"}
for p, want in PAGES.items():
    print(f"== {p}.html")
    h = open(os.path.join(d, p + ".html"), encoding="utf-8").read()
    chk("조각({{…}}) 0개", not re.search(r"\{\{[A-Z_]+\}\}", h))
    styles = "".join(re.findall(r"<style\b[^>]*>(.*?)</style>", h, re.S))
    chk("<style> 안에 공통 CSS(.site-head·.site-nav)", ".site-head" in styles and ".site-nav" in styles)
    chk("파비콘 링크", re.search(r'<link rel="icon" href="data:image/svg\+xml', h) is not None)
    chk("테마 초기화 스크립트", 'id="theme-btn"' in h and "data-theme" in h)
    nav = re.search(r'<nav class="site-nav".*?</nav>', h, re.S)
    cur = re.findall(r'<a href="([^"]*)" aria-current="page"', nav.group(0)) if nav else []
    chk(f"nav aria-current 가 한 항목({want})에만 — {cur}", len(cur) == 1 and cur[0].endswith(want))
    chk("nav 링크 5개", nav is not None and nav.group(0).count("<a ") == 5)
    chk("이름 토큰(@@…@@) 없음", "@@" not in h)
s = open(os.path.join(d, "skills.html"), encoding="utf-8").read()
print("== skills.html 데이터 조각")
chk("Superpowers 카드 15개", s.count("data-sp-skill=") == 15)
chk("Core 안내 문구(ls /opt/devmaru/skills)", "ls /opt/devmaru/skills" in s)
chk("LICENSE_NOTES·CATALOG_UPSTREAM 은 빈 객체", "const LICENSE_NOTES = {};" in s and "const CATALOG_UPSTREAM = {};" in s)
import re as _re
chk("Core 스킬 수가 운영 값(24)으로 남지 않음(킷 Golden 은 26종)", not _re.search(r"Core Skills?\W{0,8}24|Core 24개|<b>24</b>", s))
chk("Core 스킬 수 26 이 메타·요약·제목·본문에 일관되게 있음", all(k in s for k in ("Core Skill 26개와, 필요할 때", "<b>26</b>", "Core Skills&nbsp;· 26", "Core 26개와는 별개", "Core 26개에 포함")))
print("== 설치 마법사(lib/wizard.html)")
w = open(wiz, encoding="utf-8").read()
chk("마법사: 파비콘(data: SVG)·theme-color 라이트/다크 2개·제목 «설치 · 이름»", re.search(r'<link rel="icon" href="data:image/svg\+xml', w) is not None and w.count('name="theme-color"') == 2 and re.search(r"<title>설치 · [^<]+</title>", w) is not None)
chk("마법사: 특정 운영 환경 단어 0건", not re.search("|".join(("kun" + "ion", "k-" + "union", "ai-" + "club", "AI " + "Club", "kstar" + "tup")), w, re.I))
print("== tree")
left = sorted(set(os.listdir(tree)) & {"assemble.py", "nav.html", "shared.css", "shared.js", "theme.html", "favicon.txt", "status.html"})
chk(f"조립 부품은 조립 뒤 제거됨 {left}", not left)
print(f"== 결과: 통과 {P} · 실패 {F}"); sys.exit(1 if F else 0)
PY
