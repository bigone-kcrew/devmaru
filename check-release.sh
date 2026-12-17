#!/usr/bin/env bash
# 릴리스 점검: 비밀 패턴(검사기 자체 시험 포함) · 조직 이름 잔여(kit 소스 · tree) · 두 접두어 렌더링·문법. 실패하면 비-0.
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; T="$H/tree"; bad=0
# 운영 식별자 정규식은 소유자 폴더 전용 파일(internal-words.conf)에서 읽는다. 공개 저장소에는 없으므로 단어 검사는 건너뛰고, 있으면 .devmaru-denylist 의 단어로 대신한다.
WORDS=0; ORG='(?!)'; R_AICLUB='(?!)'; R_KUNION='(?!)'; R_ORGMEM='(?!)'; R_DOOB='(?!)'; R_DOOB_SAMPLE=''; STRICT='(?!)'; STRICT_ALLOW='(?!)'
if [ -f "$H/internal-words.conf" ]; then . "$H/internal-words.conf"; WORDS=1
else for c in "$H/.devmaru-denylist" "$H/../.devmaru-denylist"; do [ -s "$c" ] && { w=$(sed 's/#.*//;s/^[[:space:]]*//;s/[[:space:]]*$//;/^$/d' "$c" | sed 's/[][\.^$*+?(){}|]/\\&/g' | paste -sd'|'); [ -n "$w" ] && { ORG="(?i)($w)"; WORDS=2; }; break; }; done; fi
export R_AICLUB R_KUNION R_ORGMEM R_DOOB STRICT STRICT_ALLOW
echo "== 1. 비밀 패턴"
HIGH='-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|(^|[^A-Za-z0-9])sk-[A-Za-z0-9_-]{24,}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16}'
P=$(mktemp -d); printf 'gh%s_%s\n' p "$(printf 'a%.0s' $(seq 36))" > "$P/planted"
grep -rIlE -e "$HIGH" "$P" >/dev/null || { echo "실패: 검사기 자체 시험 실패"; exit 1; }; rm -rf "$P"
n=$(grep -rIlE --exclude-dir=.git -e "$HIGH" "$H" 2>/dev/null | wc -l); [ "$n" = 0 ] && echo "성공: 강한 비밀 패턴 0건(검사기 자체 시험 통과)" || { echo "실패: 비밀 패턴 $n 개 파일"; grep -rIlE --exclude-dir=.git -e "$HIGH" "$H"; bad=1; }
echo "== 2. 조직 이름 잔여(kit 소스 · tree)"
if [ "$WORDS" = 0 ]; then   # 판정(통과/실패)은 바꾸지 않는다 — 눈에 띄게 경고만 한다
  echo "경고: ============================================================"
  echo "경고: 조직 이름·내부 문자열 검사가 «실행되지 않았습니다» (internal-words.conf·.devmaru-denylist 없음 — 공개 저장소 기본)"
  echo "경고: 공개 전에 저장소 루트에 .devmaru-denylist 를 만들어 막을 단어(조직·서버·도메인·개인 경로)를 한 줄에 하나씩 적으세요 — 예시: dev/denylist.example (docs/RELEASING.md 3절)"
  echo "경고: ============================================================"
