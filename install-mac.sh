#!/usr/bin/env bash
# devmaru 맥 설치 도우미(Apple Silicon 맥 미니): 맥 터미널에서  curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install-mac.sh | bash
# 하는 일: 점검 → Lima 설치(brew) → Lima VM(Ubuntu 26.04 arm64) 만들기 → VM 안에서 install.sh 실행 → 마무리 안내. sudo 는 맥에서 쓰지 않습니다.
# 환경변수: DEVMARU_MAC_YES=1(질문 없이) DEVMARU_DOMAIN DEVMARU_BRAND DEVMARU_ADMIN_EMAIL DEVMARU_TLS(acme|internal) DEVMARU_VM DEVMARU_MODULES
#           DEVMARU_MAC_CPUS DEVMARU_MAC_MEMORY DEVMARU_MAC_DISK DEVMARU_MAC_FORCE=1(Intel 맥 강행) DEVMARU_MAC_POLL(감시 간격 초, 기본 15)
# macOS 기본 bash 3.2 호환: 연관 배열·${v,,}·mapfile 을 쓰지 않습니다. 모든 큰 동작은 main 안에 있어 curl | bash 로 읽혀도 중간에 stdin 을 먹지 않습니다.
set -u

DIR="$HOME/.devmaru-mac"
TTY="${DEVMARU_MAC_TTY:-/dev/tty}"
POLL="${DEVMARU_MAC_POLL:-15}"
INSTALL_URL="https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh"
PFX=devmaru
MODULES_DEFAULT="postgres caddy golden portal files kordoc markitdown crawl4ai backup"

die() { echo "실패: $*" >&2; exit 1; }
say() { echo "$*"; }
has_tty() { if [ "$TTY" = /dev/tty ]; then ( : </dev/tty ) 2>/dev/null; else [ -r "$TTY" ]; fi; }

# ask 변수이름 "질문" 기본값 — 터미널에서 읽는다(stdin 은 스크립트 자신이라 쓰지 않는다)
ask() {
  local __a=""
  printf '  %s [%s]: ' "$2" "$3" >&2
  IFS= read -r __a <&3 || __a=""
  [ -n "$__a" ] || __a="$3"
  eval "$1=\$__a"
}

