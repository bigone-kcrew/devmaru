# 웹 관리 선행 수정(T0.x) 시험 공용 틀 — 각 admin_*_test.sh 가 source 한다(단독 시험이 아니다).
# 운영 경로를 건드리지 않는다: 렌더된 도구의 /opt·/srv·/run·/etc/<접두어> 경로를 임시 «가짜 root» 아래로 바꿔 돌리고, docker 등은 호출을 기록하는 스텁이다.
H="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; PASS=0; FAIL=0
T="$(realpath "$(mktemp -d)")"; trap 'rm -rf "$T"' EXIT
ok(){ PASS=$((PASS+1)); echo "  성공: $*"; }
ng(){ FAIL=$((FAIL+1)); echo "  실패: $*"; }
chk(){ local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; fi }
finish(){ echo "통과 $PASS · 실패 $FAIL"; [ "$FAIL" = 0 ]; }

# build_render <출력 폴더> [render.py 추가 인자...] — kit/tree 복사 → render(접두어 tst)
build_render(){
  local out="$1"; shift
  [ -d "$T/tree" ] || cp -a "$H/kit/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
  python3 -I "$H/kit/tests/render.py" "$T/tree" "$out" --pfx tst --domain example.org "$@" >/dev/null || { echo "실패: 렌더링"; exit 1; }
}

# new_root <렌더 폴더> <가짜 root 폴더> — 가짜 root 와 호출 기록 스텁을 만든다. 이후 FR·R 변수를 쓴다.
new_root(){
  R="$1"; FR="$2"; rm -rf "$FR"
  mkdir -p "$FR/bin" "$FR/opt/tst/scripts" "$FR/opt/tst/config/members" "$FR/opt/tst/config/agent-defaults" "$FR/srv/tst/users" "$FR/srv/tst/logs" "$FR/usr/local/sbin" "$FR/etc/tst" "$FR/home" "$FR/run"
  echo 1 > "$FR/opt/tst/config/agent-defaults/VERSION"
  stub(){ printf '#!/bin/bash\n%s\n' "$2" > "$FR/bin/$1"; chmod +x "$FR/bin/$1"; }
  stub chown ':'
  stub getent '[ "$1" = group ] && echo "$2:x:1001:" || exit 2'
  stub id 'case "${1:-}" in -u|-g) echo 1001;; *) exit 0;; esac'
  stub systemd-run 'echo "systemd-run $*" >> "$FR_LOG"'
  stub install 'd=0; a=(); while [ $# -gt 0 ]; do case $1 in -d) d=1;; -o|-g|-m) shift;; *) a+=("$1");; esac; shift; done
if [ $d = 1 ]; then for p in "${a[@]}"; do case $p in "$FR"/*) mkdir -p "$p";; esac; done; fi'
  # setpriv·runuser·su: 웹 관리 도우미(systemd 유닛)에는 CAP_SETUID 가 없어 «호스트에서 uid 를 바꾸는 명령» 은 실패한다(A7). 가짜도 똑같이 실패시키고 흔적을 남긴다 — 도우미가 부르는 도구가 쓰면 시험이 깨진다
  # (docker exec <컨테이너> setpriv 는 docker 대역이 삼키므로 여기까지 오지 않는다)
  for c in setpriv runuser su; do stub $c 'echo "$0 $*" >> "$FR/uidswitch.log"; echo "$0: setresuid failed: Operation not permitted (CAP_SETUID 없음 시뮬레이션)" >&2; exit 1'; done
  # 호출을 FR/docker.log 에 한 줄씩 남기는 가짜 docker. 컨테이너 목록·상태는 환경변수로 조절한다.
  stub docker 'echo "docker $*" >> "$FR/docker.log"
case "$1" in
  info) ;;
  image) [[ "$*" == *--format* ]] && echo sha256:NEW ;;
  container) n="${@: -1}"; [[ " ${FAKE_CONTAINERS:-} " == *" ${n#dev-} "* ]] || exit 1 ;;
  inspect) n="$2"
    case "$*" in
      *State.Running*) echo true ;;
      *State.Status*) if [[ "$n" == dev-bob && -z "${FAKE_BOB_RUNNING:-}" ]]; then echo exited; else echo running; fi ;;
      *Config.Image*) echo fake:old ;;
      *.Image*) if [ -e "$FR/recreated/$n" ]; then echo sha256:NEW; else echo sha256:OLD; fi ;;
    esac ;;
  exec) case "$*" in
      *"pair --relay"*) echo "{\"relayEnabled\":true,\"url\":\"paseo://pair?x=1\"}" ;;
      *"daemon status"*) echo "local daemon: running"; echo "connected daemon: reachable" ;;
      *tmux*) if [[ "$2" == dev-bob && -n "${FAKE_BOB_TMUX:-}" ]]; then echo "0: 1 windows"; else exit 1; fi ;;
    esac ;;
  create) mkdir -p "$FR/recreated"; n=""; while [ $# -gt 0 ]; do [ "$1" = --name ] && n="$2"; shift; done; [ -n "$n" ] && touch "$FR/recreated/$n" ;;
  ps) ;;
esac
exit 0'
  export FR PATH="$FR/bin:$PATH" FR_LOG="$FR/calls.log"
}

# fakeify <렌더된 상대경로> <가짜 root 안의 대상 경로> — 운영 경로·root 확인·홈 경로를 가짜 root 용으로 바꿔 복사한다
fakeify(){
  mkdir -p "$(dirname "$2")"
  sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" \
    -e 's/\[\[ \$EUID -ne 0 \]\]/[[ 0 -ne 0 ]]/' -e "s#^USER_HOME=\"/home/#USER_HOME=\"$FR/home/#" "$R/$1" > "$2"
  chmod +x "$2"
}