fi
EXC="^$T/\|/README.md\|/THIRD_PARTY.md\|/docs/\|/check-release.sh\|/install.sh\|/install-mac.sh\|/internal-words.conf\|/tests/install_mac_test.sh\|/tests/source_select_test.sh"   # tree 는 아래 잔여 검사가 본다
n=$(grep -rIPl --exclude-dir=.git "$ORG" "$H" 2>/dev/null | grep -v "$EXC" | wc -l); [ "$n" = 0 ] && echo "성공: kit 소스 0건" || { echo "실패: kit 소스 $n 개 파일"; grep -rIPl --exclude-dir=.git "$ORG" "$H" | grep -v "$EXC"; bad=1; }
# tree 잔여 검사(옛 export-kit 의 검사와 같은 규칙: 보호 단어는 빼고, 서드파티 golden/plugins 와 의도된 주소 파일 2개는 제외)
python3 -I - "$T" <<'PY' && echo "성공: tree 잔여 검사 통과" || { echo "실패: tree 잔여 검사"; bad=1; }
import os, re, sys
t = sys.argv[1]
VERBATIM = ["golden/plugins"]
ALLOW = {"managed-mcp/remote-services.candidates.json", "host/sbin/@@PFX@@-update"}   # 후보 서비스 주소 · 공개 저장소(릴리스 조회) 주소
PROT = re.compile(r"ai-fabrix|ai-naver-clovastudio-summary|ai-title|ai-powered|ai-vault")   # ai-vault: obsidian 모듈의 회원 쪽 이름(~/vault/.ai-vault/ai-vault — 접두어가 아님)
RESIDUAL = {
    "ai-접두어": re.compile(r"(?<![A-Za-z0-9-])ai-[a-z]"),
    "조직 이름(A)": re.compile(os.environ["R_AICLUB"], re.I),
    "운영 도메인": re.compile(os.environ["R_KUNION"]),
    "조직·회원": re.compile(os.environ["R_ORGMEM"]),
    "운영 계정": re.compile(os.environ["R_DOOB"]),
}
bad = 0
for root, dirs, files in os.walk(t):
    dirs[:] = [d for d in dirs if d != "__pycache__"]
    for f in files:
        p = os.path.join(root, f); rel = os.path.relpath(p, t)
        if any(rel.startswith(v) for v in VERBATIM) or rel in ALLOW: continue
        try: tt = PROT.sub("", open(p, encoding="utf-8").read())
        except Exception: continue
        for k, rx in RESIDUAL.items():
            n = len(rx.findall(tt))
            if n: bad += n; print(f"    잔여 [{k}] {n}건  {rel}")
sys.exit(1 if bad else 0)
PY
echo "== 2a. README 버전 표기(고정 버전 대신 토큰 — 빌드가 현재 VERSION 으로 채운다)"
if [ ! -f "$H/make-repo.sh" ]; then echo "안내: 공개 저장소(make-repo.sh 없음) — README 는 이미 빌드가 버전을 채운 상태라 건너뜀"
else [ "$(grep -c '@@VERSION@@' "$H/README.md")" -ge 2 ] && ! grep -qE 'releases/tag/v[0-9]+\.[0-9]+\.[0-9]+|· [0-9]+\.[0-9]+\.[0-9]+ 베타' "$H/README.md" && echo "성공: README 버전은 @@VERSION@@ 토큰" || { echo "실패: README 에 고정 버전이 있거나 @@VERSION@@ 토큰이 없다(릴리스 링크·베타 표기)"; bad=1; }
fi
echo "== 2b. Golden 도구·버전 파일"
grep -qxE '[0-9]+\.[0-9]+\.[0-9]+' "$T/golden/GOLDEN_VERSION" && echo "성공: GOLDEN_VERSION 형식" || { echo "실패: GOLDEN_VERSION 은 X.Y.Z 한 줄이어야 한다"; bad=1; }
for s in check rc selftest canary changes promote progress; do [ -x "$T/host/scripts/@@PFX@@-golden-$s" ] && grep -q "@@PFX@@-golden-$s" "$T/links.list" || { echo "실패: Golden 도구 $s 가 tree 에 없거나 sbin 링크가 없다"; bad=1; }; done; [ -x "$T/host/sbin/@@PFX@@-golden" ] && [ -x "$T/host/sbin/@@PFX@@-golden-update-all" ] || { echo "실패: @@PFX@@-golden 또는 @@PFX@@-golden-update-all 없음"; bad=1; }
echo "== 2c. 포털 조립({{…}} 조각이 남은 .html 없음 — tree · 렌더 결과 · tarball)"
PH='\{\{[A-Z_]+\}\}'; printf '<p>{{NAV}}</p>\n' | grep -qP "$PH" || { echo "실패: 조각 검사 패턴 자체 시험"; bad=1; }
n=$(grep -rlP --include='*.html' "$PH" "$T" 2>/dev/null | wc -l); [ "$n" = 0 ] && echo "성공: tree 의 .html 에 조각 0건" || { echo "실패: tree 의 .html $n 개에 조립 안 된 조각"; grep -rlP --include='*.html' "$PH" "$T"; bad=1; }
for p in portal guide skills tools; do [ -s "$T/portal/$p.html" ] || { echo "실패: tree 에 portal/$p.html 없음"; bad=1; }; done
TB="${KIT_TARBALL:-}"   # 만든 tarball 도 보려면 KIT_TARBALL=<경로>(make-kit.sh 는 tar 직전에 같은 검사를 한다 — 여기서 out/ 의 옛 tarball 을 기본으로 보면 make-kit 전에 도는 publish 가 막힌다)
if [ -n "$TB" ]; then
  X=$(mktemp -d); tar -xzf "$TB" -C "$X" --wildcards '*/tree/portal/*' 2>/dev/null
  k=$(find "$X" -path '*/tree/portal/*.html' | wc -l); n=$(grep -rlP --include='*.html' "$PH" "$X" 2>/dev/null | wc -l)
  [ "$k" -ge 4 ] && [ "$n" = 0 ] && echo "성공: tarball($(basename "$TB")) portal/ .html ${k}개 조각 0건" || { echo "실패: tarball($(basename "$TB")) portal/ .html ${k}개 중 $n 개에 조각 — make-kit.sh 로 다시 만드세요"; bad=1; }
  rm -rf "$X"
