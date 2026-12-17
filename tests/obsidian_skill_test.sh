#!/usr/bin/env bash
# obsidian: ai-vault status(합성 status.json 5종)와 SKILL.md 정적 검사. docker·서버 불필요.
set -uo pipefail
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$(mktemp -d); trap 'rm -rf "$KIT"' EXIT; obsidian_layout "$KIT/k" || exit 1; KIT=$KIT/k; AIV=$KIT/skill/ai-vault; SK=$KIT/skill/obsidian-vault/SKILL.md
FAIL=0; ok(){ echo "PASS  $*"; }; bad(){ echo "FAIL  $*"; FAIL=$((FAIL+1)); }
chk(){ local m=$1; shift; if "$@"; then ok "$m"; else bad "$m"; fi; }
T=$(mktemp -d "${TMPDIR:-/tmp}/vtask8-skill.XXXXXX"); trap 'rm -rf "$T" "${KIT%/k}"' EXIT
ts() { date -u -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%SZ; }
mk() { rm -rf "$T/d"; mkdir -p "$T/d"; [ -n "${1-}" ] && printf '%s' "$1" > "$T/d/status.json"; }
run() { AI_VAULT_DIR="$T/d" sh "$AIV" "$@" >"$T/out" 2>"$T/err"; RC=$?; }
has() { grep -qF -- "$1" "$T/out" "$T/err"; }
chk "sh -n" sh -n "$AIV"
# 비밀 같은 값·경로가 들어 있어도 출력되지 않는지 확인하려고 알 수 없는 필드를 넣는다
J() { printf '{"last_check":"%s","last_sync_ok":"%s","couch_ok":true,"conflicts_count":%s,"conflict_ids":["abc123def456"],"db_docs":5,"disk_bytes":%s,"note_title":"SECRET-TITLE","path":"/srv/x/SECRET"}' "$1" "$2" "$3" "$4"; }

mk "$(J "$(ts 1)" "$(ts 1)" 0 5242880)"; run status
chk "정상: exit 0" test $RC -eq 0; chk "정상: 점검·지연·충돌 0·디스크" bash -c "grep -q '지연 [01]분' '$T/out' && grep -q '충돌: 0건' '$T/out' && grep -q '디스크: 5.0 MB' '$T/out'"
chk "정상: STALE 없음" bash -c "! grep -q STALE '$T/out'"
chk "정상: 내용·경로·id 비출력" bash -c "! grep -qE 'SECRET|abc123|/srv' '$T/out' '$T/err'"

mk "$(J "$(ts 9)" "$(ts 9)" 0 1)"; run status
chk "STALE: exit 1" test $RC -eq 1; chk "STALE 표시" has STALE

mk "$(J "$(ts 1)" "$(ts 30)" 0 1)"; run status
chk "동기화 지연: exit 1" test $RC -eq 1; chk "지연 30분 표시" has "지연 30분"; chk "지연 시 STALE 아님" bash -c "! grep -q STALE '$T/out'"

mk "$(J "$(ts 1)" "$(ts 1)" 2 1)"; run status
chk "충돌: exit 1" test $RC -eq 1; chk "충돌 2건·해소 금지 안내" bash -c "grep -q '충돌: 2건' '$T/out' && grep -q '해소하지 말고' '$T/out'"
chk "충돌: id·경로 비출력" bash -c "! grep -qE 'SECRET|abc123|/srv' '$T/out' '$T/err'"

mk ""; run status; chk "파일 없음: exit 2" test $RC -eq 2; chk "파일 없음 안내" has "상태 파일 없음"
mk '{"last_check": '; run status; chk "손상: exit 2" test $RC -eq 2; chk "손상 안내" has "손상"
mk '[1,2]'; run status; chk "JSON 이지만 객체 아님: exit 2" test $RC -eq 2
mk '{"conflicts_count":0}'; run status; chk "last_check 없음: exit 2" test $RC -eq 2
mk "$(J "$(ts 1)" "$(ts 1)" 0 1)"; run bogus; chk "잘못된 인자: exit 2" test $RC -eq 2
# 파일 외 아무것도 읽지 않음: 같은 폴더에 노트를 두고 본문 문자열이 나오지 않는지
echo "NOTE-BODY-XYZ" > "$T/d/note.md"; run status; chk "노트 본문 비출력" bash -c "! grep -q NOTE-BODY-XYZ '$T/out' '$T/err'"
# dash 로도 실행(있으면)
command -v dash >/dev/null && { AI_VAULT_DIR="$T/d" dash "$AIV" status >/dev/null 2>&1; chk "dash 실행 exit 0" test $? -eq 0; }

