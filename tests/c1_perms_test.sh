#!/usr/bin/env bash
# 1.8.3 C1(회원→root) 시험 — VM 없이: (a) 20-deploy 단계가 만드는 폴더 모드, (b) doctor 의 «root 실행 경로 체인» 검사(임시 폴더로 취약/안전 구성 흉내).
# 실행: bash kit/tests/c1_perms_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
STG="$H/kit/stages/20-deploy.sh"

echo "== (a) 20-deploy 가 만드는 모드"
REC="$T/rec"; : > "$REC"
# install 대역: «모드 소유자 그룹 경로» 를 기록한다(-d 만 흉내)
rec_install(){ local m="" o="" g="" a=(); while [ $# -gt 0 ]; do case $1 in -d) ;; -m) m=$2; shift;; -o) o=$2; shift;; -g) g=$2; shift;; *) a+=("$1");; esac; shift; done
  for p in "${a[@]}"; do echo "$m $o $g $p" >> "$REC"; done; }
PFX=tst; O=/opt/tst; S=/srv/tst
while IFS= read -r l; do ( install(){ rec_install "$@"; }; eval "$l" ); done < <(grep -E '^install -d -o root -g' "$STG")
mode_of(){ awk -v p="$1" '$4==p {m=$1} END{print m}' "$REC"; }
chk "/opt/tst 는 root:root 0755" bash -c "grep -qx '0755 root root /opt/tst' '$REC'"
for d in /srv/tst /srv/tst/users /srv/tst/public /srv/tst/services; do
  m=$(mode_of $d); chk "$d 는 그룹·기타 쓰기 없음($m)" bash -c "[ -n '$m' ] && [ \$(( 0${m: -2:1} & 2 )) -eq 0 ] && [ \$(( 0${m: -1} & 2 )) -eq 0 ]"
done
chk "/srv/tst/shared 는 회원 공용 쓰기 + sticky(3775)" bash -c "[ '$(mode_of /srv/tst/shared)' = 3775 ]"
chk "그룹 소유 폴더 중 그룹 쓰기가 있는 것은 shared 뿐" bash -c "! awk '\$3==\"tst\" && \$4!=\"/srv/tst/shared\" {print \$1, \$4}' '$REC' | while read m p; do [ \$(( 0\${m: -2:1} & 2 )) -ne 0 ] && echo \$p; done | grep -q ."
chk "onboarding 은 0750(그룹 쓰기 없음)" bash -c "grep -q '^0750 root tst /srv/tst/onboarding' '$REC'"
chk "예전 2775 로 만드는 install 줄이 없다" bash -c "! grep -E '^install ' '$STG' | grep -q 2775"
# update 경로: install -d -m 은 기존 폴더 모드도 바꾼다(옛 설치의 2775 가 교정되는지)
D="$T/old"; mkdir -p "$D/users"; chmod 2775 "$D" "$D/users"
install -d -m 2755 "$D" "$D/users"
chk "기존 2775 폴더가 install -d -m 2755 로 교정된다" bash -c "[ \$(stat -c %a '$D') = 2755 ] && [ \$(stat -c %a '$D/users') = 2755 ]"
chmod 2775 "$D"; install -d -m 0755 "$D"
chk "기존 2775 폴더가 install -d -m 0755 로 그룹 쓰기를 잃는다" bash -c "[ \$(( 0\$(stat -c %a '$D' | tail -c 3 | head -c 1) & 2 )) -eq 0 ]"

echo "== (b) doctor 의 root 실행 경로 체인 검사"
build_render "$T/r"; DOC="$T/r/host/sbin/tst-doctor"
chk "렌더된 doctor 에 검사 블록이 있다" grep -q '>>> root-path-chain' "$DOC"
sed -n '/^# >>> root-path-chain/,/^# <<< root-path-chain/p' "$DOC" > "$T/block.sh"
wrn(){ :; }
source "$T/block.sh"; export -f chain_unsafe root_exec_paths
export DOCTOR_ROOT_UID; DOCTOR_ROOT_UID=$(id -u); export DOCTOR_CHAIN_TOP="$T/fs"
mk(){ rm -rf "$T/fs"; mkdir -p "$T/fs/opt/tst/scripts"; echo '#!/bin/sh' > "$T/fs/opt/tst/scripts/tst-member-shell"; chmod 0755 "$T/fs/opt/tst/scripts/tst-member-shell"; chmod 0755 "$T/fs" "$T/fs/opt" "$T/fs/opt/tst" "$T/fs/opt/tst/scripts"; }
X="$T/fs/opt/tst/scripts/tst-member-shell"
mk; chk "안전한 구성(모두 0755·소유자 동일)은 통과" chain_unsafe "$X"
mk; chmod 2775 "$T/fs/opt/tst"; chk "상위 폴더 /opt/tst 가 그룹 쓰기(2775)면 실패" bash -c "! chain_unsafe '$X' >/dev/null"
mk; chmod 0775 "$T/fs/opt/tst/scripts"; chk "scripts 폴더가 그룹 쓰기면 실패" bash -c "! chain_unsafe '$X' >/dev/null"
mk; chmod 0757 "$T/fs/opt"; chk "기타 쓰기면 실패" bash -c "! chain_unsafe '$X' >/dev/null"
mk; chmod 0775 "$X"; chk "파일 자체가 그룹 쓰기면 실패" bash -c "! chain_unsafe '$X' >/dev/null"
mk; DOCTOR_ROOT_UID=0; [ "$(id -u)" = 0 ] && skip=1 || skip=0
if [ $skip = 0 ]; then chk "소유자가 root 가 아니면 실패" bash -c "! DOCTOR_ROOT_UID=0 chain_unsafe '$X' >/dev/null"; fi
DOCTOR_ROOT_UID=$(id -u)
# 심볼릭 링크(B2): 링크 자신의 모드(777)가 아니라 «링크 소유자 + 링크가 놓인 폴더 체인 + realpath 대상과 그 상위 체인» 으로 판정한다
mk; ln -s "$X" "$T/fs/opt/tst/link"; chk "B2: root 소유 링크 → 안전한 대상(링크 자신은 모드 777)은 통과" chain_unsafe "$T/fs/opt/tst/link"
mk; mkdir -p "$T/fs/usr/local/bin"; chmod 0755 "$T/fs/usr" "$T/fs/usr/local" "$T/fs/usr/local/bin"; ln -s "$X" "$T/fs/usr/local/bin/tst-member-update-all"
chk "B2: /usr/local/bin 의 링크 → /opt/tst/scripts 안전 대상은 통과(agent 모듈 sudoers 대상 모양)" chain_unsafe "$T/fs/usr/local/bin/tst-member-update-all"
mk; mkdir -p "$T/fs/evil"; chmod 0777 "$T/fs/evil"; cp "$X" "$T/fs/evil/x"; ln -s "$T/fs/evil" "$T/fs/opt/tst/via"
w=$(chain_unsafe "$T/fs/opt/tst/via/x"); rc=$?
chk "링크가 그룹/기타 쓰기 폴더 안 대상으로 가면 실패 — 실경로(realpath) 대상 폴더가 사유" bash -c "[ $rc = 1 ] && [[ '$w' == '$T/fs/evil '* ]]"
mk; mkdir -p "$T/fs/evil"; chmod 0777 "$T/fs/evil"; ln -s "$X" "$T/fs/evil/hop"; ln -s "$T/fs/evil/hop" "$T/fs/opt/tst/l2"
w=$(chain_unsafe "$T/fs/opt/tst/l2"); rc=$?
chk "링크 → (쓰기 가능 폴더의 링크) → 안전 대상이면 실패 — 중간 링크가 놓인 폴더가 사유" bash -c "[ $rc = 1 ] && [[ '$w' == '$T/fs/evil'* ]]"
# 음성 대조: 실경로·중간 링크 분기를 지운 사본은 위 실패 사례를 놓쳐야 한다(= 시험이 그 분기를 진짜로 검증한다)
sed 's|^  cands+=\$.\\n.\$(readlink -f.*$|  :|' "$T/block.sh" > "$T/block-noreal.sh"
sed 's|\[ -L "\$p" \] \|\| break;|break;|' "$T/block.sh" > "$T/block-nohop.sh"
chk "(대조 준비) 사본 두 개가 원본과 다르다" bash -c "! cmp -s '$T/block.sh' '$T/block-noreal.sh' && ! cmp -s '$T/block.sh' '$T/block-nohop.sh'"
mk; mkdir -p "$T/fs/evil"; chmod 0777 "$T/fs/evil"; cp "$X" "$T/fs/evil/x"; ln -s "$T/fs/evil" "$T/fs/opt/tst/via"
chk "(음성 대조) realpath 분기를 지우면 링크→쓰기 가능 폴더 사례를 놓친다" bash -c "source '$T/block-noreal.sh'; chain_unsafe '$T/fs/opt/tst/via/x' >/dev/null"
mk; mkdir -p "$T/fs/evil"; chmod 0777 "$T/fs/evil"; ln -s "$X" "$T/fs/evil/hop"; ln -s "$T/fs/evil/hop" "$T/fs/opt/tst/l2"
chk "(음성 대조) 중간 링크 분기를 지우면 중간 링크 사례를 놓친다" bash -c "source '$T/block-nohop.sh'; chain_unsafe '$T/fs/opt/tst/l2' >/dev/null"
# 경로 추출: 실제 렌더된 sudoers·sshd 드롭인에서
SD="$T/sd"; DD="$T/dd"; mkdir -p "$SD" "$DD"; cp "$T/r"/host/sudoers/* "$SD/"; cp "$T/r"/host/sshd/* "$DD/"
export DOCTOR_SUDOERS=/dev/null DOCTOR_SUDOERS_D="$SD" DOCTOR_SSHD=/dev/null DOCTOR_SSHD_D="$DD"
P=$(root_exec_paths | sort -u)
chk "렌더된 sudoers 의 NOPASSWD 경로(member-shell)를 뽑는다" grep -qx '/opt/tst/scripts/tst-member-shell' <<<"$P"
chk "렌더된 sshd 의 ForceCommand 경로(ssh-entry)를 뽑는다" grep -qx '/opt/tst/scripts/tst-ssh-entry' <<<"$P"
# agent 모듈의 sudoers 는 설치 때 만들어진다 — agent-setup 의 ALLOW 배열로 같은 줄을 만들어 추출을 시험한다(B2 의 원인이던 링크 대상 /usr/local/bin/<접두어>-member-update-all 포함)
AS="$T/r/host/sbin/tst-agent-setup"; AD="$T/ad"; mkdir -p "$AD"
( S=/usr/local/sbin/tst; B=/usr/local/bin/tst; A=tst-agent; eval "$(sed -n '/^ALLOW=(/,/^)/p' "$AS")"
  { printf '%s ALL=(root) NOPASSWD: ' "$A"; for i in "${!ALLOW[@]}"; do [ "$i" = 0 ] || printf ', '; printf '%s' "${ALLOW[$i]}"; done; echo; } > "$AD/tst-agent" )
export DOCTOR_SUDOERS_D="$AD"; PA=$(root_exec_paths | sort -u); export DOCTOR_SUDOERS_D="$SD"
chk "agent sudoers 에서 member-update-all(링크 대상)·doctor 경로를 뽑는다" bash -c "grep -qx '/usr/local/bin/tst-member-update-all' <<<'$PA' && grep -qx '/usr/local/sbin/tst-doctor' <<<'$PA'"
chk "인자(-c *)·쉼표 뒤 항목이 경로로 새지 않는다" bash -c "[ \$(printf '%s\n' '$P' | wc -l) = 2 ]"
echo "== (c) doctor 경고 검사: 최상위 폴더 그룹 쓰기(I1) · uid 1000 회원(m6) · 페어링 파일 권한(I2)"
sed -n '/^# 폴더 모드(1.8.3)/,/^free=/p' "$DOC" | sed '$d' | sed -e "s#/opt/\$PFX#$T/h/opt#g" -e "s#/srv/\$PFX#$T/h/srv#g" > "$T/hyg.sh"
chk "검사 블록을 뽑았다" grep -q 'wd=' "$T/hyg.sh"
mkdir -p "$T/gbin"; printf '#!/bin/bash\n[ "$1" = passwd ] && [ "$2" = 1000 ] && { [ -n "${FAKE_U1000:-}" ] && echo "$FAKE_U1000:x:1000:1000::/h:/bin/false"; exit 0; }\nexit 2\n' > "$T/gbin/getent"; chmod +x "$T/gbin/getent"
hy(){ ( PFX=tst; PATH="$T/gbin:$PATH"; pass(){ echo "OK $*"; }; wrn(){ echo "WARN $*"; }; source "$T/hyg.sh" ) 2>&1; }
hmk(){ rm -rf "$T/h"; mkdir -p "$T/h/opt" "$T/h/srv/users/alice" "$T/h/srv/public" "$T/h/srv/services" "$T/h/srv/onboarding/alice"; chmod 0755 "$T/h/opt" "$T/h/srv" "$T/h/srv/users" "$T/h/srv/public" "$T/h/srv/services"; }
ONBOARD_CHANNELS=""; MAIL_MODE=""
hmk; chk "정상 모드(2755 등)는 폴더 경고 없음" bash -c "grep -q '^OK /opt' <<<'$(hy)'"
hmk; chmod 2775 "$T/h/srv/users"; chk "이관 rsync 뒤 users 가 2775 면 경고(그 폴더 이름 포함)" bash -c "grep -q '^WARN .*h/srv/users(2775)' <<<'$(hy)'"
hmk; chmod 0757 "$T/h/srv"; chk "기타 쓰기도 경고" bash -c "grep -q '^WARN .*(757)' <<<'$(hy)'"
hmk; chmod 3775 "$T/h/srv/shared" 2>/dev/null; mkdir -p "$T/h/srv/shared"; chmod 3775 "$T/h/srv/shared"; chk "shared(3775)는 예외 — 경고 없음" bash -c "grep -q '^OK /opt' <<<'$(hy)'"
hmk; chk "uid 1000 이 회원이 아니면 경고 없음" bash -c "! grep -q 'uid 1000' <<<'$(FAKE_U1000=tst-files hy)'"
hmk; chk "uid 1000 이 users/<이름> 폴더가 있는 회원이면 경고" bash -c "grep -q '^WARN 호스트 uid 1000 이 회원(alice)' <<<'$(FAKE_U1000=alice hy)'"
hmk; echo u > "$T/h/srv/onboarding/alice/pairing-url.txt"; chmod 0640 "$T/h/srv/onboarding/alice/pairing-url.txt"
chk "n8n 채널이 아닌데 페어링 파일이 0640 이면 경고" bash -c "grep -q '^WARN 페어링 파일 1개' <<<'$(hy)'"
chmod 0600 "$T/h/srv/onboarding/alice/pairing-url.txt"; chk "0600 이면 통과" bash -c "grep -q '^OK 페어링 파일 권한' <<<'$(hy)'"
chmod 0640 "$T/h/srv/onboarding/alice/pairing-url.txt"; chk "n8n 채널이면 0640 은 정상(검사 안 함)" bash -c "! grep -q '페어링 파일' <<<'$(MAIL_MODE=n8n hy)'"
finish