else echo "안내: tarball 검사 건너뜀(KIT_TARBALL 미지정)"; fi
echo "== 2d. 파일 모드 목록(PERMS.list ≡ tree — git 은 755/644 만 추적하므로 그 밖의 모드는 목록으로 복원한다)"
python3 -I - "$T" "$H/PERMS.list" <<'PY' && echo "성공: PERMS.list 가 tree 의 755/644 밖 모드와 일치" || { echo "실패: PERMS.list 와 tree 모드 불일치"; bad=1; }
import os, sys
t, lst = sys.argv[1:3]
want = {}
for ln in open(lst, encoding="utf-8"):
    if ln.strip() and not ln.startswith("#"):
        m, p = ln.split(None, 1); want[p.strip()] = int(m, 8)
bad = 0; seen = set()
for root, dirs, files in os.walk(t):
    for f in files:
        p = os.path.join(root, f); rel = os.path.relpath(p, t); m = os.lstat(p).st_mode & 0o7777; seen.add(rel)
        if rel in want:
            collapsed = 0o755 if m & 0o111 else 0o644   # git clone 으로 모드가 줄어든 사본도 허용(빌드가 복원한다)
            if m != want[rel] and m != collapsed: print(f"    모드 다름 {rel}: 실제 {m:o} 목록 {want[rel]:o}"); bad += 1
        elif m not in (0o755, 0o644): print(f"    목록에 없는 특수 모드 {rel}: {m:o}"); bad += 1
for rel in want:
    if rel not in seen: print(f"    목록의 파일이 tree 에 없음: {rel}"); bad += 1
