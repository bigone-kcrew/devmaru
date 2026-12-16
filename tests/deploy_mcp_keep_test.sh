#!/usr/bin/env bash
# stages/20-deploy.sh 의 cp_mcp: 두 번째 배포(업데이트)가 운영자가 켠 remote-services.json 을 덮어쓰지 않고, candidates.json 은 킷 것으로 갱신하는지. 가짜 폴더에서만 돈다.
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; P=0; F=0
ok(){ P=$((P+1)); echo "  성공: $*"; }; ng(){ F=$((F+1)); echo "  실패: $*"; }
R="$T/r"; O="$T/o"; mkdir -p "$R/managed-mcp/bin" "$O"; echo '{"services": []}' > "$R/managed-mcp/remote-services.json"; echo v1 > "$R/managed-mcp/remote-services.candidates.json"; echo b1 > "$R/managed-mcp/bin/x"
grep -m1 '^cp_mcp(){' "$K/stages/20-deploy.sh" > "$T/fn.sh" || { ng "20-deploy.sh 에 cp_mcp 없음"; exit 1; }
mkdir -p "$T/bin"; cat > "$T/bin/rsync" <<'X'   # 가짜 rsync(시험 환경에 없을 수 있다): -a [--exclude=/이름] <원본>/ <대상>/ 만 흉내
#!/bin/bash
ex=(); while [ $# -gt 2 ]; do case "$1" in --exclude=/*) ex+=("--exclude=./${1#--exclude=/}");; esac; shift; done
tar -C "$1" "${ex[@]}" -cf - . | tar -C "$2" -xf -
X
chmod +x "$T/bin/rsync"
dep(){ ( PATH="$T/bin:$PATH"; . "$T/fn.sh"; R="$R"; O="$O"; cp_mcp ); }
dep; grep -q '"services": \[\]' "$O/managed-mcp/remote-services.json" && ok "첫 배포: 킷의 빈 목록을 놓는다" || ng "첫 배포에 remote-services.json 없음"
echo '{"services": ["example"]}' > "$O/managed-mcp/remote-services.json"; echo v2 > "$R/managed-mcp/remote-services.candidates.json"; echo b2 > "$R/managed-mcp/bin/x"
dep
grep -q example "$O/managed-mcp/remote-services.json" && ok "두 번째 배포: 켜 둔 목록 유지" || ng "켜 둔 목록이 덮어써짐"
[ "$(cat "$O/managed-mcp/remote-services.candidates.json")" = v2 ] && [ "$(cat "$O/managed-mcp/bin/x")" = b2 ] && ok "후보 목록·도구는 킷 것으로 갱신" || ng "나머지 파일 갱신 안 됨"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
