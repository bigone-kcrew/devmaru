#!/usr/bin/env bash
# 1.9.5 시험 — install-mac.sh(맥 설치 도우미). 리눅스에서 가짜 uname·sysctl·brew·limactl 등으로 논리만 본다(실제 macOS 시험 아님).
set -uo pipefail
H=$(cd "$(dirname "$0")/.." && pwd); S="$H/install-mac.sh"; P=0; F=0
chk(){ local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "  성공: $n"; P=$((P+1)); else echo "  실패: $n"; F=$((F+1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FK="$T/fk"; HM="$T/home"; mkdir -p "$FK/bin" "$HM"

reset() {   # 가짜 환경 초기화
  rm -rf "$FK" "$HM"; mkdir -p "$FK/bin" "$HM"; : > "$FK/calls"; : > "$FK/vms"
  echo Darwin > "$FK/uname"; echo arm64 > "$FK/arch"; echo 12 > "$FK/ncpu"; echo 51539607552 > "$FK/mem"
  echo Running > "$FK/status"; echo FRESH > "$FK/state"; echo 0 > "$FK/n"
  local c
  cat > "$FK/bin/uname" <<'X'
#!/bin/bash
if [ "${1:-}" = -m ]; then cat "$FK/arch"; else cat "$FK/uname"; fi
X
  cat > "$FK/bin/sysctl" <<'X'
#!/bin/bash
case "$2" in hw.ncpu) cat "$FK/ncpu";; hw.memsize) cat "$FK/mem";; esac
X
  cat > "$FK/bin/xcode-select" <<'X'
#!/bin/bash
echo "xcode-select $*" >> "$FK/calls"; [ ! -f "$FK/no_clt" ]
X
  cat > "$FK/bin/brew" <<'X'
#!/bin/bash
echo "brew $*" >> "$FK/calls"; [ "$*" = "install lima" ] && cp "$FK/limactl.src" "$FK/bin/limactl"; exit 0
X
  for c in sudo curl date; do printf '#!/bin/bash\necho "%s $*" >> "$FK/calls"\n' "$c" > "$FK/bin/$c"; done
  printf '#!/bin/bash\n[ "${1:-}" = /etc/localtime ] && echo /var/db/timezone/zoneinfo/Asia/Seoul || /usr/bin/readlink "$@"\n' > "$FK/bin/readlink"
  printf '#!/bin/bash\nexit 0\n' > "$FK/bin/sleep"
  cat > "$FK/limactl.src" <<'X'
#!/bin/bash
echo "limactl $*" >> "$FK/calls"
case "$1" in
  --version) echo "limactl version 2.3.0";;
  list) if [ "$2" = -q ]; then cat "$FK/vms"; else cat "$FK/status"; fi;;
  start|autostart|edit|stop) ;;
  delete) exit 9;;
  shell)
    shift 3   # shell NAME --
    case "$1 $2" in
      "id -un") echo tester;;
      "bash -s") cat >> "$FK/stdin";;
      "bash -c") case "$3" in
          *RUNNING*) cat "$FK/state";;
          *RC=*) n=$(($(cat "$FK/n")+1)); echo $n > "$FK/n"; f="$FK/poll.$n"; [ -f "$f" ] || f="$FK/poll.last"; cat "$f";;
          *"tail -40"*) echo "LOGTAIL password=hunter2 end";;
        esac;;
      "sudo devmaru-doctor") echo "점검 중..."; echo "결과: 통과 (경고 1)";;
    esac;;
