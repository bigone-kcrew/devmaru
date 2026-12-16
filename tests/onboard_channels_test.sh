#!/usr/bin/env bash
# 회원 안내 전달 채널 시험(링크 서비스·채널 선택·webhook·print·설치기). 운영 경로를 건드리지 않는다(임시 가짜 root).
# 실행: bash kit/tests/onboard_channels_test.sh
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp -a "$H/kit/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I "$H/kit/tests/render.py" "$T/tree" "$T/r" --pfx tst --domain example.org >/dev/null || { echo "실패: 렌더링"; exit 1; }
echo "== 렌더 결과: 접두어 치환·잔재"
for f in sbin/tst-link-server sbin/tst-member-link sbin/tst-onboard-deliver systemd/tst-link.service; do [ -e "$T/r/host/$f" ] && echo "  성공: $f" || { echo "  실패: $f 없음"; exit 1; }; done
! grep -rl '@@' "$T/r/host/sbin/tst-link-server" "$T/r/host/sbin/tst-member-link" "$T/r/host/sbin/tst-onboard-deliver" "$T/r/host/systemd/tst-link.service" && echo "  성공: @@ 잔재 없음"
echo "== 20 단계: onboarding-seal 짧은 이름 링크(1.4.1)"
grep -q 'ln -sfn "\$O/scripts/\$PFX-onboarding-seal" "/usr/local/sbin/\$PFX-onboarding-seal"' "$H/kit/stages/20-deploy.sh" && echo "  성공: 링크 생성 줄" || { echo "  실패: 20-deploy.sh 에 onboarding-seal 링크 없음"; exit 1; }
TREE="$T/r" python3 -W ignore -I "$H/kit/tests/onboard_channels_test.py" "$@" 2>&1 | tail -${TAILN:-40}
exit "${PIPESTATUS[0]}"