sys.exit(1 if bad else 0)
PY
echo "== 2e. 공개 대상 추가 파일(dev·tests·.github 등) — 비공개 도구 제외 · 내부 식별자"
compgen -G "$H/dev/*kun?ion*" >/dev/null && { echo "실패: 공개 저장소에 비공개 도구(운영 서버 가져오기 도구)가 있다: $(ls "$H"/dev/*kun?ion*)"; bad=1; }
if [ -x "$H/public-files.sh" ]; then
python3 -I - "$H" <<'PY' && echo "성공: 공개 추가 파일 검사 통과(비공개 도구 제외·내부 식별자 0건)" || { echo "실패: 공개 추가 파일 검사"; bad=1; }
import os, re, subprocess, sys
h = sys.argv[1]; root = os.path.dirname(h)
rows = [l.split("\t") for l in subprocess.check_output([os.path.join(h, "public-files.sh")], text=True).splitlines()]
dest = {r[1] for r in rows}; bad = 0
for d in sorted(dest):   # 비공개 도구(운영 서버 가져오기 도구와 그 시험)와 비공개 목록·단어 파일은 어떤 이름으로도 공개 목록에 없어야 한다
    if re.search(r"kun.?ion", d) or d in ("internal-words.conf", "dev/PRIVATE.list", "tests/PRIVATE.list"): print("    공개 목록에 있으면 안 됨:", d); bad += 1
strict, allow = os.environ["STRICT"], os.environ["STRICT_ALLOW"]
if strict != "(?!)":
    rx, al = re.compile(strict), re.compile(allow)
    for src, d in rows:
        try: t = al.sub("", open(os.path.join(root, src), encoding="utf-8").read())
        except UnicodeDecodeError: continue
        n = len(rx.findall(t))
        if n: bad += n; print(f"    내부 식별자 {n}건  {d}  (kit/tests/PRIVATE.list 에 올리거나 일반화)")
else: print("    안내: 내부 단어 목록이 없어 식별자 검사는 건너뜀")
sys.exit(1 if bad else 0)
PY
else echo "안내: public-files.sh 없음 — 공개 저장소에서는 건너뜀"; fi
echo "== 3. 렌더링·문법(접두어 두 가지)"
[ -z "$R_DOOB_SAMPLE" ] || printf '%s\n' "$R_DOOB_SAMPLE" | grep -qP "$R_DOOB" || { echo "실패: 운영 계정 검사 패턴이 자체 시험 문장을 못 잡는다"; bad=1; }   # 검사기 자체 시험
C=$(mktemp -d)
for a in "devmaru --domain example.org" "myorg --brand MyOrg --domain my.example.net --admin-user alice --tz Asia/Tokyo --gid 1005"; do
  set -- $a; python3 -I "$H/tests/render.py" "$T" "$C/chk-$1" --pfx $a >/dev/null && echo "성공: 접두어 $1 렌더링" || { echo "실패: 접두어 $1 렌더링"; bad=1; }
  l=$(grep -rIE '(^|[^A-Za-z0-9-])ai-[a-z]' "$C/chk-$1" 2>/dev/null | grep -v "ai-fabrix\|ai-naver\|ai-title\|ai-powered\|ai-vault" | wc -l); [ "$l" = 0 ] || { echo "실패: 렌더 결과에 ai- 접두어 $l 건"; bad=1; }
  p=$(grep -rlP --include='*.html' "$PH" "$C/chk-$1" 2>/dev/null | wc -l); [ "$p" = 0 ] || { echo "실패: 렌더 결과 .html $p 개에 조립 안 된 조각 — 접두어 $1"; bad=1; }
  d=$(grep -rIPn "$R_DOOB" "$C/chk-$1" 2>/dev/null | wc -l); [ "$d" = 0 ] || { echo "실패: 렌더 결과에 운영 계정 이름 $d 건 — 접두어 $1"; grep -rIPn "$R_DOOB" "$C/chk-$1" | head -3; bad=1; }
  rm -rf "$C/chk-$1"
done; rm -rf "$C"
for f in "$H"/stages/*.sh "$H"/install.sh "$H"/install-mac.sh; do bash -n "$f" || { echo "실패: bash -n $f"; bad=1; }; done; python3 -c "import ast,sys;ast.parse(open('$H/bin/devmaru-install').read())" || bad=1
[ "$bad" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
