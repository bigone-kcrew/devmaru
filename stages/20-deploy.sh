#!/usr/bin/env bash
# 렌더링 → 배포: 템플릿 트리에 사용자 값을 넣고 서버 경로에 둔다. 그룹·디렉터리·도커 네트워크도 여기서 만든다.
set -euo pipefail
echo "== 파일 배포"
python3 - <<PY
import sys, os; sys.path.insert(0, os.environ["KIT"] + "/lib")
import devmaru_render as R
vals = {k: os.environ[k] for k in os.environ if k.isupper()}
left, bad = R.render_tree(os.environ["KIT"] + "/tree", os.environ["RENDERED"], vals)
if left or bad:
    print("실패: 렌더링 점검 실패", left[:3], bad[:3]); sys.exit(1)
print("성공: 렌더링 점검(미해결 토큰 0 · 문법 오류 0)")
PY
R="$RENDERED"; O=/opt/$PFX; S=/srv/$PFX
getent group "$PFX" >/dev/null || groupadd --gid "$GID" "$PFX"
[ "$(getent group "$PFX" | cut -d: -f3)" = "$GID" ] || { echo "실패: 그룹 $PFX 의 GID 가 $GID 가 아닙니다"; exit 1; }
usermod -aG "$PFX" "$ADMIN_USER"
echo "성공: 그룹 $PFX (gid $GID), $ADMIN_USER 추가"
# 보안(1.8.3 F6): 회원 폴더 ACL 의 u:1000 은 SFTPGo 컨테이너(uid 1000)용이다. 호스트의 uid 1000 이 회원이 되면 그 회원이 전원 데이터를 읽고 쓴다.
# uid 1000 이 비어 있으면 잠긴 서비스 계정으로 선점해 회원이 받지 못하게 한다. 관리자(ADMIN_USER)가 1000 이면 그대로 둔다.
U1000=$(getent passwd 1000 | cut -d: -f1 || true)   # 1.9.3: uid 1000 이 없으면 getent 가 2 를 돌려줘 pipefail 로 단계가 중단되던 것(Lima·일부 클라우드 이미지)
if [ -z "$U1000" ]; then useradd -u 1000 -r -M -N -s /usr/sbin/nologin "$PFX-files" && echo "성공: uid 1000 을 서비스 계정 $PFX-files 로 선점(회원이 받지 못하게)" || echo "경고: uid 1000 을 선점하지 못했습니다 — 첫 회원이 uid 1000 을 받으면 전원 데이터에 접근합니다"
elif [ "$U1000" != "$ADMIN_USER" ] && [ "$U1000" != "$PFX-files" ]; then echo "경고: 호스트 uid 1000 이 $U1000 입니다(관리자 아님) — 회원 폴더 ACL 의 u:1000(SFTPGo 용)으로 이 계정이 전원 데이터에 접근합니다. 회원이 아닌 계정인지 확인하세요"; fi
# 보안(1.8.3 C1): 회원(그룹 $PFX)이 sftp 로 이 폴더의 항목을 이름 바꾸거나 새로 만들 수 있으면 root 가 실행하는 경로(<O>/scripts 등)를 바꿔치기해 root 가 된다.
# 그래서 그룹 쓰기를 모두 뺀다(예전 2775). 이 단계는 업데이트 때도 다시 돌며 install -d -m 이 기존 폴더의 모드를 고쳐 준다.
# 쓰기가 필요한 곳은 공용 공간 <S>/shared 뿐이다(회원 공용 · sticky 3775 — 남의 항목은 못 지움. 접근 정책 도구가 정책(rw/ro)에 맞춰 3775/3755 로 다시 맞춘다).
install -d -o root -g root -m 0755 "$O"
# 5B(1.9.1): 신규 설치(회원 폴더 상위가 아직 없음)는 회원 폴더 최상위를 root 소유로 운영한다 — site.env 에 USERS_TOP_ROOT=1. 기존 서버는 여기서 바꾸지 않는다(<접두어>-users-lock 으로만)
[ -d "$S/users" ] || { grep -q '^USERS_TOP_ROOT=' "$SITE_ENV" 2>/dev/null || echo 'USERS_TOP_ROOT=1' >> "$SITE_ENV"; echo "성공: 신규 설치 — 회원 폴더 최상위 root 소유(USERS_TOP_ROOT=1)"; }
install -d -o root -g "$PFX" -m 2755 "$S" "$S/users" "$S/public" "$S/services"
install -d -o root -g "$PFX" -m 3775 "$S/shared"
# 온보딩 폴더: 그룹(회원 포함)이 쓸 수 없다 — 회원이 파일·심볼릭 링크를 심어 root 도구가 엉뚱한 파일을 읽거나 쓰게 하는 것을 막는다(0750, setgid 없음)
install -d -o root -g "$PFX" -m 0750 "$S/onboarding"
install -d -o root -g root -m 0700 "/srv/$PFX/backups"   # 1.9.3: backup 모듈 없이도 db-policy(보관 기간 지난 회원 DB 덤프)가 쓸 폴더가 있어야 한다
install -d -o root -g root -m 0755 "/etc/$PFX" "$S/admin-ops/site" "$S/admin-harness/bin" "$S/nvme" "$S/canary" "$S/public/portal" "$S/public/skills" "$S/public/tools" "$S/public/assets" "$O/config" "$O/config/env" "$O/images" "$O/compose" "$O/docs" "$O/tools"
install -d -o root -g root -m 0700 "/etc/$PFX/secrets"
cp_tree(){ [ -e "$R/$1" ] && { mkdir -p "$2"; rsync -a "$R/$1/" "$2/"; }; }
cp_tree host/scripts "$O/scripts"; cp_tree host/sbin /usr/local/sbin; cp_tree host/bin /usr/local/bin; cp_tree host/admin-bin "$S/admin-harness/bin"
cp_tree host/systemd /etc/systemd/system; cp_tree host/libexec /usr/local/libexec
# 문서가 안내하는 짧은 명령 이름(<접두어>-onboarding-seal)이 PATH 에 있게 한다 — 실제 파일은 $O/scripts 에 있다(1.4.0 은 이 링크가 없어 «command not found» 였다)
[ -x "$O/scripts/$PFX-onboarding-seal" ] && ln -sfn "$O/scripts/$PFX-onboarding-seal" "/usr/local/sbin/$PFX-onboarding-seal"
[ -d "$R/host/etc" ] && rsync -a --ignore-existing "$R/host/etc/" "/etc/$PFX/"   # 공개 샌드박스 설정·앱 한도(관리자가 고친 파일은 덮어쓰지 않는다)
# 회원 SSH 진입: 로그인 훅(자동으로 개발환경 입장) · sudoers(member-shell 한 명령만) · sshd 드롭인(회원 그룹만 비밀번호 로그인)
[ -d "$R/host/profile.d" ] && install -m 0644 "$R"/host/profile.d/* /etc/profile.d/
for f in "$R"/host/sudoers/*; do [ -f "$f" ] || continue; d=/etc/sudoers.d/$(basename "$f"); install -m 0440 "$f" "$d"; visudo -cf "$d" >/dev/null || { rm -f "$d"; echo "실패: sudoers 검증 실패 — $d"; exit 1; }; done
# 회원 SSH 관문(1.17.0, site.env MEMBER_SSH_GATE=1 — 1.17.1부터 새 설치 기본 켬, 키 없는 기존 서버는 꺼짐): 꺼져 있으면 sshd 조각의 «# >>> MEMBER_SSH_GATE» 구간을 지워 1.16.0 과 같은 파일을 둔다
SSHG='/# >>> MEMBER_SSH_GATE/,/# <<< MEMBER_SSH_GATE/d'; [ "${MEMBER_SSH_GATE:-0}" = 1 ] && SSHG=''
for f in "$R"/host/sshd/*; do [ -f "$f" ] || continue; d=/etc/ssh/sshd_config.d/$(basename "$f"); _t=$(mktemp); sed "$SSHG" "$f" > "$_t"; install -m 0644 "$_t" "$d"; rm -f "$_t"; install -d -m 0755 /run/sshd; sshd -t || { rm -f "$d"; echo "실패: sshd 설정 검증 실패 — $d 를 되돌렸습니다"; exit 1; }; done
systemctl enable --now ssh >/dev/null 2>&1 || systemctl enable --now sshd >/dev/null 2>&1 || echo "경고: ssh 서비스를 켜지 못했습니다 — 회원이 SSH 로 접속할 수 없을 수 있습니다(systemctl status ssh)"
systemctl reload ssh >/dev/null 2>&1 || systemctl reload sshd >/dev/null 2>&1 || true
# 회원 SSH 관문(MEMBER_SSH_GATE=1 일 때만): 회원(관리자·root 제외) 로그인 셸 = SSH 진입점 — bash 면 ~/.bashrc 로 ForceCommand 를 우회한다. /bin/bash 인 회원만 바꾼다(nologin 등은 그대로).
# 관문을 다시 끄면 셸은 그대로 둔다(ssh-entry 셸은 관문 없이도 같은 경로로 동작) — 되돌리려면 usermod -s /bin/bash <회원>
ENTRY="$O/scripts/$PFX-ssh-entry"
if [ "${MEMBER_SSH_GATE:-0}" = 1 ] && [ -x "$ENTRY" ]; then for _m in $(getent group "$PFX" | cut -d: -f4 | tr ',' ' '); do
  [ "$_m" = "$ADMIN_USER" ] || [ "$_m" = root ] && continue
  if [ "$(getent passwd "$_m" | cut -d: -f7)" = /bin/bash ]; then usermod -s "$ENTRY" "$_m" && echo "성공: 회원 $_m 로그인 셸 → $PFX-ssh-entry" || echo "경고: 회원 $_m 로그인 셸을 바꾸지 못했습니다"; fi
done; fi
# SSH 비밀번호 변경 → 파일 서비스(SFTPGo)·Samba 비밀번호 동기화(PAM)
if [ -d "$R/host/pam" ]; then install -m 0644 "$R"/host/pam/* /usr/share/pam-configs/; pam-auth-update --package >/dev/null 2>&1 || echo "경고: pam-auth-update 실패 — 비밀번호 동기화가 꺼져 있을 수 있음"; fi
cp_tree golden "$O/images/dev"; rm -rf "$O"/images/dev/skills/memory-{save,forget,status}   # 1.2.0: 제거된 memory 스킬(rsync 는 지우지 않으므로 옛 설치에 남은 것을 치운다)
install -d -m 0755 "$O/images/dev/releases"   # Golden 운영 도구(<접두어>-golden)의 릴리스 기록 자리
PGP=$(sed -nE 's/^[[:space:]]*image:[[:space:]]*//p' "$O/compose/postgres/compose.yml" 2>/dev/null | head -1 || true)   # 1.21.0: 덮어쓰기 전 PostgreSQL 핀(메이저 변경 보호 판단용)
N8P=$(sed -nE 's/^[[:space:]]*image:[[:space:]]*//p' "$O/compose/n8n/compose.yml" 2>/dev/null | head -1 || true)   # 1.12.2: 덮어쓰기 전 n8n 핀(메이저 변경 보호 판단용)
cp_tree images/postgres "$O/images/postgres"; cp_tree compose "$O/compose"
# 1.12.2: n8n 메이저 변경 보호 — 기존 n8n 과 메이저가 다르면 image 줄을 지금 이미지로 되돌려 보류(--n8n-major-ok 이면 백업·검사 뒤 진행, 실패하면 중단)
# 1.21.0: PostgreSQL 메이저 변경 보호 — 기존 DB 와 메이저가 다르면 image 줄을 지금 이미지로 되돌려 보류한다(자동 변환은 하지 않는다 — docs/POSTGRES.md)
[ -f "$O/compose/postgres/compose.yml" ] && { bash "$KIT/lib/pg-major-guard.sh" apply "$O/compose/postgres/compose.yml" "$PGP" || exit 1; }
[ -f "$O/compose/n8n/compose.yml" ] && { bash "$KIT/lib/n8n-major-guard.sh" apply "$O/compose/n8n/compose.yml" "$N8P" || exit 1; }
# 1.9.7: 운영 안내 페이지(/ops)를 기본 제공 — 이미 있으면 덮어쓰지 않는다(운영자가 고쳤을 수 있다. 새 판으로 바꾸려면 파일을 지우고 이 단계를 다시)
if [ -f "$R/ops/index.html" ]; then
  if [ -e "$S/admin-ops/site/index.html" ]; then echo "안내: 운영 안내 페이지가 이미 있어 그대로 둡니다($S/admin-ops/site/index.html)"
  else install -m 0644 -o root -g root "$R/ops/index.html" "$S/admin-ops/site/index.html" && echo "성공: 운영 안내 페이지 $S/admin-ops/site/index.html"; fi
