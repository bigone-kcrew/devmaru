#!/usr/bin/env python3
"""용어 사전 검사: docs/TERMS.md 의 «금지 표현» 블록(terms-lint)을 읽어, 화면·명령 출력·설치 화면·문서에 금지 표현이 다시 들어오지 않았는지 본다.
실행: python3 -I kit/tests/terms_lint_test.py
- 파이썬 도구는 ast 로 문자열 상수만 본다(주석·docstring 제외). 셸·HTML·JS 는 줄 단위로 보고 `#`·`//` 로 시작하는 줄과 줄 끝 `  # 주석` 은 뺀다. 마크다운은 전체.
- CHANGELOG·changelog-parts(지난 기록), 회원용 포털·Golden 안의 문서(tree/portal·tree/golden), 시험 파일은 대상이 아니다.
- ALLOW: 다른 도구가 찾는 출력 줄·명령 이름처럼 바꾸면 안 되는 자리. (파일 조각, 줄에 들어 있는 글자, 금지 정규식) — 셋 다 맞아야 허용."""
import ast, os, re, sys

KIT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB = ("tree/host/sbin/@@PFX@@-admin-web", "tree/host/sbin/@@PFX@@-admin-helper")
ALLOW = [
    # 방화벽 상태 줄 — <접두어>-ssh-port 가 «롤백 대기 중» 을 찾아 확정 대기를 판정한다
    ("@@PFX@@-firewall", "롤백 대기 중", "롤백"), ("@@PFX@@-ssh-port", '"롤백 대기 중" in out', "롤백"),
    # service-update 결과 줄 — 웹 관리 화면(SVC_NOTE_KEYS)이 이 글자로 결과를 고른다
    ("@@PFX@@-service-update", "롤백 완료", "롤백"), ("@@PFX@@-service-update", "롤백 후에도 올라오지 않음", "롤백"),
    ("@@PFX@@-service-update", "롤백합니다", "롤백"), ("@@PFX@@-admin-web", "SVC_NOTE_KEYS", "롤백"),
    ("@@PFX@@-admin-web", "롤백 후에도 올라오지 않음\" in x", "롤백"),
    # member-db-setup 상태 줄 — 웹 도우미(DB_OUT_OK)가 이 줄만 화면에 옮긴다
    ("@@PFX@@-member-db-setup", "보관 중인 role 입니다", "보관 중인 role"), ("@@PFX@@-admin-helper", "DB_OUT_OK", "보관 중인 role"),
    ("@@PFX@@-member-db-setup", "멤버는 컨테이너에서", "멤버"), ("@@PFX@@-admin-helper", "DB_OUT_OK", "멤버"),
    # 생성되는 Caddy 설정 파일 안의 주석 — 기존 서버 파일과 바이트 비교(crawlguard 시험)되거나 한 번만 덧붙는 줄
    ("@@PFX@@-app-sync", "자동 생성, 직접 수정하지 말 것", "멤버"), ("@@PFX@@-app-sync", "# 멤버 동적 앱 공개", "멤버"),
    ("@@PFX@@-paseo-caddy", "# Paseo 직접 연결", "멤버"), ("@@PFX@@-site-caddy", "# 멤버 사이트 공개", "멤버"),
    # 명령·태그·유닛 이름(영어 식별자 안의 rollback 은 대상이 아님 — 한국어 «롤백» 이 이름의 일부인 경우만)
    ("docs/SERVICE-UPDATE.md", "<접두어>-rollback/", "롤백"),
    # 사전 자체
    ("docs/TERMS.md", "", ""),
]
SKIP_DIRS = ("tree/portal", "tree/golden", "tests", "docs/changelog-parts", "tree/managed-mcp", "out", "__pycache__")

def rules():
    t = open(os.path.join(KIT, "docs/TERMS.md"), encoding="utf-8").read()
    m = re.search(r"```terms-lint\n(.*?)```", t, re.S)
    assert m, "TERMS.md 에 terms-lint 블록이 없습니다"
    out = []
    for ln in m.group(1).splitlines():
        if not ln.strip(): continue
        pat, rest = ln.split(" → ", 1); good, scope = rest.rsplit(" @ ", 1)
        out.append((re.compile(pat), pat, good.strip(), scope.strip()))
    assert len(out) >= 10, "규칙이 너무 적습니다"
    return out

def targets():
    fs = ["README.md", "AGENTS.md", "install.sh", "install-mac.sh", "lib/wizard.html", "tree/ops/index.html"]
    for d in ("docs", "stages", "bin", "tree/host"):
        for r, ds, names in os.walk(os.path.join(KIT, d)):
            rel = os.path.relpath(r, KIT)
            ds[:] = [x for x in ds if not any(os.path.join(rel, x).startswith(s) or x == s for s in SKIP_DIRS)]
            fs += [os.path.join(rel, n) for n in names]
    return [f for f in sorted(set(fs)) if os.path.isfile(os.path.join(KIT, f)) and not any(f.startswith(s) for s in SKIP_DIRS)]

def is_py(text, f): return f.endswith(".py") or text.startswith("#!/usr/bin/env python3") or text.startswith("#!/usr/bin/python3")

def py_strings(text):
    """(줄 번호, 문자열) — docstring 은 뺀다."""
    tree = ast.parse(text); doc = set()
    for n in ast.walk(tree):
        if isinstance(n, (ast.Module, ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) and n.body and isinstance(n.body[0], ast.Expr) and isinstance(n.body[0].value, ast.Constant):
            doc.add(id(n.body[0].value))
    lines = text.split("\n")
    return [(n.lineno, n.value, lines[n.lineno - 1]) for n in ast.walk(tree) if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in doc]

def line_items(text, f):
    md = f.endswith(".md")
    for i, l in enumerate(text.split("\n"), 1):
        s = l.lstrip()
        if not md and (s.startswith("#") or s.startswith("//")): continue
        code = l if md else re.split(r"\s{2,}#\s|\t#\s|;\s*#\s", l)[0]
        yield i, code, l

def allowed(f, line, pat):
    return any(a in f and (not b or b in line) and (not p or p == pat) for a, b, p in ALLOW)

def main():
    R = rules(); bad = []; n_files = 0
    for f in targets():
        try: text = open(os.path.join(KIT, f), encoding="utf-8").read()
        except (UnicodeDecodeError, OSError): continue
        if not re.search(r"[가-힣]", text): continue
        n_files += 1
        items = None
        if is_py(text, f):
            try: items = py_strings(text)
            except SyntaxError: items = None
        if items is None: items = list(line_items(text, f))
        for ln, s, full in items:
            for rx, pat, good, scope in R:
                if scope == "web" and not any(f == w for w in WEB): continue
                if rx.search(s) and not allowed(f, full, pat): bad.append(f"{f}:{ln}: «{rx.search(s).group(0)}» → {good}   | {full.strip()[:140]}")
    for b in bad: print("  실패", b)
    print(f"대상 파일 {n_files}개 · 규칙 {len(R)}개 · 위반 {len(bad)}건")
    # 검사기 자체가 동작하는지: 금지 표현이 든 가짜 문자열을 잡아야 한다
    assert any(rx.search("공개 끄기") for rx, *_ in R) and any(rx.search("vault 비우기") for rx, *_ in R), "규칙이 기본 금지 표현을 잡지 못합니다"
    assert n_files > 50, "검사 대상이 너무 적습니다(경로가 바뀌었는지 확인)"
    print("통과" if not bad else "실패"); return 1 if bad else 0

if __name__ == "__main__": sys.exit(main())