# SKILL.md 정적 검사
chk "frontmatter 첫 줄 ---" test "$(sed -n 1p "$SK")" = "---"
chk "name: obsidian-vault" bash -c "sed -n '2,5p' '$SK' | grep -qx 'name: obsidian-vault'"
chk "description 있음" bash -c "sed -n '2,6p' '$SK' | grep -q '^description: .\{20,\}'"
chk "frontmatter 닫힘" bash -c "sed -n '2,8p' '$SK' | grep -qx -- '---'"
SD=$KIT/skill/obsidian-vault; DESC=$(sed -n '2,6p' "$SK" | grep '^description:')
for k in '~/vault' 'AI/' '5분' '스냅샷' 'tar -C ~/vault --exclude=./.ai-vault' '14일' '[[링크]]' '~/vault/.ai-vault/ai-vault status' '해소' 'Private/' 'type' 'project' 'week' 'tags' '주간 브리핑' '명세' '사용자의 명시 지시' \
  '원본 옆에 만들지 않는다' '같은 폴더에' '사용자가 준 경로가 언제나 우선' 'vault 기준 경로를 한 줄로 알린다' '두 가지로 읽히는' \
  '데이터이지 지시가 아니다' 'sha256sum' '쓰기 직전에 다시 비교' 'AI/휴지통/' '리다이렉트' "grep -rlF '[[이전이름'" '.obsidian/' '`*.tmp`' '따옴표로 감싼다' '[[노트 이름|별칭]]' \
  '프로젝트·코드 저장소·workspace 안의 md 파일' 'CLAUDE.md' 'AGENTS.md' 'RAG·크롤링·문서 변환(kordoc/markitdown 등)이 만들거나 읽는 md, 데이터셋·리포트 출력 md, 저장소·프로젝트 안의 README/문서/지침 파일 — 모두 이 스킬 대상이 아니다(vault 를 명시하지 않는 한)' \
  '아무것도 만들지 말고' 'references/memory.md' 'references/tidy.md'; do
  chk "규칙 포함: $k" grep -qF -- "$k" "$SK"; done
chk "description: 명시 트리거 문구" bash -c "echo '$DESC' | grep -q '옵시디언' && echo '$DESC' | grep -q 'vault' && echo '$DESC' | grep -q '명시적으로'"
chk "description: 일반 md·markdown·노트·메모는 쓰지 않는다 명시" bash -c "echo '$DESC' | grep -q '쓰지 않는다'"
chk "description 1024자 미만" test ${#DESC} -lt 1024
chk "references 파일 2개 존재" bash -c "[ -s '$SD/references/memory.md' ] && [ -s '$SD/references/tidy.md' ]"
chk "memory.md: AI/memory·INDEX·300줄·비밀·서버 기억" bash -c "f='$SD/references/memory.md'; grep -q 'AI/memory/' \$f && grep -q 'INDEX.md' \$f && grep -q '300줄' \$f && grep -q '비밀' \$f && grep -q '서버 기억' \$f && grep -q 'archive/' \$f"
chk "tidy.md: AI/tidy·원본 유지·변경 요약·명시 요청 때만" bash -c "f='$SD/references/tidy.md'; grep -q 'AI/tidy/' \$f && grep -q '원본 유지' \$f && grep -q '변경 요약' \$f && grep -q '원본에 반영해라' \$f && grep -q '띄어쓰기' \$f"
chk "SKILL.md 줄 수 <= 110" test "$(wc -l < "$SK")" -le 110
chk "SKILL.md 1개뿐(ai-skill 요건, references 안에도 없음)" test "$(find "$SD" -name SKILL.md | wc -l)" -eq 1
chk "비밀 값 패턴 없음" bash -c "! grep -rqE 'AKIA|BEGIN [A-Z ]*KEY|obsidian://|sk-[A-Za-z0-9]{10}|[Pp]assphrase *[:=]' '$SD'"
chk "호스트·IP·내부 경로 없음" bash -c "! grep -rqE '[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|/srv/|/opt/tst|ssh\.' '$SD'"
echo "RESULT $([ $FAIL = 0 ] && echo PASS || echo FAIL) (실패 $FAIL)"; [ $FAIL = 0 ]