bad_text() {   # 설정 파일을 깨는 문자(따옴표·역슬래시·$·백틱·#·;|&<>()·개행·제어문자)가 있으면 0(= 나쁨)
  case "$1" in *'"'*|*"'"*|*'\'*|*'$'*|*'`'*|*'#'*|*';'*|*'|'*|*'&'*|*'<'*|*'>'*|*'('*|*')'*|*'!'*) return 0;; esac
  case "$1" in *"
"*) return 0;; esac
  [ -n "$(printf %s "$1" | LC_ALL=C tr -d '\040-\176\200-\377')" ] && return 0   # 제어문자
  return 1
}

check_num() { case "$2" in ''|*[!0-9]*) die "$1 는 숫자여야 합니다(받은 값: $2)";; esac; [ "$2" -ge 1 ] || die "$1 는 1 이상이어야 합니다"; }

write_yaml() {   # $1 파일 $2 cpus $3 memory $4 disk — docs/MAC.md «VM 정의» 와 같은 값
  cat >"$1" <<EOF
# devmaru 맥 서버용 Lima VM 정의 — Ubuntu 26.04 arm64 (Apple Virtualization). install-mac.sh 가 만들었습니다(docs/MAC.md 와 같은 값).
vmType: vz
arch: aarch64
cpus: $2
memory: "$3GiB"
disk: "$4GiB"
images:
  - location: "https://cloud-images.ubuntu.com/releases/resolute/release/ubuntu-26.04-server-cloudimg-arm64.img"
    arch: "aarch64"
mounts: []
containerd:
  system: false
  user: false
rosetta:
  enabled: false

# 웹(80/443)만 LAN·인터넷에서 들어오게 0.0.0.0 으로 공개한다. 한계: 이 전달기를 거치면 모든 접속자 IP 가 ::1 로 보인다(docs/MAC.md 2절).
portForwards:
  - guestPort: 80
    hostIP: "0.0.0.0"
  - guestPort: 443
    hostIP: "0.0.0.0"
EOF
}

lm() { limactl "$@" </dev/null; }   # VM 안 명령은 stdin 을 비워 스크립트 본문을 먹지 않게 한다

main() {
  # ── 1. 점검 ─────────────────────────────────────────────
  [ "$(uname)" = Darwin ] || die "이 스크립트는 맥용입니다. 리눅스 서버는 install.sh 를 쓰세요(curl -fsSL https://raw.githubusercontent.com/bigone-kcrew/devmaru/main/install.sh | sudo bash)"
  if [ "$(uname -m)" != arm64 ]; then
    say "경고: Apple Silicon(arm64) 맥에서만 시험했습니다. Intel 맥(또는 Rosetta 터미널)은 시험하지 않았습니다."
    [ "${DEVMARU_MAC_FORCE:-0}" = 1 ] || die "그래도 진행하려면 DEVMARU_MAC_FORCE=1 을 앞에 붙여 다시 실행하세요"
  fi
  xcode-select -p >/dev/null 2>&1 || die "명령줄 도구(Command Line Tools)가 없습니다. 사람의 승인 창이 필요해 자동 설치하지 않습니다.
  맥 터미널에서 직접 실행하세요:  xcode-select --install
  설치가 끝나면 이 명령을 다시 실행하세요."
  if ! command -v brew >/dev/null 2>&1; then
    [ -x /opt/homebrew/bin/brew ] && PATH="/opt/homebrew/bin:$PATH"
  fi
  command -v brew >/dev/null 2>&1 || die "Homebrew 가 없습니다. 관리자 비밀번호가 필요해 자동 설치하지 않습니다.
  맥 터미널에서 직접 실행하세요:  /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"
  끝나면 화면에 나오는 «Next steps» 의 두 줄(brew shellenv)을 실행한 뒤 이 명령을 다시 실행하세요."

  # ── 2. Lima ─────────────────────────────────────────────
  if ! command -v limactl >/dev/null 2>&1; then
    say "Lima 가 없어 설치합니다: brew install lima"
    brew install lima </dev/null || die "brew install lima 가 실패했습니다. 위 출력을 확인하고 해결한 뒤 다시 실행하세요"
    command -v limactl >/dev/null 2>&1 || die "brew 는 끝났지만 limactl 을 찾지 못했습니다. 새 터미널을 열어 다시 실행하세요"
  fi
  say "Lima: $(limactl --version 2>&1 | head -1)"

  # ── 3. 입력 ─────────────────────────────────────────────
  local interactive=1
  if [ "${DEVMARU_MAC_YES:-0}" = 1 ] || ! has_tty; then interactive=0; fi
  local ncpu mem_total cpus mem disk
  ncpu=$(sysctl -n hw.ncpu 2>/dev/null || echo 4); mem_total=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
  case "$ncpu" in ''|*[!0-9]*) ncpu=4;; esac; case "$mem_total" in ''|*[!0-9]*) mem_total=0;; esac
  cpus=$((ncpu / 2)); [ "$cpus" -ge 4 ] || cpus=4
  mem=$((mem_total / 1073741824 / 2)); [ "$mem" -ge 8 ] || mem=8; [ "$mem" -le 24 ] || mem=24
  disk=200
  cpus="${DEVMARU_MAC_CPUS:-$cpus}"; mem="${DEVMARU_MAC_MEMORY:-$mem}"; disk="${DEVMARU_MAC_DISK:-$disk}"

  local DOMAIN="${DEVMARU_DOMAIN:-}" BRAND="${DEVMARU_BRAND:-우리회사}" EMAIL="${DEVMARU_ADMIN_EMAIL:-}" TLS="${DEVMARU_TLS:-}" VM="${DEVMARU_VM:-devmaru}" MODULES="${DEVMARU_MODULES:-$MODULES_DEFAULT}"
  if [ "$interactive" = 1 ]; then
    exec 3<"$TTY"   # 터미널을 한 번만 열어 둔다(질문마다 다시 열면 FIFO·일부 터미널에서 입력을 잃는다)
    say ""; say "질문에 답하세요. Enter 만 누르면 [기본값]을 씁니다."
    ask DOMAIN "도메인(예: example.org)" "$DOMAIN"
    ask BRAND "서비스 이름" "$BRAND"
    [ -n "$EMAIL" ] || EMAIL="admin@$DOMAIN"
    ask EMAIL "관리자 이메일" "$EMAIL"
    if [ -z "$TLS" ]; then
      local a; ask a "도메인 DNS 와 공유기 80/443 포워딩이 이미 준비됐나요? (y/n)" "n"
      case "$a" in y|Y|yes|YES) TLS=acme;; *) TLS=internal;; esac
    fi
    ask VM "VM 이름" "$VM"
    ask cpus "VM 코어 수" "$cpus"; ask mem "VM 메모리(GiB)" "$mem"; ask disk "VM 디스크(GiB)" "$disk"
  else
    [ -n "$EMAIL" ] || EMAIL="admin@$DOMAIN"
    [ -n "$TLS" ] || TLS=internal
  fi
  [ -n "$DOMAIN" ] || die "도메인이 필요합니다. 비대화 모드는 DEVMARU_DOMAIN=example.org 처럼 지정하세요"
  [ "$(printf %s "$DOMAIN" | wc -l | tr -d ' ')" = 0 ] && printf %s "$DOMAIN" | grep -Eq '^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' || die "도메인 형식이 올바르지 않습니다(예: example.org): $DOMAIN"
  ! bad_text "$BRAND" || die "서비스 이름에 따옴표·#·\$·백틱·개행 등 설정 파일을 깨는 문자를 쓸 수 없습니다"
  [ -n "$BRAND" ] && [ "${#BRAND}" -le 40 ] || die "서비스 이름은 1~40자입니다"
  ! bad_text "$EMAIL" || die "관리자 이메일에 따옴표·#·\$·백틱·개행 등 설정 파일을 깨는 문자를 쓸 수 없습니다"
  printf %s "$EMAIL" | grep -Eq '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$' || die "관리자 이메일 형식이 올바르지 않습니다: $EMAIL"
  case "$TLS" in acme|internal) ;; *) die "TLS 는 acme 또는 internal 입니다(받은 값: $TLS)";; esac
  printf %s "$VM" | grep -Eq '^[A-Za-z][A-Za-z0-9-]{0,30}$' || die "VM 이름은 영문자로 시작하는 영문·숫자·- 31자 이하입니다"
  printf %s "$MODULES" | grep -Eq '^[a-z0-9 ]+$' || die "모듈 목록 형식이 올바르지 않습니다(공백으로 구분한 소문자 이름)"
  check_num 코어 "$cpus"; check_num 메모리 "$mem"; check_num 디스크 "$disk"
  local SKIP="" ; [ "$TLS" = internal ] && SKIP=" --skip-dns"

  local TZV
  TZV=$(readlink /etc/localtime 2>/dev/null | sed -n 's#.*zoneinfo/##p')
  printf %s "$TZV" | grep -Eq '^[A-Za-z0-9_+/-]+$' || TZV=UTC

  say ""
  say "── 설치 계획 ──────────────────────────────────────"
  say "  도메인          $DOMAIN"
  say "  서비스 이름     $BRAND"
  say "  관리자 이메일   $EMAIL"
  say "  인증서(TLS)     $TLS$( [ "$TLS" = internal ] && echo '  (DNS 점검 건너뜀 — 나중에 도메인으로 전환: docs/OPERATIONS.md «도메인 바꾸기»)' )"
  say "  VM              $VM  (코어 $cpus · 메모리 ${mem}GiB · 디스크 ${disk}GiB)"
  say "  시간대          $TZV"
  say "  설치 모듈       $MODULES"
  say "  n8n·admin 모듈은 넣지 않습니다: Lima 에서는 접속자 IP 가 ::1 로 보여 관리자 대역 제한이 동작하지 않습니다(docs/MAC.md 2절)."
  say "  약 40분 걸립니다(첫 이미지 받기·Golden 빌드). 맥 터미널을 닫아도 VM 안 설치는 계속됩니다."
  say "────────────────────────────────────────────────────"
  if [ "$interactive" = 1 ]; then
    local go; ask go "이대로 진행할까요? (y/N)" "N"
    case "$go" in y|Y|yes|YES) ;; *) die "취소했습니다";; esac
  fi

  # ── 4. VM ───────────────────────────────────────────────
  mkdir -p "$DIR" || die "$DIR 를 만들 수 없습니다"
  local YAML="$DIR/lima-$VM.yaml" STARTLOG="$DIR/lima-start.log" names
  names=$(lm list -q 2>/dev/null) || die "limactl list 가 실패했습니다"
  if printf '%s\n' "$names" | grep -qx "$VM"; then
    say "이미 '$VM' VM 이 있습니다 — 새로 만들지 않고 그 VM 안에서 이어서 설치합니다."
    local st; st=$(lm list --format '{{.Status}}' "$VM" 2>/dev/null | head -1)
    if [ "$st" != Running ]; then
      say "VM 상태가 '${st:-알 수 없음}' 이라 시작합니다: limactl start $VM"
      lm start "$VM" >"$STARTLOG" 2>&1 || die "VM 시작 실패. 로그: $STARTLOG"
    fi
  else
    write_yaml "$YAML" "$cpus" "$mem" "$disk" || die "$YAML 를 쓸 수 없습니다"
    say "VM 정의를 썼습니다: $YAML"
    say "VM 을 만들고 시작합니다(첫 부팅은 이미지 받기 때문에 몇 분 걸립니다). 로그: $STARTLOG"
    lm start --name="$VM" --tty=false "$YAML" >"$STARTLOG" 2>&1 &
    local pid=$! t0=$SECONDS
    while kill -0 "$pid" 2>/dev/null; do printf '.'; sleep "$POLL"; done
    wait "$pid"; local rc=$?
    echo " ($((SECONDS - t0))초)"
    [ "$rc" = 0 ] || { tail -20 "$STARTLOG" >&2; die "VM 시작 실패(코드 $rc). 위는 로그 끝 20줄, 전체: $STARTLOG. 해결 뒤 같은 명령을 다시 실행하세요(이미 만들어졌다면 이어서 진행합니다)"; }
  fi
  lm autostart enable "$VM" >>"$STARTLOG" 2>&1 || say "경고: limactl autostart enable 실패 — 맥 로그인 때 VM 이 자동으로 시작되지 않을 수 있습니다(로그: $STARTLOG)"

  # ── 5. VM 안 설치 ───────────────────────────────────────
  local VU; VU=$(lm shell "$VM" -- id -un 2>/dev/null | tail -1)
  [ -n "$VU" ] || die "VM 안 사용자 이름을 알 수 없습니다(limactl shell $VM 이 안 됩니다)"
  printf %s "$VU" | grep -Eq '^[a-z_][a-z0-9_.-]*$' || die "VM 사용자 이름 형식이 이상합니다: $VU"

  local state
  state=$(lm shell "$VM" -- bash -c '
    if [ -f ~/devmaru-install.pid ] && [ ! -f ~/devmaru-install.rc ] && kill -0 "$(cat ~/devmaru-install.pid)" 2>/dev/null; then echo RUNNING; exit; fi
    F=/var/lib/devmaru/install/state.json
    if sudo -n test -s $F; then
      if sudo -n grep -q "\"status\": \"ok\"" $F && ! sudo -n grep -Eq "\"status\": \"(running|failed)\"" $F && grep -qs "설치 완료" ~/devmaru-install.log ~/devmaru-install.log.prev; then echo DONE; else echo PARTIAL; fi
    else echo FRESH; fi' 2>/dev/null | tail -1)

  case "$state" in
    DONE) say "이미 설치가 끝난 VM 입니다 — 설치는 건너뛰고 점검만 합니다." ;;
    RUNNING) say "VM 안에서 설치가 이미 진행 중입니다 — 이어서 지켜봅니다." ;;
    PARTIAL|FRESH)
      local MODE=fresh; [ "$state" = PARTIAL ] && { MODE=resume; say "이전 설치가 끝나지 않았습니다 — devmaru-install --resume 으로 실패한 단계부터 이어서 합니다."; }
      limactl shell "$VM" -- bash -s <<EOF || die "VM 안에 설정 파일을 쓰지 못했습니다"
set -e
cat > "\$HOME/devmaru-site.env" <<'ENV'
PFX=$PFX
BRAND="$BRAND"
DOMAIN=$DOMAIN
PORTAL_LABEL=portal
ADMIN_USER=$VU
ADMIN_EMAIL=$EMAIL
ADMIN_CIDRS="127.0.0.1/32 192.168.5.0/24"
SSH_PORT=22
TZ=$TZV
TLS_MODE=$TLS
MODULES="$MODULES"
ENV
cat > "\$HOME/devmaru-run.sh" <<'RUN'
#!/usr/bin/env bash
# install-mac.sh 가 만든 VM 안 실행기: nohup 으로 돌려 맥 터미널과 무관하게 계속된다. 종료 코드는 ~/devmaru-install.rc
echo \$\$ > "\$HOME/devmaru-install.pid"; rm -f "\$HOME/devmaru-install.rc"
if [ "\$1" = resume ] && [ -f /opt/devmaru-kit/bin/devmaru-install ]; then
  sudo python3 /opt/devmaru-kit/bin/devmaru-install --config "\$HOME/devmaru-site.env" --yes --resume$SKIP
else
  curl -fsSL -o "\$HOME/devmaru-install.sh" $INSTALL_URL && sudo DEVMARU_FORCE=1 bash "\$HOME/devmaru-install.sh" --config "\$HOME/devmaru-site.env" --yes$SKIP
fi
echo \$? > "\$HOME/devmaru-install.rc"
RUN
[ -f "\$HOME/devmaru-install.log" ] && mv -f "\$HOME/devmaru-install.log" "\$HOME/devmaru-install.log.prev" || true
setsid nohup bash "\$HOME/devmaru-run.sh" $MODE >"\$HOME/devmaru-install.log" 2>&1 </dev/null &
sleep 1
EOF
      ;;
    *) die "VM 안 설치 상태를 읽지 못했습니다(limactl shell $VM 확인)" ;;
  esac

  if [ "$state" != DONE ]; then
    say ""
    say "VM 안 설치를 지켜봅니다(${POLL}초마다 단계가 바뀔 때만 표시). Ctrl-C 를 눌러도 VM 안 설치는 계속됩니다."
    say "중간에 멈추면 이 명령을 다시 실행하세요 — 다시 이 명령을 실행하면 이어서 지켜봅니다."
    trap 'echo; echo "감시를 멈췄습니다. VM 안 설치는 계속됩니다. 다시 이 명령을 실행하면 이어서 지켜봅니다."; exit 130' INT
    local last="" out rcl stepl okl lostn=0 emptyn=0   # 연속 횟수 허용치: 막 시작한 직후 PID 파일이 아직 없는 순간·limactl 일시 실패를 바로 실패로 보지 않는다
    while :; do
      out=$(lm shell "$VM" -- bash -c '
        if [ -f ~/devmaru-install.rc ]; then echo "RC=$(cat ~/devmaru-install.rc)"
        elif [ -f ~/devmaru-install.pid ] && kill -0 "$(cat ~/devmaru-install.pid)" 2>/dev/null; then echo RC=running
        else echo RC=lost; fi
        grep -E "^\[[0-9]+/[0-9]+\]" ~/devmaru-install.log 2>/dev/null | tail -1
        grep -q "설치 완료" ~/devmaru-install.log 2>/dev/null && echo OK=1 || echo OK=0' 2>/dev/null)
      rcl=$(printf '%s\n' "$out" | grep '^RC=' | tail -1)
      stepl=$(printf '%s\n' "$out" | grep -E '^\[[0-9]+/[0-9]+\]' | tail -1)
      okl=$(printf '%s\n' "$out" | grep '^OK=' | tail -1)
      if [ -n "$stepl" ] && [ "$stepl" != "$last" ]; then echo "  $stepl"; last="$stepl"; fi
      case "$rcl" in
        RC=running) lostn=0; emptyn=0 ;;
        "") emptyn=$((emptyn + 1)); [ "$emptyn" -lt 20 ] || { fail_report "$VM" "VM 에서 응답을 읽지 못했습니다(limactl shell $VM 이 20번 연속 실패). VM 이 멈췄는지 limactl list 로 확인하세요"; exit 1; } ;;
        RC=0) [ "$okl" = OK=1 ] && break; fail_report "$VM" "설치 프로세스는 끝났지만 로그에 «설치 완료» 가 없습니다"; exit 1 ;;
        RC=lost) lostn=$((lostn + 1)); [ "$lostn" -lt 3 ] || { fail_report "$VM" "설치 프로세스가 사라졌습니다(VM 재부팅·강제 종료 가능성). 같은 명령을 다시 실행하면 --resume 으로 이어서 합니다"; exit 1; } ;;
        *) fail_report "$VM" "설치가 실패했습니다(${rcl#RC=})"; exit 1 ;;
      esac
      sleep "$POLL"
    done
    trap - INT
    say "설치가 끝났습니다."
  fi

  # ── 6. 마무리 ───────────────────────────────────────────
  say ""
  local doc
  doc=$(lm shell "$VM" -- sudo devmaru-doctor 2>&1 | grep '결과:' | tail -1)
  say "점검(devmaru-doctor): ${doc:-결과 줄을 읽지 못했습니다 — limactl shell $VM -- sudo devmaru-doctor 로 직접 확인하세요}"
  cat <<EOF

── 다음 할 일 ──────────────────────────────────────
 1. 공유기에서 80/443 포트를 이 맥의 IP 로 포워딩하고, 공유기에서 이 맥에 IP 고정(DHCP 예약)을 설정하세요.
 2. DNS 에 $DOMAIN 의 A 레코드(@)와 와일드카드(*)를 공인 IP 로 등록하세요.$( [ "$TLS" = internal ] && echo "
    (지금은 내부 인증서(TLS_MODE=internal)입니다. DNS 가 준비되면 docs/OPERATIONS.md «도메인 바꾸기» 로 전환하세요.)" )
 3. 첫 회원 만들기:  limactl shell $VM   → VM 안에서  sudo devmaru-member-add <ID> --email <이메일>
 4. 포털 주소:  https://portal.$DOMAIN
 5. 정전 뒤 자동 시작·FileVault·autorestart 한계: docs/MAC.md 2절. 시작 안내서: docs/SMALL-COMPANY.md
 6. VM 사양을 나중에 바꾸려면(회원 컨테이너가 모두 멈추니 회원이 없는 시간에, 먼저 VM 안에서 sudo devmaru-member-update-all --check 로 작업 중인 회원 확인):
      limactl stop $VM  →  limactl edit $VM --cpus N --memory GiB  →  limactl start $VM
    (정지가 반드시 필요한지·디스크를 줄일 수 있는지는 문서에 없어 확인 못 했습니다. 디스크는 늘리기만 된다고 알려져 있으나 미확인입니다.)
────────────────────────────────────────────────────
EOF
}

fail_report() {   # $1 VM $2 이유 — 로그 끝 40줄(비밀 값은 가린다)
  echo >&2
  echo "실패: $2" >&2
  echo "── VM 안 설치 로그 끝 40줄(password·token·secret 값은 가림) ──" >&2
  lm shell "$1" -- bash -c 'tail -40 ~/devmaru-install.log 2>/dev/null | sed -E "s/((password|passwd|token|secret|api[_-]?key)[A-Za-z_]*[=: ]+)[^ ]+/\1****/Ig"' >&2
  echo "────────────────────────────────────────────" >&2
  echo "원인을 해결한 뒤 같은 명령을 다시 실행하세요(실패한 단계부터 이어서 합니다)." >&2
  echo "전체 로그는 VM 안 /var/log/devmaru-install.log 에 남아 있습니다(지우지 마세요). 확인: limactl shell $1 -- sudo tail -100 /var/log/devmaru-install.log" >&2
}

main "$@"; exit $?
