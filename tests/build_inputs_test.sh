#!/usr/bin/env bash
# 이미지 빌드 입력 정적 시험(1.10.3) — 새 설치 40단계(postgres·kordoc 이미지 빌드)가 실패하던 결함의 재발 방지. 실제 docker build 는 하지 않는다(VM 새 설치에서만 확인).
# D1 postgres: libc6 hold 와 build-essential 이 한 단계에 있으면 «held broken packages» 로 실패 → 빌더 단계로 분리, 최종 단계는 고정 베이스 + 산출물 복사만.
# D2 kordoc: package.json·lock·compose 이미지 태그·Dockerfile 의 선택 의존성 검사가 한 버전으로 맞아야 한다.
# S(1.12.0 정적 규칙 §8): 모든 Dockerfile·compose 에 R1(FROM digest/허용목록)·R2(apt-mark hold 한 RUN 에서 설치 금지)·R4(npm install 버전 명시)·R6(curl|sh 는 체크섬 있을 때만)·R8(compose 정확한 태그).
#   지금 통과하지 못하는 입력은 아래 ALLOW 에 «규칙|파일|항목 → 사유» 로만 둔다. 사유 없는 예외·더 이상 해당하지 않는 예외(stale)도 실패다. 위반을 심은 가짜 tree 로 검사기 자체도 시험한다.
# 실행: bash kit/tests/build_inputs_test.sh [TREE]   (TREE 생략 시 kit/tree 를 임시로 복사해 본다)
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; P=0; F=0
chk(){ local n="$1"; shift; if "$@" >/dev/null 2>&1; then P=$((P+1)); echo "  성공: $n"; else F=$((F+1)); echo "  실패: $n"; fi; }
T="${1:-}"; if [ -z "$T" ]; then W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; T="$W/tree"
  cp -a "$H/kit/tree" "$T" || { echo "실패: kit/tree 복사"; exit 1; }; fi
