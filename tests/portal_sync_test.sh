#!/usr/bin/env bash
# 1.9.6 시험 — <접두어>-portal-sync: Core 22개 생성 · catalog 항목 보존 · 수동 tool 보존 · 멱등 · 마커 갱신 · 이미지 없음 건너뜀. 가짜 docker·임시 root 사용(VM 불필요).
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
S="$R/host/sbin/tst-portal-sync"; PUB="$FR/srv/tst/public"; mkdir -p "$PUB/skills" "$PUB/tools"
chk "렌더된 portal-sync 가 있고 토큰 없음" bash -c "[ -x '$S' ] && ! grep -q '@@PFX@@' '$S'"
cp "$R/portal/skills.html" "$PUB/skills/index.html"
echo 'GOLDEN_IMAGE=tst-dev:1.0' > "$FR/opt/tst/config/dev-container.env"; echo 'MODULES="postgres kordoc crawl4ai"' > "$FR/etc/tst/site.env"
echo '{"schema_version":1,"generated_at":"x","core_skills":[],"skills":[{"name":"cat-one"}],"extra":7}' > "$PUB/skills/index.json"
echo '{"schema_version":1,"tools":[{"name":"my-manual","type":"REST"},{"name":"kordoc","description":"old"}]}' > "$PUB/tools/index.json"
# 가짜 docker: 스킬 22개(일부 description 은 블록·없음)를 흉내
cat > "$FR/bin/fdocker" <<'SH'
#!/bin/bash
[ -e "$FR/noimage" ] && exit 1
for i in $(seq 1 22); do n=$(printf 'skill-%02d' $i); echo "@@@ $n"
 case $i in 1) printf -- '---\nname: %s\ndescription: >-\n  첫 문장입니다. 둘째 문장.\n  이어짐\n---\n# x\n' $n;; 2) printf -- '---\nname: %s\n---\n' $n;; *) printf -- '---\nname: %s\ndescription: "설명 %s <b>"\n---\n' $n $i;; esac; done
SH
chmod +x "$FR/bin/fdocker"
run(){ FR="$FR" PS_ROOT="$FR" PS_DOCKER="$FR/bin/fdocker" python3 -I "$S" "$@"; }
j(){ python3 -I -c "import json,sys;d=json.load(open('$1'));print($2)"; }
run --check >/dev/null; chk "--check: 바꿀 것 있음(1)" [ $? = 1 ]
chk "--check 는 아무것도 쓰지 않음" [ "$(j "$PUB/skills/index.json" "len(d['core_skills'])")" = 0 ]
run >/dev/null; chk "적용 성공" [ $? = 0 ]
chk "core_skills 22개" [ "$(j "$PUB/skills/index.json" "len(d['core_skills'])")" = 22 ]
chk "core_source.count 22·sync_tool" [ "$(j "$PUB/skills/index.json" "d['core_source']['count'],d['core_source']['sync_tool']")" = "22 tst-skill-sync" ]
chk "블록 description → 첫 문장" [ "$(j "$PUB/skills/index.json" "d['core_skills'][0]['description']")" = "첫 문장입니다." ]
chk "description 없으면 이름" [ "$(j "$PUB/skills/index.json" "d['core_skills'][1]['description']")" = "skill-02" ]
chk "catalog skills·다른 필드 보존" [ "$(j "$PUB/skills/index.json" "d['skills'][0]['name'],d['extra']")" = "cat-one 7" ]
chk "tools: 수동 항목 보존·kordoc 갱신·crawl4ai 추가·markitdown 없음" [ "$(j "$PUB/tools/index.json" "sorted(t['name'] for t in d['tools'])")" = "['crawl4ai', 'kordoc', 'my-manual']" ]
chk "kordoc mcp_tools" [ "$(j "$PUB/tools/index.json" "[t for t in d['tools'] if t['name']=='kordoc'][0]['mcp_tools']")" = "['health', 'validate_hwpx']" ]
chk "html 카드 22개·마커·이스케이프" bash -c "[ \$(grep -c 'data-core-skill=' '$PUB/skills/index.html') = 22 ] && grep -q 'core-cards:begin' '$PUB/skills/index.html' && grep -q '&lt;b&gt;' '$PUB/skills/index.html'"
chk "안내 문장 보존" grep -q 'ls /opt/tst/skills' "$PUB/skills/index.html"
chk "파일 권한 644" bash -c "[ \$(stat -c %a '$PUB/skills/index.json' '$PUB/skills/index.html' '$PUB/tools/index.json' | sort -u) = 644 ]"
M1=$(md5sum "$PUB"/skills/index.* "$PUB/tools/index.json"); run --check >/dev/null; chk "멱등: --check 0" [ $? = 0 ]; run >/dev/null
chk "멱등: 두 번째 적용 변경 없음" [ "$M1" = "$(md5sum "$PUB"/skills/index.* "$PUB/tools/index.json")" ]
# 마커 갱신: 가짜 스킬을 줄여 카드 수가 줄어야 하고 마커는 하나
sed -i 's/seq 1 22/seq 1 3/' "$FR/bin/fdocker"; run >/dev/null
chk "마커 갱신: 카드 3개·마커 1쌍" bash -c "[ \$(grep -c 'data-core-skill=' '$PUB/skills/index.html') = 3 ] && [ \$(grep -c 'core-cards:begin' '$PUB/skills/index.html') = 1 ]"
# 포털 재조립(skills.html 덮어쓰기) 뒤 다시 실행하면 카드 복구
cp "$R/portal/skills.html" "$PUB/skills/index.html"; run >/dev/null; chk "재조립 뒤 카드 복구" bash -c "[ \$(grep -c 'data-core-skill=' '$PUB/skills/index.html') = 3 ]"
# 이미지 없음: Core 건너뜀(기존 유지)·도구는 맞춤
touch "$FR/noimage"; B=$(md5sum "$PUB/skills/index.json" "$PUB/skills/index.html"); echo 'MODULES="postgres"' > "$FR/etc/tst/site.env"
out=$(run); chk "이미지 없음: 경고 + 종료 0" bash -c "[ $? = 0 ] && grep -q '경고: Core 스킬 건너뜀' <<< '$out'"
chk "이미지 없음: skills 파일 불변" [ "$B" = "$(md5sum "$PUB/skills/index.json" "$PUB/skills/index.html")" ]
chk "모듈 꺼짐: 우리 3종 제거·수동 항목 유지" [ "$(j "$PUB/tools/index.json" "[t['name'] for t in d['tools']]")" = "['my-manual']" ]
finish
