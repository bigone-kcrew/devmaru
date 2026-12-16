#!/usr/bin/env bash
# Paseo 링크 전용 메일(1.9.6) 시험 — 가짜 SMTP 서버. 실행: bash kit/tests/paseo_mail_test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp -a "$H/kit/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I "$H/kit/tests/render.py" "$T/tree" "$T/r" --pfx tst --domain example.org >/dev/null || { echo "실패: 렌더링"; exit 1; }
! grep -q '@@' "$T/r/host/sbin/tst-notify-mail" && echo "  성공: @@ 잔재 없음" || { echo "  실패: notify-mail @@ 잔재"; exit 1; }
TREE="$T/r" python3 -W ignore -I "$H/kit/tests/paseo_mail_test.py" "$@" 2>&1 | tail -${TAILN:-40}
exit "${PIPESTATUS[0]}"
