#!/usr/bin/env bash
# 릴리스 tarball 에 서명한다(발행자용). 관리자 PC 의 `devmaru-fleet verify-release`/`install` 이 이 서명을 확인한다.
#   사용: sign-release.sh <tarball> <서명용 개인키 파일>     → <tarball>.sig 를 만든다(ssh-keygen -Y sign, 네임스페이스 devmaru-release)
#   관리자 PC 에는 신뢰하는 서명자 목록(~/.config/devmaru-fleet/release-allowed-signers, DEVMARU_FLEET_SIGNERS 로 변경)에 한 줄을 넣는다:
#         devmaru-release <공개키 한 줄>        (공개키: ssh-keygen -y -f <개인키> 로 얻는다)
set -euo pipefail
T=${1:?"사용: $0 <tarball> <개인키 파일>"}; K=${2:?"사용: $0 <tarball> <개인키 파일>"}
[ -f "$T" ] || { echo "실패: 파일이 없습니다: $T" >&2; exit 1; }; [ -f "$K" ] || { echo "실패: 개인키가 없습니다: $K" >&2; exit 1; }
rm -f "$T.sig"; ssh-keygen -Y sign -q -f "$K" -n devmaru-release "$T"
echo "서명: $T.sig"; echo "관리자 PC 신뢰 서명자 목록에 넣을 줄:"; echo "devmaru-release $(ssh-keygen -y -f "$K")"
