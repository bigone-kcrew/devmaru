#!/usr/bin/env bash
# dev/devmaru-dev 단위 시험 — pins(찾음·줄 없음·파일 없음)·scaffold module/service(생성물·거부·dry-run). 가짜 킷 폴더에서만 돈다.  실행: bash kit/tests/devmaru_dev_test.sh
set -uo pipefail
K="$(cd "$(dirname "$0")/.." && pwd)"; DEV="$(cd "$K/.." && pwd)/dev/devmaru-dev"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; P=0; F=0
ok(){ P=$((P+1)); echo "  성공: $*"; }; ng(){ F=$((F+1)); echo "  실패: $*"; }
chk(){ local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; fi }
R="$T/r"; mkdir -p "$R/kit/config" "$R/kit/stages" "$R/kit/tests" "$R/kit/tree/golden"
printf '# 주석\ncore|host|||0|1||핵심\n' > "$R/kit/config/modules.list"; : > "$R/kit/stages/57-core.sh"; : > "$R/kit/stages/90-verify.sh"
printf 'ARG FOO_VERSION=1.2.3\nFROM ubuntu:26.04\n' > "$R/kit/tree/golden/Dockerfile"
printf '# 주석\nfoo|tree/golden/Dockerfile|^ARG FOO_VERSION=(\\S+)\nnoline|tree/golden/Dockerfile|^ARG NOPE=(\\S+)\nnofile|tree/none|x(.)\n' > "$R/kit/PINS.list"
d(){ python3 -I "$DEV" --root "$R" "$@"; }
echo "== pins"
o=$(d pins); rc=$?
chk "현재 값 1.2.3 을 뽑는다" bash -c "grep -q '^foo .*1.2.3 .*tree/golden/Dockerfile' <<<'$o'"
chk "줄 없음·파일 없음 표시, 종료 코드 0" bash -c "grep -q '^noline .*(없음)' <<<'$o' && grep -q '^nofile .*(파일 없음)' <<<'$o' && [ $rc = 0 ]"
echo "== scaffold module"
d scaffold module foo-bar --dry-run >/dev/null; chk "--dry-run 은 아무것도 만들지 않는다" bash -c "[ ! -e '$R/kit/stages/58-foo-bar.sh' ] && ! grep -q foo-bar '$R/kit/config/modules.list'"
d scaffold module foo-bar >/dev/null; chk "단계는 90 앞의 다음 번호(58)·실행 가능·문법 통과" bash -c "[ -x '$R/kit/stages/58-foo-bar.sh' ] && bash -n '$R/kit/stages/58-foo-bar.sh'"
chk "modules.list 에 한 줄" grep -q '^foo-bar|host|' "$R/kit/config/modules.list"
chk "만든 시험 틀이 그대로 통과" bash "$R/kit/tests/foo_bar_test.sh"
chk "모듈을 안 고르면 단계는 «결과: 통과» 로 건너뜀" bash -c "DEVMARU_MODULES='core' bash '$R/kit/stages/58-foo-bar.sh' | tail -1 | grep -q '결과: 통과'"
chk "같은 이름 재생성은 거부(비-0)" bash -c "! python3 -I '$DEV' --root '$R' scaffold module foo-bar >/dev/null 2>&1"
chk "나쁜 이름은 거부" bash -c "! python3 -I '$DEV' --root '$R' scaffold module 'Bad_Name' >/dev/null 2>&1"
echo "== scaffold service"
d scaffold service svc-x >/dev/null
chk "compose.yml·modules.list(compose)·PINS.list 한 줄" bash -c "[ -s '$R/kit/tree/compose/svc-x/compose.yml' ] && grep -q '^svc-x|compose|svc-x|svc-x|' '$R/kit/config/modules.list' && grep -q '^svc-x|tree/compose/svc-x/compose.yml|' '$R/kit/PINS.list'"
chk "새 핀이 pins 표에 나온다(0.0.0)" bash -c "python3 -I '$DEV' --root '$R' pins | grep -q '^svc-x .*0.0.0'"
chk "compose 에 @@PFX@@-service-net 토큰과 container_name" bash -c "grep -q '@@PFX@@-service-net' '$R/kit/tree/compose/svc-x/compose.yml' && grep -q 'container_name: svc-x' '$R/kit/tree/compose/svc-x/compose.yml'"
o=$(python3 -I "$DEV" --root "$R" scaffold service svc-y --dry-run)
chk "남은 일에 설치기 목록·30-config·caddy·doctor·setup-check·PINS·시험·CHANGELOG" bash -c "for w in OPTIONAL 30-config caddy doctor setup-check PINS 시험 CHANGELOG; do grep -q \"\$w\" <<<'$o' || exit 1; done"
echo "== 실제 킷"
o=$(python3 -I "$DEV" --root "$(cd "$K/.." && pwd)" pins); chk "실제 PINS.list 의 파일 위치가 모두 있다(파일 없음 0)" bash -c "! grep -q '(파일 없음)' <<<'$o' && [ \$(grep -c . <<<'$o') -gt 30 ]"
echo "통과 $P · 실패 $F"; [ "$F" = 0 ] && echo "결과: 통과" || { echo "결과: 실패"; exit 1; }
