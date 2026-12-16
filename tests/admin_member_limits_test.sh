#!/usr/bin/env bash
# T0.4 회원별 한도 파일 시험 — dev-container-create 가 <ID>.limits 를 source 하지 않고 줄 단위로 파싱·검증해 docker create 인자에 반영한다.
# 잘못된 값(셸 주입 포함)은 무시하고 경고, 전역 기본값을 쓴다.
# 실행: bash kit/tests/admin_member_limits_test.sh   (가짜 root·가짜 docker — 받은 인자를 기록)
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
S="$FR/opt/tst/scripts"; M="$FR/opt/tst/config/members"; DC="$S/tst-dev-container-create"
fakeify host/scripts/tst-dev-container-create "$DC"; fakeify host/scripts/tst-access-lib.sh "$S/tst-access-lib.sh"
# 환경 구성: 필수 변수·파일·디렉터리(전역 기본값: 메모리 4g·swap 4g·CPU 2)
mkdir -p "$FR/opt/tst/api-catalog/data" "$FR/opt/tst/api-catalog/bin" "$FR/opt/tst/member-tools/bin" "$FR/srv/tst/shared" "$FR/srv/tst/users/alice/workspace" "$FR/srv/tst/users/alice/agent-config" "$FR/home/alice/.tst/agent-config"
echo '{}' > "$FR/opt/tst/api-catalog/data/catalog.json"; printf '#!/bin/sh\n' > "$FR/opt/tst/api-catalog/bin/api-catalog-search"
for t in github-connect github-status github-disconnect; do printf '#!/bin/sh\n' > "$FR/opt/tst/member-tools/bin/tst-$t"; done
chmod +x "$FR/opt/tst/api-catalog/bin/api-catalog-search" "$FR"/opt/tst/member-tools/bin/*
: > "$FR/catalog.env"
cat > "$FR/opt/tst/config/dev-container.env" <<EOS
GOLDEN_IMAGE=fake:golden
DEV_NETWORK=net
AI_GROUP=tst
USER_ROOT_BASE=$FR/srv/tst/users
SHARED_PATH=$FR/srv/tst/shared
TERM_DEFAULT=xterm
SECCOMP_PROFILE=/x/seccomp
APPARMOR_PROFILE=tst
CATALOG_ENV_FILE=$FR/catalog.env
DEV_MEMORY_LIMIT=4g
DEV_MEMORY_SWAP=4g
DEV_CPU_LIMIT=2
EOS
run(){  # run <limits 파일 내용(printf 형식)> — 컨테이너를 만들고 docker create 줄과 오류 출력을 남긴다
  rm -rf "$FR/docker.log" "$FR/srv/tst/users/alice/tmp" "$FR/pwned"; rm -f "$M/alice.limits"
  [ -n "${1-}" ] && printf "$1" > "$M/alice.limits"
  bash "$DC" alice >"$T/out" 2>"$T/err"; RC=$?
  CREATE="$(grep '^docker create' "$FR/docker.log" 2>/dev/null)"
}
LW="WARNING: (한도|허용되지 않은 한도)"   # 이 변경이 내는 경고만(다른 기존 경고와 구분)
has(){ grep -qF -- "$1" <<<"$CREATE"; }
nopwn(){ [ ! -e "$FR/pwned" ]; }

echo "== 렌더 결과"
chk "limits 파일을 source 하지 않는다(source/eval 은 전역 설정 한 곳뿐)" bash -c "[ \"\$(grep -cE '^\s*(source|\.|eval) ' '$R/host/scripts/tst-dev-container-create')\" -le 2 ] && ! grep -E 'source.*limits|eval' '$R/host/scripts/tst-dev-container-create' | grep -qv '^#'"

echo "== 기준: 한도 파일 없음 → 전역 기본값"
run ""
chk "컨테이너 생성 성공" [ "$RC" = 0 ]
chk "--memory 4g --memory-swap 4g --cpus 2" bash -c "grep -qF -- '--memory 4g --memory-swap 4g --cpus 2' <<<'$CREATE'"

echo "== 정상 값"
run 'DEV_MEMORY_LIMIT=8g\nDEV_MEMORY_SWAP=10g\nDEV_CPU_LIMIT=3.5\n'
chk "rc 0" [ "$RC" = 0 ]
chk "--memory 8g --memory-swap 10g --cpus 3.5 가 docker create 에 반영" has "--memory 8g --memory-swap 10g --cpus 3.5"
chk "한도 경고 없음" bash -c "! grep -qE '$LW' '$T/err'"
run 'DEV_MEMORY_LIMIT=512m\n# 주석\n\nDEV_CPU_LIMIT=1\n'
chk "주석·빈 줄 허용, 메모리만 바꾸면 swap 도 같은 값(512m)" has "--memory 512m --memory-swap 512m --cpus 1"
run 'DEV_MEMORY_LIMIT=8g\r\nDEV_CPU_LIMIT=4\r\n'
chk "CRLF 줄바꿈 허용" has "--memory 8g --memory-swap 8g --cpus 4"
run 'DEV_CPU_LIMIT=2.5'
chk "마지막 줄에 개행이 없어도 읽는다" has "--cpus 2.5"

echo "== 잘못된 값·주입 시도: 무시 + 경고 + 전역 기본값"
bad(){  # bad <설명> <printf 내용> <경고에 나와야 할 키>
  run "$2"
  chk "$1: 컨테이너 생성은 계속(rc 0)·전역 기본값 유지" bash -c "[ $RC = 0 ] && grep -qF -- '--memory 4g --memory-swap 4g --cpus 2' <<<'$CREATE'"
  chk "$1: 경고가 stderr 에 나옴" bash -c "grep -E '$LW' '$T/err' | grep -q -- '$3'"
  chk "$1: 아무 명령도 실행되지 않음" nopwn
}
bad '메모리 "4g; rm -rf /"' 'DEV_MEMORY_LIMIT=4g; rm -rf /\n' DEV_MEMORY_LIMIT
bad '메모리 명령 치환' 'DEV_MEMORY_LIMIT=$(touch '"$FR"'/pwned)\n' DEV_MEMORY_LIMIT
bad '메모리 백틱' 'DEV_MEMORY_LIMIT=`touch '"$FR"'/pwned`\n' DEV_MEMORY_LIMIT
bad 'CPU 주입' 'DEV_CPU_LIMIT=2;touch '"$FR"'/pwned\n' DEV_CPU_LIMIT
bad '메모리 단위 없음' 'DEV_MEMORY_LIMIT=8\n' DEV_MEMORY_LIMIT
bad '메모리 0g' 'DEV_MEMORY_LIMIT=0g\n' DEV_MEMORY_LIMIT
bad '메모리 6자리' 'DEV_MEMORY_LIMIT=123456g\n' DEV_MEMORY_LIMIT
bad '메모리 대문자 단위' 'DEV_MEMORY_LIMIT=4G\n' DEV_MEMORY_LIMIT
bad 'swap 형식 오류' 'DEV_MEMORY_SWAP=-1\n' DEV_MEMORY_SWAP
bad 'CPU 0(제한 해제 방지)' 'DEV_CPU_LIMIT=0\n' DEV_CPU_LIMIT
bad 'CPU 소수 3자리' 'DEV_CPU_LIMIT=1.123\n' DEV_CPU_LIMIT
bad 'CPU 음수' 'DEV_CPU_LIMIT=-2\n' DEV_CPU_LIMIT
bad '값 앞 공백' 'DEV_MEMORY_LIMIT= 8g\n' DEV_MEMORY_LIMIT
bad '허용되지 않은 키(GOLDEN_IMAGE)' 'GOLDEN_IMAGE=evil:img\n' GOLDEN_IMAGE
bad '허용되지 않은 키(PATH)' 'PATH=/tmp/x\n' PATH
bad '= 없는 줄' 'DEV_CPU_LIMIT\n' 형식
bad '키에 명령 치환' 'X$(touch '"$FR"'/pwned)=1\n' 허용되지
run 'GOLDEN_IMAGE=evil:img\n'; chk "허용 안 된 키가 이미지 이름을 못 바꿈" bash -c "grep -qF 'fake:golden' <<<'$CREATE' && ! grep -qF evil <<<'$CREATE'"
echo "== 일부만 잘못되면 나머지 정상 값은 적용"
run 'DEV_MEMORY_LIMIT=4g; rm -rf /\nDEV_CPU_LIMIT=3\n'
chk "CPU 3 적용·메모리는 전역 4g" has "--memory 4g --memory-swap 4g --cpus 3"
chk "한도 경고 1건(메모리)" [ "$(grep -cE "$LW" "$T/err")" = 1 ]
echo "== 심볼릭 링크 한도 파일은 읽지 않는다"
rm -rf "$FR/docker.log" "$FR/srv/tst/users/alice/tmp"; rm -f "$M/alice.limits"; printf 'DEV_CPU_LIMIT=5\n' > "$T/elsewhere"; ln -s "$T/elsewhere" "$M/alice.limits"
bash "$DC" alice >/dev/null 2>&1; CREATE="$(grep '^docker create' "$FR/docker.log")"
chk "링크는 무시(전역 --cpus 2)" has "--cpus 2"
finish