fi
# 1.13.0: remote-services.json(운영자가 켠 외부 MCP 서비스 목록)은 이미 있으면 덮어쓰지 않는다 — candidates.json 등 나머지는 킷 것으로 갱신
cp_mcp(){ [ -e "$R/managed-mcp" ] || return 0; mkdir -p "$O/managed-mcp"; rsync -a --exclude=/remote-services.json "$R/managed-mcp/" "$O/managed-mcp/"; [ ! -e "$R/managed-mcp/remote-services.json" ] || [ -e "$O/managed-mcp/remote-services.json" ] || cp -a "$R/managed-mcp/remote-services.json" "$O/managed-mcp/remote-services.json"; }
cp_mcp; cp_tree member-tools "$O/member-tools"; cp_tree bootstrap "$O/bootstrap"
cp_tree config/agent-defaults "$O/config/agent-defaults"; cp_tree api-catalog/bin "$O/api-catalog/bin"; cp_tree caddy "$O/caddy"; cp_tree samba "$O/samba"; cp_tree n8n-workflows "$O/n8n-workflows"
systemctl daemon-reload
# 에이전트용 안내서: 실제 접두어·도메인으로 치환한 사본을 /opt/<접두어>/AGENTS.md 에 둔다
[ -f "$KIT/AGENTS.md" ] && { sed "s/<접두어>/$PFX/g; s#<도메인>#$DOMAIN#g" "$KIT/AGENTS.md" > "$O/AGENTS.md"; chmod 0644 "$O/AGENTS.md"; echo "성공: 에이전트 안내서 $O/AGENTS.md"; }
echo "성공: 파일 배포(스크립트 $(ls "$O/scripts" | wc -l)개, sbin/bin 링크 포함)"
# 도커 네트워크
while IFS='|' read -r n s; do
  case "$n" in ''|\#*) continue;; esac
  docker network inspect "$n" >/dev/null 2>&1 || docker network create --subnet "$s" "$n" >/dev/null
  echo "성공: 네트워크 $n ($s)"
done < <(sed "s/@@PFX@@/$PFX/g" "$KIT/config/networks.list")
# 5B 교정: USERS_TOP_ROOT=1 인 서버에서 어긋난 회원 폴더 최상위(이관 rsync·복원이 되살린 회원 소유 등)를 다시 잠근다 — 1 이 아니면 아무것도 하지 않는다. 기록은 /var/lib/<접두어>/users-lock/
[ -x "/usr/local/sbin/$PFX-users-lock" ] && { "/usr/local/sbin/$PFX-users-lock" enforce || echo "경고: 회원 폴더 최상위 교정 실패 — sudo $PFX-users-lock plan 으로 확인"; }
# 접근 정책 초기 적용(공유 공간 /shared/workspaces·회원 목록 만들기). 정책은 site.env 의 WORKSPACE_OTHERS · SHARED_DEFAULT
"/usr/local/sbin/$PFX-access" apply --all >/dev/null 2>&1 && echo "성공: 접근 정책 적용(공유 공간 준비)" || echo "경고: 접근 정책 초기 적용 실패 — 설치 뒤 sudo $PFX-access apply --all"
echo "결과: 통과"