CK=$(mktemp); trap 'rm -rf "$W" "$CK"' EXIT
DF="$T/images/postgres/Dockerfile"
# --- D1 ---
chk "D1 postgres: apt-mark hold 가 libc6 를 잡은 채 설치하는 단계 없음(hold 명령 자체가 없음)" bash -c "! grep -qE '^[^#]*apt-mark +hold' '$DF'"
chk "D1 postgres: FROM 2개(빌더 + 최종)·같은 고정 베이스(ARG PG_BASE)" bash -c "[ \$(grep -c '^FROM ' '$DF') = 2 ] && grep -q '^FROM \${PG_BASE} AS builder' '$DF' && grep -q '^FROM \${PG_BASE}\$' '$DF' && grep -qE '^ARG PG_BASE=postgres:[0-9.]+-bookworm@sha256:[0-9a-f]{64}\$' '$DF'"
chk "D1 postgres: build-essential 은 빌더 단계에만(최종 단계에 apt-get 없음)" python3 -I -c "
import re,sys
t=open('$DF').read(); a,b=t.split('\nFROM \${PG_BASE}\n')
assert 'build-essential' in a and 'build-essential' not in b and 'apt-get' not in b"
chk "D1 postgres: 최종 단계는 빌더 산출물(DESTDIR=/out)만 복사" bash -c "grep -q 'COPY --from=builder /out/ /' '$DF' && [ \$(grep -c 'DESTDIR=/out' '$DF') = 2 ]"
chk "D1 postgres: 베이스는 bookworm 고정·다이제스트·커밋 검증(PGVECTOR_SHA·PG_BIGM_SHA) 유지" bash -c "grep -q -- '-bookworm@sha256:' '$DF' && grep -q 'rev-parse HEAD)\" = \"\$PGVECTOR_SHA' '$DF' && grep -q 'rev-parse HEAD)\" = \"\$PG_BIGM_SHA' '$DF'"
# --- D2 ---
K="$T/compose/kordoc"
chk "D2 kordoc: package.json = lock 루트 = compose 이미지 태그의 kordoc 버전·선택 의존성 일치" python3 -I -c "
import json,re
k='$K'; p=json.load(open(k+'/package.json')); l=json.load(open(k+'/package-lock.json'))
v=p['dependencies']['kordoc']; assert re.fullmatch(r'\d+\.\d+\.\d+',v)
assert l['packages']['']['dependencies']==p['dependencies'], 'lock 루트 의존성 불일치'
assert l['packages']['node_modules/kordoc']['version']==v
img=re.search(r'image: kordoc:(\d+\.\d+\.\d+)-',open(k+'/compose.yml').read()).group(1); assert img==v,(img,v)
d=open(k+'/Dockerfile').read()
for m in re.findall(r\"import\('([^']+)'\)\", d):          # Dockerfile 의 선택 의존성 검사 대상은 모두 package.json 에 있어야 한다
    assert m in p['dependencies'] and l['packages']['node_modules/'+m]['version']==p['dependencies'][m], m
assert re.findall(r\"import\('([^']+)'\)\", d), '선택 의존성 검사 줄이 없다'"
chk "D2 kordoc: lock 에 npm 공개 레지스트리 외 주소 없음" bash -c "! grep -o '\"resolved\": \"https\\?://[^/]*' '$K/package-lock.json' | grep -v 'registry.npmjs.org'"

# --- S. 정적 규칙(1.12.0) ---
cat > "$CK" <<'PY'
import os, re, sys
# 허용 목록: (규칙, tree 상대 파일, 항목) -> 사유. 항목은 R1=FROM 참조 · R6=RUN 한 줄 앞부분 · 나머지는 해당 문자열
ALLOW = {
 ("R1", "golden/Dockerfile", "ubuntu:26.04"): "Golden 베이스는 태그 추종(보안 갱신을 받는다). 고정 방안은 1.13+ 후보(설계서 §8)",
 ("R8", "compose/kordoc-pool/compose.yml", "${POOL_IMAGE}"): "풀 이미지는 정확한 태그(kordoc 컨테이너가 쓰는 판, GPU 면 -cuda)를 <접두어>-kordoc-pool-setup 이 .env 에 채운다 — compose 에는 변수만 둔다",
 ("R1", "compose/kordoc/Dockerfile", "node:24.21.0-bookworm"): "정확한 버전 태그(digest 아님) — digest 고정은 1.13+ 후보",
 ("R1", "compose/markitdown/Dockerfile", "python:3.12-slim"): "마이너 태그 추종 — digest 고정은 1.13+ 후보",
 ("R1", "compose/crawl4ai/api/Dockerfile", "python:3.12-slim"): "마이너 태그 추종 — digest 고정은 1.13+ 후보",
 ("R6", "golden/Dockerfile", "curl -fsSL https://deb.nodesource.com/setup_24.x | bash -"): "NodeSource 설정 스크립트(체크섬 없음). 뒤에서 nodejs=deb 버전 일치를 검사한다. 제거는 1.13+ 후보",
 ("R6", "golden/Dockerfile", "curl -fsSL https://bun.sh/install | bash -s"): "bun 설치 스크립트(체크섬 없음). 버전 인자는 고정(BUN_VERSION). 제거는 1.13+ 후보",
}
def logical(path):
    """Dockerfile 을 논리 줄(연속 줄 합침, 주석 제거)로"""
    out, cur = [], ""
    for ln in open(path, encoding="utf-8"):
        s = ln.rstrip("\n")
        if not cur and s.lstrip().startswith("#"): continue
        if s.lstrip().startswith("#"): continue
        if s.endswith("\\"): cur += s[:-1] + " "; continue
        out.append((cur + s).strip()); cur = ""
    return [re.sub(r"\s+", " ", x) for x in out if x]
def check(root):
    viol, used = [], set()
    def bad(rule, f, item, why):
        k = (rule, f, item)
        if k in ALLOW: used.add(k)
        else: viol.append("%s %s: %s — %s" % (rule, f, item, why))
    for dp, _, fs in os.walk(root):
        for fn in fs:
            full = os.path.join(dp, fn); rel = os.path.relpath(full, root)
            if fn == "Dockerfile":
                ins = logical(full); args = {}; stages = set(); first = True
                for x in ins:
                    m = re.match(r"ARG (\w+)=(\S*)", x)
                    if m and first: args[m.group(1)] = m.group(2)
                    m = re.match(r"FROM (?:--\S+ )?(\S+)(?: AS (\S+))?$", x, re.I)
                    if m:
                        first = False; ref = m.group(1)
                        eff = re.sub(r"\$\{(\w+)\}", lambda m: args.get(m.group(1), m.group(0)), ref)   # ${UV_VERSION}@${UV_DIGEST} 같은 조합도 펼친다(H3)
                        if not (re.search(r"@sha256:[0-9a-f]{64}$", eff) or ref in stages): bad("R1", rel, ref, "FROM 이 digest 로 고정되지 않았다")
                        if m.group(2): stages.add(m.group(2))
                        continue
                    if not x.startswith("RUN "): continue
                    if "apt-mark hold" in x and re.search(r"apt(-get)? (-\S+ )*install", x): bad("R2", rel, x[:60], "apt-mark hold 와 apt-get install 이 한 RUN 에 있다(held broken packages)")
                    for m in re.finditer(r"npm (?:install|i)\b([^&|;]*)", x):
                        for tok in [w for w in m.group(1).split() if not w.startswith("-")]:
                            v = tok.rsplit("@", 1)[-1] if "@" in tok.lstrip("@") else ""
                            v = args_all.get(v[2:-1], v) if re.fullmatch(r"\$\{\w+\}", v) else v
                            if not re.fullmatch(r"\d+\.\d+\.\d+", v): bad("R4", rel, tok, "npm install 에 정확한 버전이 없다")
                        if not [w for w in m.group(1).split() if not w.startswith("-")]: bad("R4", rel, "npm install", "패키지 없는 npm install(lock 없이 의존성)")
                    for m in re.finditer(r"npx (?:-\S+ )*(\S+)", x):
                        v = m.group(1).rsplit("@", 1)[-1] if "@" in m.group(1) else ""; v = args_all.get(v[2:-1], v) if re.fullmatch(r"\$\{\w+\}", v) else v
                        if not re.fullmatch(r"\d+\.\d+\.\d+", v): bad("R4", rel, m.group(1), "npx 에 정확한 버전이 없다")
                    if re.search(r"\|\s*(?:sudo )?(?:ba)?sh\b", x) and not re.search(r"sha256sum -c|sha256sum --check", x):
                        m = re.search(r"curl [^|]*\|\s*(?:ba)?sh(?: -\w*)?", x); bad("R6", rel, m.group(0) if m else x[:60], "curl|sh 에 체크섬 검증이 없다")
            if fn in ("compose.yml", "compose.yaml") or re.fullmatch(r"docker-compose.*\.ya?ml", fn):
                for ln in open(full, encoding="utf-8"):
                    m = re.match(r"\s*(?:image:|x-[\w-]+:\s*&[\w-]+)\s+[\"']?([^\s\"'#*]+)", ln)
                    if not m: continue
                    ref = m.group(1); tag = ref.rsplit(":", 1)[1] if ":" in ref.rsplit("/", 1)[-1] else ""
                    if tag in ("", "latest", "stable", "main", "master", "edge", "nightly", "dev", "beta") or not re.search(r"\d", tag): bad("R8", rel, ref, "compose 이미지에 정확한 태그가 없다")
    for k in ALLOW:
        if k not in used and k[1] != "-": viol.append("STALE %s %s: %s — 허용 목록에 있으나 더 이상 해당하지 않는다(목록에서 지운다)" % k)
    for k, why in ALLOW.items():
        if not why.strip(): viol.append("NOREASON %s" % (k,))
    return viol
args_all = {}
def collect(root):
    for dp, _, fs in os.walk(root):
        if "Dockerfile" in fs:
            for x in logical(os.path.join(dp, "Dockerfile")):
                m = re.match(r"ARG (\w+)=(\S*)", x)
                if m: args_all[m.group(1)] = m.group(2)
collect(sys.argv[2])
v = check(sys.argv[2])
if sys.argv[1] == "tree":
    for x in v: print(x)
    sys.exit(1 if v else 0)
# planted: 심은 위반이 규칙마다 잡혀야 한다(ALLOW 는 비우고 본다)
ALLOW.clear(); need = sys.argv[3].split(",")
got = {x.split()[0] for x in v}
miss = [r for r in need if r not in got]
for x in v: print(x)
sys.exit(1 if miss else 0)
PY
chk "S 정적 규칙 R1·R2·R4·R6·R8: 현재 tree 위반 0(허용 목록 밖·사유 없음·stale 없음)" python3 -I "$CK" tree "$T"
PL=$(mktemp -d); mkdir -p "$PL/img" "$PL/compose/x"
printf 'FROM ubuntu:latest\nRUN apt-mark hold libc6 && apt-get install -y build-essential\nRUN npm install -g foo\nRUN npm install -g bar@^1.2.0\nRUN curl -fsSL https://x.example/i.sh | bash\n' > "$PL/img/Dockerfile"
printf 'services:\n  a:\n    image: foo/bar:latest\n  b:\n    image: foo/baz\n' > "$PL/compose/x/compose.yml"
chk "S 검사기 자체: 심은 위반이 R1·R2·R4·R6·R8 모두 잡힌다" python3 -I "$CK" planted "$PL" R1,R2,R4,R6,R8
printf 'FROM ubuntu@sha256:%s\nRUN npm install -g foo@1.2.3 && curl -fsSL https://x/i.sh -o i.sh && echo "x  i.sh" | sha256sum -c - && sh i.sh | sh\n' "$(printf 'a%.0s' $(seq 64))" > "$PL/img/Dockerfile"; printf 'services:\n  a:\n    image: foo/bar:1.2.3\n' > "$PL/compose/x/compose.yml"
chk "S 검사기 자체: 올바른 입력(digest·정확한 버전·체크섬·정확한 태그)은 통과" bash -c "! python3 -I '$CK' tree '$PL' | grep -vq '^STALE'"
rm -rf "$PL"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ]
