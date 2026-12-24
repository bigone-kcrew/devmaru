#!/usr/bin/env bash
# golden_coredocs_test.sh — Golden 에 anthropics/skills 문서 4종(docx·pdf·pptx·xlsx) Core + 의존성(apt 3 · pip 5 · npm 2) 이 일관되게 들어갔는지(네트워크·docker 없음).
#   Dockerfile 게이트 = 포털 문구 = README · 내용 해시(Dockerfile ARG = fetch-upstream) · 두 곳의 해시 계산식이 같고 find|sort|sha256sum 과 같은 값 · PINS.list · 블록 위치.
set -uo pipefail
K=$(cd "$(dirname "$0")/.." && pwd); G=$K/tree/golden; DF=$G/Dockerfile; FU=$G/fetch-upstream.sh
P=0; F=0; ok(){ echo "  통과: $*"; P=$((P+1)); }; no(){ echo "  실패: $*"; F=$((F+1)); }
chk(){ local m=$1; shift; if "$@" >/dev/null 2>&1; then ok "$m"; else no "$m"; fi; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
arg(){ sed -n "s/^ARG $1=//p" "$DF" | head -1; }
gate=$(sed -n 's/^RUN test "\$(ls -1 \/opt\/@@PFX@@\/skills | wc -l)" = "\([0-9]*\)" \\$/\1/p' "$DF")
echo "== Dockerfile"
chk "Core 게이트 26 · 오류 문구도 26" bash -c "[ '$gate' = 26 ] && grep -q 'Core Skill 수가 26' '$DF'"
for a in ANTHROPIC_SKILLS_COMMIT ANTHROPIC_SKILLS_CONTENT_SHA256 PYPDF_VERSION PDFPLUMBER_VERSION PDF2IMAGE_VERSION OPENPYXL_VERSION DEFUSEDXML_VERSION DOCX_VERSION PPTXGENJS_VERSION; do
  chk "ARG $a 정확히 1줄" test "$(grep -c "^ARG $a=" "$DF")" = 1; done
chk "스킬 블록(게이트 앞) · 의존성(사무 문서 도구 뒤 · OS 업데이트 앞)" python3 -I -c '
import sys; t=open(sys.argv[1],encoding="utf-8").read(); i=t.index
assert i("ARG ANTHROPIC_SKILLS_COMMIT")<i("# Core Skill 총량 검증")<i("libreoffice-impress")<i("poppler-utils qpdf pandoc")<i("ARG PYPDF_VERSION")<i("ARG DOCX_VERSION")<i("ARG OS_UPDATE_DATE")' "$DF"
chk "pip·npm 은 숙성 규칙(UV_EXCLUDE_NEWER·npm_config_before) 사용" bash -c "grep -q 'UV_EXCLUDE_NEWER=.*uv pip install.*' '$DF' && grep -q 'npm_config_before=.*npm install -g --ignore-scripts docx@' '$DF'"
chk "require 경로: /usr/lib/node 에 docx·pptxgenjs 링크(NODE_PATH 에 기대지 않음)" bash -c "grep -q 'ln -s ../node_modules/docx /usr/lib/node/docx' '$DF' && grep -q 'ln -s ../node_modules/pptxgenjs /usr/lib/node/pptxgenjs' '$DF' && ! grep -q 'NODE_PATH=' '$DF'"
echo "== 내용 해시"
chk "Dockerfile ARG 내용 해시 = fetch-upstream ASC · 커밋도 같음" bash -c "grep -q '^AS=$(arg ANTHROPIC_SKILLS_COMMIT); ASC=$(arg ANTHROPIC_SKILLS_CONTENT_SHA256)\$' '$FU'"
py_df=$(grep -o "python3 -c 'import hashlib[^']*'" "$DF" | head -1 | sed "s/^python3 -c //"); py_fu=$(grep -o "python3 -I -c 'import hashlib[^']*'" "$FU" | head -1 | sed "s/^python3 -I -c //")
chk "해시 계산식이 Dockerfile·fetch-upstream 에서 같다" bash -c "[ -n \"\$1\" ] && [ \"\$1\" = \"\$2\" ]" _ "$py_df" "$py_fu"
mkdir -p "$W/s/docx/scripts" "$W/s/pdf" "$W/s/pptx" "$W/s/xlsx"; printf 'a\n' > "$W/s/docx/SKILL.md"; printf 'b' > "$W/s/docx/scripts/x.py"; printf 'c\n' > "$W/s/pdf/SKILL.md"; printf 'd\n' > "$W/s/pptx/A B.md"; printf 'e\n' > "$W/s/xlsx/z"
code=$(eval "printf '%s' $py_df"); h1=$(python3 -I -c "$code" "$W/s" docx pdf pptx xlsx); h2=$(cd "$W/s" && find docx pdf pptx xlsx -type f | LC_ALL=C sort | tr '\n' '\0' | xargs -0 sha256sum | sha256sum | cut -c1-64)
chk "계산식 = find | LC_ALL=C sort | sha256sum 목록의 sha256 (공백 든 파일 이름 포함)" bash -c "[ -n '$h1' ] && [ '$h1' = '$h2' ]"
chk "fetch-upstream 구문 · 기록에 content_sha256 · modified=no" bash -c "bash -n '$FU' && grep -q '\"content_sha256=\$ASC\" \"modified=no\"' '$FU'"
echo "== 문서·목록"
chk "포털 skills.html 문구 5곳 = 게이트($gate)" bash -c "for k in 'Core Skill $gate개와, 필요할 때' '<b>$gate</b><span class=\"summary-name\">Core Skills' 'Core Skills&nbsp;· $gate<' 'Core $gate개와는 별개' 'Core $gate개에 포함'; do grep -qF -- \"\$k\" '$K/tree/portal/skills.html' || exit 1; done"
chk "README·OVERVIEW «스킬 ${gate}종» 3곳" test "$(cat "$K/README.md" "$K/docs/OVERVIEW.md" | grep -c "스킬 ${gate}종")" = 3
chk "PINS.list 새 핀 8개가 Dockerfile 에서 값을 찾는다" python3 -I -c '
import re,sys; k=sys.argv[1]; n=0
for l in open(k+"/PINS.list",encoding="utf-8"):
    if l.startswith(("golden/ANTHROPIC_SKILLS|","golden/PYPDF|","golden/PDFPLUMBER|","golden/PDF2IMAGE|","golden/OPENPYXL|","golden/DEFUSEDXML|","golden/DOCX|","golden/PPTXGENJS|")):
        nm,f,rx=l.rstrip("\n").split("|",2); assert re.search(rx,open(k+"/"+f,encoding="utf-8").read(),re.M), nm; n+=1
assert n==8, n' "$K"
chk "THIRD_PARTY 에 anthropics/skills(Apache-2.0)" grep -q 'anthropics/skills.*Apache-2.0' "$K/THIRD_PARTY.md"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ]
