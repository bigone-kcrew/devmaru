#!/usr/bin/env bash
# 1.16.0 시험(1.18.0 갱신) — Kordoc 4.26.33 / API 1.18.2 / thin MCP 0.6.8 동기화. 렌더가 래퍼↔MCP 경로 약속 «@@ROOT@@» 를 치환하지 않는지,
#   버전 표기가 서로 맞는지, 두 server.mjs 가 렌더 뒤에도 문법이 맞는지(node --check, node 가 있을 때) 본다. 이미지 빌드는 하지 않는다.
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
K=$H/tree/compose/kordoc; M=$H/tree/managed-mcp/kordoc/server.mjs
NPMV=$(sed -n 's/.*"kordoc": "\([^"]*\)".*/\1/p' "$K/package.json" | head -1)
chk "package.json kordoc = 4.26.33" test "$NPMV" = 4.26.33
chk "lock 의 kordoc 도 같은 버전" grep -q "kordoc/-/kordoc-$NPMV.tgz" "$K/package-lock.json"
chk "compose 이미지 태그 = kordoc:<npm>-api1.18.2-…" grep -Eq "image: kordoc:$NPMV-api1\.18\.2-[0-9]{8}r[0-9]+$" "$K/compose.yml"
chk "래퍼 API_VERSION 1.18.2" grep -q 'const API_VERSION = "1.18.2";' "$K/src/server.mjs"
chk "래퍼에 /v1/mcp/call" grep -q '/v1/mcp/call' "$K/src/server.mjs"
chk "thin MCP 버전 0.6.8" grep -q '{ name: "@@PFX@@-kordoc", version: "0.6.8" }' "$M"
# 렌더: 환경에 ROOT 가 있어도 @@ROOT@@ 는 그대로, 미해결 토큰으로 세지 않는다
mkdir -p "$T/tree/a" "$T/tree/b"; cp "$K/src/server.mjs" "$T/tree/a/server.mjs"; cp "$M" "$T/tree/b/server.mjs"
ROOT=/should-not-appear python3 -I - "$H/lib" "$T/tree" "$T/out" > "$T/r" 2>&1 <<'PY'
import os, sys; sys.path.insert(0, sys.argv[1]); import devmaru_render as R
vals = {**{k: os.environ[k] for k in os.environ if k.isupper()}, **R.values(dict(PFX="tst", BRAND="Tst", DOMAIN="t.example"))}
left, bad = R.render_tree(sys.argv[2], sys.argv[3], vals); print("left", left); sys.exit(1 if left or bad else 0)
PY
chk "렌더 성공(미해결 토큰 0 — @@ROOT@@ 는 세지 않음)" test $? = 0
chk "래퍼 렌더본에 ROOT_TOKEN = \"@@ROOT@@/\" 그대로" grep -q 'const ROOT_TOKEN = "@@ROOT@@/";' "$T/out/a/server.mjs"
chk "MCP 렌더본에 \`@@ROOT@@/in/\` 그대로" grep -q '`@@ROOT@@/in/' "$T/out/b/server.mjs"
chk "환경 ROOT 값이 들어가지 않음" bash -c "! grep -rq should-not-appear '$T/out'"
chk "MCP 렌더본 접두어 치환(tst-kordoc)" grep -q '{ name: "tst-kordoc", version: "0.6.8" }' "$T/out/b/server.mjs"
if command -v node >/dev/null; then
  chk "node --check 래퍼" node --input-type=module --check < "$T/out/a/server.mjs"
  chk "node --check MCP" node --input-type=module --check < "$T/out/b/server.mjs"
else echo "  건너뜀: node 없음(--check)"; fi
# 1.18.2: 글자층 판정 함수 단위 시험(node 가 있을 때) — 래퍼 소스에서 판정 블록을 꺼내 실행한다
if command -v node >/dev/null; then chk "글자층 판정(textlayerVerdict) 단위 시험" node "$H/tests/kordoc_textlayer_unit.mjs" "$K/src/server.mjs"; else echo "  건너뜀: node 없음(글자층 판정 단위 시험)"; fi
echo "== 결과: 성공 $P · 실패 $F"; [ $F = 0 ]
