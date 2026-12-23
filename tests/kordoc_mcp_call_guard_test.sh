#!/usr/bin/env bash
# 보안 1223(M11·M12) — kordoc 래퍼 /v1/mcp/call: 파일 파트 16개·요청 합계 상한·동시 접수 상한(503)·경로 인자 거절.
#   이미지·fastify 없이: 상수·순서는 grep 으로, 경로 검사 함수(checkPathArgs)는 원본에서 잘라 node 로 돌린다.
#   실제 래퍼를 띄운 동작 시험은 kordoc-4.25.106/tests/run-tests.sh «B0» 에 있다(로컬 개발 폴더, 킷 밖).
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
S=$H/tree/compose/kordoc/src/server.mjs
chk "파일 파트 상한 16" grep -q '^const MCP_CALL_MAX_FILES = 16;' "$S"
chk "합계 상한 env KORDOC_MCP_CALL_MAX_TOTAL_MB(기본 = 파일 상한)" grep -q 'process.env.KORDOC_MCP_CALL_MAX_TOTAL_MB || MAX_FILE_MB' "$S"
chk "동시 접수 상한 env KORDOC_MCP_CALL_MAX_INFLIGHT" grep -q 'process.env.KORDOC_MCP_CALL_MAX_INFLIGHT || 4' "$S"
chk "toBuffer 대신 합계를 세며 읽음(/v1/mcp/call 안 413 in total)" grep -q 'in total`' "$S"
chk "잘린 파트(파일 하나 상한 초과)는 413" grep -q 'part.file.truncated' "$S"
chk "동시 상한 초과 503 + retry-after" grep -q 'reply.header("retry-after", "10")' "$S"
chk "접수 수는 finally 에서 반환" grep -q 'mcpCallInflight -= 1;' "$S"
# 순서: 경로 검사가 withSlot(실행) 앞
chk "checkPathArgs 가 withSlot 보다 먼저" python3 -I -c '
import sys; s=open(sys.argv[1]).read(); h=s.index("\"/v1/mcp/call\",\n"); a=s.index("checkPathArgs(args);", h); b=s.index("withSlot(", h); sys.exit(0 if a < b else 1)' "$S"
if command -v node >/dev/null; then
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  { echo 'const badRequest = (m) => { const e = new Error(m); e.statusCode = 400; return e; };'
    sed -n '/^const ROOT_TOKEN = /p; /^const PATH_KEY = /,/^}/p' "$S"
    cat <<'JS'
const rej = (a) => { try { checkPathArgs(a); return false; } catch (e) { return e.statusCode === 400; } };
const acc = (a) => !rej(a);
const cases = [
  [rej({ file_path: "/proc/1/environ" }), "절대 경로 거절"],
  [rej({ file_path: "../x" }), "상대 ../ 거절"],
  [rej({ file_path: "a\u0000b" }), "NUL 거절"],
  [rej({ file_path_a: "/etc/passwd" }), "file_path_a 거절"],
  [rej({ output_dir: "/tmp" }), "output_dir 거절"],
  [rej({ image_dir: "imgs" }), "image_dir 상대 경로 거절"],
  [rej({ fields_file: "/proc/self/environ" }), "fields_file 거절"],
  [rej({ sample_paths: ["@@ROOT@@/in/0/a.hwpx", "/etc/shadow"] }), "sample_paths 안의 절대 경로 거절"],
  [rej({ press: { into_path: "/etc" } }), "중첩 객체 안의 경로 키도 거절"],
  [acc({ file_path: "@@ROOT@@/in/0/a.hwpx", output_path: "@@ROOT@@/out/1/b.hwpx", output_dir: "" }), "@@ROOT@@·빈 값은 통과"],
  [acc({ sample_paths: ["@@ROOT@@/in/0/a.hwpx"], name: "/x", file_name: "/x", template: "gian", text: "/etc/passwd" }), "경로 키가 아닌 인자는 통과"]
];
let f = 0; for (const [ok, n] of cases) { console.log(`  ${ok ? "성공" : "실패"}: ${n}`); if (!ok) f++; }
process.exit(f ? 1 : 0);
JS
  } > "$T/t.mjs"
  out=$(node "$T/t.mjs" 2>&1); rc=$?; echo "$out"
  P=$((P+$(grep -c '성공' <<<"$out"))); F=$((F+$(grep -c '실패' <<<"$out")))
  [ $rc = 0 ] || [ $(grep -c '실패' <<<"$out") -gt 0 ] || { echo "  실패: node 실행 오류"; F=$((F+1)); }
  chk "node --check 래퍼" node --input-type=module --check < "$S"
else echo "  건너뜀: node 없음(경로 검사 동작)"; fi
echo "== 결과: 성공 $P · 실패 $F"; [ $F = 0 ]