esac
X
  chmod +x "$FK"/bin/* "$FK/limactl.src"; cp "$FK/limactl.src" "$FK/bin/limactl"
  printf 'RC=running\n[3/22] 패키지\nOK=0\n' > "$FK/poll.1"; printf 'RC=running\n[3/22] 패키지\nOK=0\n' > "$FK/poll.2"
  printf 'RC=0\n[4/22] 배포\nOK=1\n' > "$FK/poll.last"
}
run() { # 환경변수는 호출 앞에서 env 로 준다. stdout+stderr 를 $T/out 에, 종료 코드를 RC 에
  env HOME="$HM" FK="$FK" PATH="$FK/bin:/usr/bin:/bin" DEVMARU_MAC_POLL=1 "$@" bash "$S" </dev/null > "$T/out" 2>&1; RC=$?
}
Y="DEVMARU_MAC_YES=1"; D="DEVMARU_DOMAIN=example.org"
calls() { cat "$FK/calls"; }

echo "== (a) 리눅스·Intel 은 거부"
reset; echo Linux > "$FK/uname"; run $Y $D
chk "리눅스는 종료 코드 ≠ 0" test "$RC" != 0
chk "리눅스는 install.sh 안내" grep -q "install.sh" "$T/out"
chk "리눅스는 아무것도 호출하지 않음" bash -c '! grep -q "limactl\|brew" "$1"' _ "$FK/calls"
reset; echo x86_64 > "$FK/arch"; run $Y $D
chk "Intel 은 FORCE 없이 거부" test "$RC" != 0
chk "Intel 은 시험하지 않았다고 말함" grep -q "시험하지 않았습니다" "$T/out"
reset; echo x86_64 > "$FK/arch"; run $Y $D DEVMARU_MAC_FORCE=1
chk "DEVMARU_MAC_FORCE=1 이면 진행" test "$RC" = 0

echo "== (b) brew·CLT 없음은 설치하지 않고 안내"
reset; touch "$FK/no_clt"; run $Y $D
chk "CLT 없음: 종료 ≠ 0 + xcode-select --install 안내" bash -c 'test "$1" != 0 && grep -q "xcode-select --install" "$2"' _ "$RC" "$T/out"
reset; rm "$FK/bin/brew"; run $Y $D
chk "brew 없음: 종료 ≠ 0 + Homebrew 설치 명령 안내" bash -c 'test "$1" != 0 && grep -q "Homebrew/install" "$2"' _ "$RC" "$T/out"
chk "brew 없음: 자동 설치(curl) 안 함" bash -c '! grep -q "^curl" "$1"' _ "$FK/calls"

echo "== (c) limactl 없으면 brew install lima"
reset; rm "$FK/bin/limactl"; run $Y $D
chk "brew install lima 호출" grep -qx "brew install lima" "$FK/calls"
chk "brew 는 그 한 가지만 호출" test "$(grep -c '^brew' "$FK/calls")" = 1
reset; run $Y $D
chk "limactl 이 있으면 brew 호출 없음" bash -c '! grep -q "^brew" "$1"' _ "$FK/calls"
chk "Lima 버전 출력" grep -q "Lima: limactl version 2.3.0" "$T/out"

echo "== (d) yaml"
reset; run $Y $D
Yf="$HM/.devmaru-mac/lima-devmaru.yaml"
chk "yaml 위치 ~/.devmaru-mac/lima-<VM>.yaml" test -s "$Yf"
chk "cpus 6(코어 12/2)" grep -qx "cpus: 6" "$Yf"
chk "memory 24GiB(48GiB 의 절반, 상한 24)" grep -qx 'memory: "24GiB"' "$Yf"
chk "disk 200GiB" grep -qx 'disk: "200GiB"' "$Yf"
chk "vmType vz·aarch64" bash -c 'grep -qx "vmType: vz" "$1" && grep -qx "arch: aarch64" "$1"' _ "$Yf"
chk "images URL" grep -q 'releases/resolute/release/ubuntu-26.04-server-cloudimg-arm64.img' "$Yf"
chk "mounts 비움" grep -qx 'mounts: \[\]' "$Yf"
chk "portForwards 80·443 0.0.0.0" bash -c 'grep -A1 "guestPort: 80$" "$1" | grep -q "hostIP: \"0.0.0.0\"" && grep -A1 "guestPort: 443$" "$1" | grep -q "hostIP: \"0.0.0.0\""' _ "$Yf"
chk "limactl start --name --tty=false <yaml>" grep -qx "limactl start --name=devmaru --tty=false $Yf" "$FK/calls"
chk "autostart enable" grep -qx "limactl autostart enable devmaru" "$FK/calls"
chk "start 출력은 로그 파일로" test -e "$HM/.devmaru-mac/lima-start.log"
reset; echo 17179869184 > "$FK/mem"; echo 4 > "$FK/ncpu"; run $Y $D
chk "작은 맥: 메모리 8GiB·코어 4(최소값)" bash -c 'grep -qx "memory: \"8GiB\"" "$1" && grep -qx "cpus: 4" "$1"' _ "$HM/.devmaru-mac/lima-devmaru.yaml"
reset; run $Y $D DEVMARU_MAC_CPUS=3 DEVMARU_MAC_MEMORY=12 DEVMARU_MAC_DISK=100 DEVMARU_VM=abc
chk "환경변수로 덮어쓰기·VM 이름" bash -c 'f="$1/.devmaru-mac/lima-abc.yaml"; grep -qx "cpus: 3" $f && grep -qx "memory: \"12GiB\"" $f && grep -qx "disk: \"100GiB\"" $f' _ "$HM"

echo "== (e) 같은 이름 VM 은 재생성 안 함 · delete 는 절대 호출 안 함"
reset; echo devmaru > "$FK/vms"; run $Y $D
chk "기존 VM: limactl start 호출 없음(Running)" bash -c '! grep -q "^limactl start" "$1"' _ "$FK/calls"
chk "기존 VM: yaml 새로 안 씀" test ! -e "$HM/.devmaru-mac/lima-devmaru.yaml"
chk "기존 VM: 이어서 설치 안내" grep -q "이미 'devmaru' VM" "$T/out"
reset; echo devmaru > "$FK/vms"; echo Stopped > "$FK/status"; run $Y $D
chk "멈춘 VM: yaml 없이 limactl start devmaru 만" bash -c 'grep -qx "limactl start devmaru" "$1"' _ "$FK/calls"
chk "limactl delete 는 한 번도 호출되지 않음(위 모든 경우)" bash -c '! grep -q "limactl delete\|rm -rf" "$1" && ! grep -qE "limactl delete|rm -rf" "$2"' _ "$FK/calls" "$S"

echo "== (f) TLS internal 이면 --skip-dns"
reset; run $Y $D DEVMARU_TLS=internal
chk "internal: 실행기에 --skip-dns" grep -q -- "--skip-dns" "$FK/stdin"
chk "internal: TLS_MODE=internal" grep -qx "TLS_MODE=internal" "$FK/stdin"
reset; run $Y $D DEVMARU_TLS=acme
chk "acme: --skip-dns 없음" bash -c '! grep -q -- "--skip-dns" "$1"' _ "$FK/stdin"
chk "acme: TLS_MODE=acme" grep -qx "TLS_MODE=acme" "$FK/stdin"
reset; run $Y $D
chk "비대화 기본 TLS 는 internal" grep -qx "TLS_MODE=internal" "$FK/stdin"

echo "== (g) site.env 내용·위험 문자 거부"
reset; run $Y $D DEVMARU_BRAND="내 회사"
chk "MODULES 따옴표" grep -qx 'MODULES="postgres caddy golden portal files kordoc markitdown crawl4ai backup"' "$FK/stdin"
chk "ADMIN_CIDRS 따옴표" grep -qx 'ADMIN_CIDRS="127.0.0.1/32 192.168.5.0/24"' "$FK/stdin"
chk "BRAND 따옴표(공백 포함)" grep -qx 'BRAND="내 회사"' "$FK/stdin"
chk "n8n·admin 모듈 없음" bash -c '! grep "^MODULES" "$1" | grep -qE "n8n|admin"' _ "$FK/stdin"
chk "ADMIN_USER 는 VM 사용자" grep -qx "ADMIN_USER=tester" "$FK/stdin"
chk "TZ 는 맥 시간대" grep -qx "TZ=Asia/Seoul" "$FK/stdin"
chk "ADMIN_EMAIL 기본 admin@도메인" grep -qx "ADMIN_EMAIL=admin@example.org" "$FK/stdin"
chk "ONBOARD_CHANNELS 는 쓰지 않음" bash -c '! grep -q ONBOARD "$1"' _ "$FK/stdin"
chk "설정 파일은 VM 홈(~/devmaru-site.env)" grep -q 'cat > "\$HOME/devmaru-site.env"\|cat > "$HOME/devmaru-site.env"' "$FK/stdin"
chk "nohup 실행(setsid nohup … devmaru-run.sh)" grep -q "setsid nohup" "$FK/stdin"
for bad in 'a"b' "a'b" 'a#b' 'a$b' 'a`b' 'a;b'; do
  reset; run $Y $D DEVMARU_BRAND="$bad"
  chk "BRAND 위험 문자 거부 [$bad]" bash -c 'test "$1" != 0 && grep -q "서비스 이름" "$2" && test ! -s "$3"' _ "$RC" "$T/out" "$FK/stdin"
done
reset; run $Y $D DEVMARU_ADMIN_EMAIL='a"b@example.org'
chk "ADMIN_EMAIL 따옴표 거부" test "$RC" != 0
reset; run $Y $D DEVMARU_ADMIN_EMAIL='a$b@example.org'
chk "ADMIN_EMAIL \$ 거부" test "$RC" != 0
reset; run $Y $D DEVMARU_BRAND="$(printf 'a\nb')"
chk "BRAND 개행 거부" test "$RC" != 0
reset; run $Y DEVMARU_DOMAIN=nodot
chk "도메인 형식 오류 거부" test "$RC" != 0
reset; run $Y DEVMARU_DOMAIN=a_b.example.org
chk "도메인 밑줄 거부(devmaru-install validate 와 같은 규칙)" test "$RC" != 0

echo "== (h) 단계 감시 루프"
reset; run $Y $D
chk "성공: 종료 코드 0" test "$RC" = 0
chk "[3/22] 는 한 번만 출력(두 번 폴링해도)" test "$(grep -c '^  \[3/22\]' "$T/out")" = 1
chk "[4/22] 출력" grep -q '^  \[4/22\]' "$T/out"
chk "마무리: 결과 줄·Ctrl-C 안내" bash -c 'grep -q "결과: 통과" "$1" && grep -q "Ctrl-C" "$1" && grep -q "다시 이 명령을 실행하면 이어서" "$1"' _ "$T/out"
chk "마무리: limactl edit 안내와 확인 못 함 문구" bash -c 'grep -q "limactl edit devmaru --cpus N --memory GiB" "$1" && grep -q "확인 못 했습니다" "$1"' _ "$T/out"
reset; printf 'RC=1\n[5/22] 설정\nOK=0\n' > "$FK/poll.last"; run $Y $D
chk "실패 로그: 종료 코드 ≠ 0" test "$RC" != 0
chk "실패: 로그 끝·재실행 안내·/var/log 보관 안내" bash -c 'grep -q "LOGTAIL" "$1" && grep -q "같은 명령을 다시 실행" "$1" && grep -q "/var/log/devmaru-install.log" "$1"' _ "$T/out"
reset; printf 'RC=0\n[22/22] 검증\nOK=0\n' > "$FK/poll.last"; run $Y $D
chk "rc 0 이어도 «설치 완료» 없으면 실패" test "$RC" != 0
reset; printf 'RC=lost\nOK=0\n' > "$FK/poll.last"; run $Y $D
chk "프로세스 소실은 실패 + resume 안내" bash -c 'test "$1" != 0 && grep -q "resume" "$2"' _ "$RC" "$T/out"
chk "로그 끝 가림 sed 가 password|token|secret 을 포함" grep -q 'password|passwd|token|secret' "$S"
reset; echo DONE > "$FK/state"; run $Y $D
chk "이미 DONE: 설정·실행기 안 씀(stdin 없음)·점검만" bash -c 'test ! -e "$1" && grep -q "결과: 통과" "$2" && grep -q "건너뛰고" "$2"' _ "$FK/stdin" "$T/out"
reset; echo PARTIAL > "$FK/state"; run $Y $D
chk "PARTIAL: resume 모드로 실행기 시작" grep -q "devmaru-run.sh\" resume\|devmaru-run.sh resume" "$FK/stdin"
chk "실행기에 --resume" grep -q -- "--yes --resume" "$FK/stdin"
reset; echo RUNNING > "$FK/state"; run $Y $D
chk "RUNNING: 새로 시작하지 않고 감시만" bash -c 'test ! -e "$1" && grep -q "이미 진행 중" "$2"' _ "$FK/stdin" "$T/out"

echo "== (i) 비대화 모드·필수값"
reset; run $Y
chk "도메인 없으면 명확한 오류" bash -c 'test "$1" != 0 && grep -q "DEVMARU_DOMAIN" "$2"' _ "$RC" "$T/out"
reset; run $Y $D DEVMARU_BRAND=테스트 DEVMARU_ADMIN_EMAIL=boss@example.org DEVMARU_VM=vm2 DEVMARU_MODULES="postgres caddy"
chk "환경변수 BRAND·EMAIL·MODULES·VM 반영" bash -c 'grep -qx "BRAND=\"테스트\"" "$1" && grep -qx "ADMIN_EMAIL=boss@example.org" "$1" && grep -qx "MODULES=\"postgres caddy\"" "$1" && grep -q "start --name=vm2" "$2"' _ "$FK/stdin" "$FK/calls"
# 대화 모드(FIFO 로 터미널 흉내): 도메인·서비스 이름·이메일(Enter)·DNS 준비(y)·VM(Enter)·코어 5·메모리 9·디스크(Enter)·진행 y
reset; mkfifo "$T/tty"; ( printf 'ex.org\n회사\n\ny\n\n5\n9\n\ny\n'; sleep 20 ) > "$T/tty" &
WP=$!; env HOME="$HM" FK="$FK" PATH="$FK/bin:/usr/bin:/bin" DEVMARU_MAC_POLL=1 DEVMARU_MAC_TTY="$T/tty" bash "$S" </dev/null > "$T/out" 2>&1; RC=$?; kill $WP 2>/dev/null; wait $WP 2>/dev/null
chk "대화 모드: 성공" test "$RC" = 0
chk "대화 모드: 답이 반영(도메인·acme·사양)" bash -c 'grep -qx "DOMAIN=ex.org" "$1" && grep -qx "TLS_MODE=acme" "$1" && ! grep -q -- "--skip-dns" "$1" && grep -qx "cpus: 5" "$2" && grep -qx "memory: \"9GiB\"" "$2"' _ "$FK/stdin" "$HM/.devmaru-mac/lima-devmaru.yaml"
chk "대화 모드: 이메일 기본값 admin@도메인" grep -qx "ADMIN_EMAIL=admin@ex.org" "$FK/stdin"
chk "대화 모드: 계획표·확인 질문" grep -q "이대로 진행할까요? (y/N)" "$T/out"

echo "== (j) 맥 쪽 sudo 없음 · 비밀"
reset; run $Y $D
chk "맥에서 sudo 가 호출되지 않음" bash -c '! grep -q "^sudo" "$1"' _ "$FK/calls"
chk "맥에서 curl 호출 없음" bash -c '! grep -q "^curl" "$1"' _ "$FK/calls"

echo "== (k) 문법·bash 3.2 호환 금지 구문"
chk "bash -n" bash -n "$S"
chk "연관 배열·\${v,,}·mapfile 없음" bash -c '! grep -v "^#" "$1" | grep -nE "declare -A|local -A|\$\{[A-Za-z_]+(,,|\^\^)\}|mapfile|readarray"' _ "$S"
if command -v shellcheck >/dev/null; then shellcheck -S warning "$S" > "$T/sc" 2>&1 && echo "  성공: shellcheck" || { echo "  경고(shellcheck, 실패로 세지 않음):"; sed 's/^/    /' "$T/sc" | head -20; }; else echo "  안내: shellcheck 없음 — 건너뜀"; fi

echo "== (l) VM 안에서 실행될 스크립트를 실제로 돌려 본다(가짜 setsid)"
reset; run $Y $D DEVMARU_BRAND="내 회사"
V="$T/vmhome"; mkdir -p "$V"; printf '#!/bin/bash\nexit 0\n' > "$FK/bin/setsid"; chmod +x "$FK/bin/setsid"
chk "VM 쪽 스크립트 bash -n" bash -n "$FK/stdin"
chk "VM 쪽 스크립트 실행 성공" env HOME="$V" PATH="$FK/bin:/usr/bin:/bin" bash "$FK/stdin"
chk "site.env 가 셸로 읽힘(공백 값 유지)" bash -c 'set -e; . "$1/devmaru-site.env"; [ "$BRAND" = "내 회사" ] && [ "$MODULES" = "postgres caddy golden portal files kordoc markitdown crawl4ai backup" ] && [ "$ADMIN_USER" = tester ]' _ "$V"
chk "실행기 bash -n·--skip-dns·DEVMARU_FORCE" bash -c 'bash -n "$1/devmaru-run.sh" && grep -q "DEVMARU_FORCE=1 bash .*--skip-dns" "$1/devmaru-run.sh"' _ "$V"

echo; echo "결과: 성공 $P · 실패 $F"; [ "$F" = 0 ]
