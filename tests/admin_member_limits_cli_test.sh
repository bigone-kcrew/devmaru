#!/usr/bin/env bash
# T12 회원 자원 한도 CLI(@@PFX@@-member-limits) 시험 — 가짜 root·가짜 docker(호출 기록)만 쓴다. 운영 경로·실제 docker 는 건드리지 않는다.
# 실행: bash kit/tests/admin_member_limits_cli_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$FR/usr/local/sbin/tst-member-limits"; CL="$FR/calls.log"; FK="$FR/fake"; MD="$FR/opt/tst/config/members"
mkdir -p "$FK" "$FR/srv/tst/users/alice" "$FR/srv/tst/users/bob"
printf 'DEV_MEMORY_LIMIT=4g\nDEV_MEMORY_SWAP=4g\nDEV_CPU_LIMIT=2\n' > "$FR/opt/tst/config/dev-container.env"
printf 'MemTotal:       16777216 kB\nMemFree: 1 kB\n' > "$FR/meminfo"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#\"/proc/meminfo\"#\"$FR/meminfo\"#" -e "s#\"/usr/bin/(docker|id|nproc)\"#\"$FR/bin/\1\"#g" \
  -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-member-limits" > "$TOOL"; chmod +x "$TOOL"
LOGL='printf "%s\n" "$(basename "$0") $*" >> @FR@/calls.log'
mk(){ sed "s#@FR@#$FR#g" > "$1"; chmod +x "$1"; }
mk "$FR/bin/id" <<EOF2
#!/bin/bash
$LOGL
[ -e @FR@/fake/noid_\$2 ] && exit 1
echo 1001
EOF2
mk "$FR/bin/nproc" <<EOF2
#!/bin/bash
echo 8
EOF2
# 가짜 docker: 컨테이너 상태는 fake/ctr_<ID> 파일("상태 메모리 swap NanoCpus"), 사용량은 fake/usage, update 는 값을 그 파일에 쓴다(fake/noapply 가 있으면 무시, fake/updfail 이 있으면 실패)
mk "$FR/bin/docker" <<EOF2
#!/bin/bash
$LOGL
f=@FR@/fake/ctr_\${!##dev-}
case "\$1" in
  inspect) [ -f \$f ] && cat \$f || exit 1 ;;
  stats) [ -f @FR@/fake/usage ] && cat @FR@/fake/usage || exit 1 ;;
  update) [ -e @FR@/fake/updfail ] && exit 1; [ -e @FR@/fake/noapply ] && exit 0
    read st m s n < \$f; shift
    while [ \$# -gt 1 ]; do case \$1 in
      --memory) v=\$2; m=\$(( \${v%[mg]} * (\$( [ \${v: -1} = g ] && echo 1073741824 || echo 1048576) ) ));;
      --memory-swap) v=\$2; s=\$(( \${v%[mg]} * (\$( [ \${v: -1} = g ] && echo 1073741824 || echo 1048576) ) ));;
      --cpus) n=\$(python3 -c "print(round(float('\$2')*1e9))");; esac; shift 2; done
    echo "\$st \$m \$s \$n" > \$f ;;
esac
exit 0
EOF2
G=1073741824
ctr(){ echo "$2 $3 $4 $5" > "$FK/ctr_$1"; }      # ctr <ID> 상태 메모리 swap nano
lim(){ : > "$CL"; OUT="$("$TOOL" "$@" 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"; }
nodocker(){ ! grep -q '^docker' "$CL"; }
calls0(){ [ ! -s "$CL" ]; }
upd(){ grep -F "docker update" "$CL"; }
file(){ cat "$MD/alice.limits" 2>/dev/null; }

echo "== set: 실행 중 컨테이너 → docker update"
ctr alice running $((4*G)) $((4*G)) 2000000000; echo "300MiB / 4GiB" > "$FK/usage"
lim set alice --memory 8g --cpus 4
chk "rc 0" [ "$RC" = 0 ]
chk "update 인자: --memory 8g --memory-swap 8g --cpus 4 dev-alice (메모리만 주면 swap 도 같게)" grep -qxF "docker update --memory 8g --memory-swap 8g --cpus 4 dev-alice" "$CL"
chk "순서: inspect → stats → update → inspect" bash -c "grep -n '^docker' '$CL' | cut -d' ' -f2 | tr '\n' ' ' | grep -qE '^inspect stats update inspect '"
chk "파일 내용 = T0.4 형식(KEY=값 줄만) 0644" bash -c "[ \"\$(cat '$MD/alice.limits')\" = \"\$(printf 'DEV_MEMORY_LIMIT=8g\nDEV_MEMORY_SWAP=8g\nDEV_CPU_LIMIT=4')\" ] && [ \"\$(stat -c %a '$MD/alice.limits')\" = 644 ]"
chk "중간 파일이 남지 않는다" bash -c "[ \"\$(ls -A '$MD')\" = alice.limits ]"
chk "member-list 의 limits() 가 같은 파일을 읽는다" python3 - "$R/host/sbin/tst-member-list" "$MD" <<'EOF2'
import sys, re
src = open(sys.argv[1]).read(); ns = {}
exec("import os, re, stat\n" + src[src.index("MEM_RE, CPU_RE"):src.index("STATE_RE")] + src[src.index("LIMIT_KEYS"):src.index("ENV =")] + src[src.index("def read_small"):src.index("def meta")] + src[src.index("def limits"):src.index("PAIR_FILES")], ns)
assert ns["limits"](sys.argv[2], "alice") == {"memory": "8g", "swap": "8g", "cpus": "4"}, ns["limits"](sys.argv[2], "alice")
EOF2
lim set alice --swap 12g
chk "--swap 만: 메모리·CPU 는 파일 값 유지, swap 만 바뀜" bash -c "[ \"\$(cat '$MD/alice.limits')\" = \"\$(printf 'DEV_MEMORY_LIMIT=8g\nDEV_MEMORY_SWAP=12g\nDEV_CPU_LIMIT=4')\" ]"
chk "update 인자에 세 값 모두" grep -qxF "docker update --memory 8g --memory-swap 12g --cpus 4 dev-alice" "$CL"
lim set alice --memory 16g
chk "--memory 가 호스트 총 메모리(16g) 와 같으면 허용, 기존 swap(12g)이 작으니 16g 로 맞춤" bash -c "grep -qx 'DEV_MEMORY_SWAP=16g' '$MD/alice.limits'"
lim set alice --memory 1g
chk "swap 정렬: 줄이면 기존 swap(16g)은 그대로(≥ memory)" bash -c "grep -qx 'DEV_MEMORY_SWAP=16g' '$MD/alice.limits' && grep -qx 'DEV_MEMORY_LIMIT=1g' '$MD/alice.limits'"
lim set alice --memory 2g --swap 1g
chk "--swap 이 --memory 보다 작으면 rc 2, 파일 그대로" bash -c "[ $RC = 2 ] && grep -qx 'DEV_MEMORY_LIMIT=1g' '$MD/alice.limits'"
chk "  docker update 없음" bash -c "! grep -q 'docker update' '$CL'"

echo "== 거부 표: 아무것도 바꾸지 않고 rc 2, docker 호출 0건"
rm -f "$MD/alice.limits"; ctr alice running $((4*G)) $((4*G)) 2000000000
for bad in "--memory 0" "--memory 0g" "--memory 9999999m" "--memory 8G" "--memory 8 g" "--memory 8g;id" '--memory $(id)' "--memory 511m" "--memory 17g" "--memory 08g" "--swap 0g" "--swap 8G" "--swap 100000m" \
           "--cpus 0" "--cpus 0.0" "--cpus -1" "--cpus 1e3" "--cpus 4.555" "--cpus 0.4" "--cpus 9" "--cpus 1000" "--cpus ." "--cpus 4,5" "--cpus 4 --cpus 5" "--memory" "--bogus 1"; do
  # shellcheck disable=SC2086
  lim set alice $bad
  chk "거부: set $bad" bash -c "[ $RC = 2 ] && [ ! -e '$MD/alice.limits' ] && [ -z \"\$(ls -A '$MD')\" ]"
  chk "  docker 호출 0건" nodocker
done
lim set alice
chk "인자 없는 set → rc 2" [ "$RC" = 2 ]
lim set alice --memory 8g --swap 4g
chk "swap < memory → rc 2" [ "$RC" = 2 ]

echo "== ID·회원 검증: 외부 호출 0건"
for id in 'a' 'Alice' 'alice;id' '$(id)' '../x' 'alice bob' '-alice' 'a/b' "$(printf 'a%.0s' {1..40})"; do
  lim set "$id" --memory 8g
  chk "잘못된 ID 거부: ${id:0:20}" bash -c "[ $RC = 2 ]" && chk "  호출 0건" calls0
done
lim get nobody --json
chk "존재하지 않는 회원(홈 폴더 없음) → rc 2, 호출 0건" bash -c "[ $RC = 2 ]" ; chk "  호출 0건" calls0
mkdir -p "$FR/srv/tst/users/carol"; touch "$FK/noid_carol"
lim set carol --memory 8g
chk "홈 폴더만 있고 계정 없음 → rc 2, 파일 없음" bash -c "[ $RC = 2 ] && [ ! -e '$MD/carol.limits' ]"; chk "  docker 호출 없음" nodocker
lim reset
chk "ID 없음 → rc 2" [ "$RC" = 2 ]
lim bogus alice
chk "알 수 없는 서브커맨드 → rc 2" [ "$RC" = 2 ]

echo "== 사용량보다 낮추면 rc 3"
ctr alice running $((4*G)) $((4*G)) 2000000000; echo "3GiB / 4GiB" > "$FK/usage"
lim set alice --memory 2g
chk "사용량 3GiB > 2g → rc 3, 이유 출력" bash -c "[ $RC = 3 ] && grep -q '사용량' <<<'$ERR'"
chk "  파일·docker update 없음" bash -c "[ ! -e '$MD/alice.limits' ] && ! grep -q 'docker update' '$CL'"
lim set alice --memory 2g --allow-below-usage
chk "--allow-below-usage 가 있으면 통과·적용" bash -c "[ $RC = 0 ] && grep -qx 'DEV_MEMORY_LIMIT=2g' '$MD/alice.limits'" ; chk "  update 호출됨" bash -c "grep -qxF 'docker update --memory 2g --memory-swap 2g dev-alice' '$CL' || grep -q 'docker update --memory 2g --memory-swap 2g --cpus 2 dev-alice' '$CL'"
lim set alice --memory 4g
chk "사용량(3GiB) 이상으로 올리면 플래그 없이 통과" [ "$RC" = 0 ]
lim set alice --cpus 1
chk "CPU 만 바꾸는 건 사용량 검사 대상 아님" [ "$RC" = 0 ]
rm -f "$FK/usage"; lim set alice --memory 1g
chk "사용량을 못 읽고 한도를 줄이는 변경(4g→1g)은 rc 3 으로 거부·파일 불변" bash -c "[ $RC = 3 ] && ! grep -q 'DEV_MEMORY_LIMIT=1g' '$MD/alice.limits' 2>/dev/null"
lim set alice --memory 1g --allow-below-usage
chk "  --allow-below-usage 가 있으면 통과" [ "$RC" = 0 ]
ctr alice running $((1*G)) $((1*G)) 2000000000; rm -f "$FK/usage"; lim set alice --memory 2g
chk "사용량을 못 읽어도 한도를 늘리는 변경(1g→2g)은 경고하고 진행" bash -c "[ $RC = 0 ] && grep -q '경고' <<<'$ERR'"

echo "== 적용 확인 불일치 → 파일 롤백"
rm -f "$MD/alice.limits"; ctr alice running $((4*G)) $((4*G)) 2000000000; echo "100MiB / 4GiB" > "$FK/usage"
lim set alice --memory 6g; ok_file="$(file)"
touch "$FK/noapply"; lim set alice --memory 8g --cpus 3
chk "컨테이너 값이 안 바뀌면 rc 1" [ "$RC" = 1 ]
chk "파일이 이전 값으로 되돌아감" [ "$(file)" = "$ok_file" ]
rm -f "$FK/noapply"; rm -f "$MD/alice.limits"; touch "$FK/noapply"; lim set alice --memory 8g
chk "원래 파일이 없었으면 롤백 뒤에도 없다" bash -c "[ $RC = 1 ] && [ ! -e '$MD/alice.limits' ] && [ -z \"\$(ls -A '$MD')\" ]"
rm -f "$FK/noapply"; touch "$FK/updfail"; lim set alice --memory 8g
chk "docker update 실패도 rc 1·롤백" bash -c "[ $RC = 1 ] && [ ! -e '$MD/alice.limits' ]"; rm -f "$FK/updfail"

echo "== 컨테이너 없음·멈춤: 파일만"
rm -f "$FK/ctr_alice" "$MD/alice.limits"
lim set alice --memory 8g --cpus 3
chk "컨테이너 없음: rc 0·파일 변경·docker update 없음·안내" bash -c "[ $RC = 0 ] && grep -qx 'DEV_CPU_LIMIT=3' '$MD/alice.limits' && ! grep -q 'docker update' '$CL' && grep -q '파일만' <<<'$OUT'"
ctr alice exited $((4*G)) $((4*G)) 2000000000; echo "3GiB / 4GiB" > "$FK/usage"
lim set alice --memory 1g
chk "멈춤: 사용량 검사 없이 rc 0·update 없음" bash -c "[ $RC = 0 ] && grep -qx 'DEV_MEMORY_LIMIT=1g' '$MD/alice.limits' && ! grep -q 'docker update\|docker stats' '$CL'"
touch "$MD/alice.suspended"; lim set alice --cpus 2
chk "정지(suspended) 회원도 파일 변경 허용" bash -c "[ $RC = 0 ] && grep -qx 'DEV_CPU_LIMIT=2' '$MD/alice.limits'"; rm -f "$MD/alice.suspended"

echo "== reset"
ctr alice running $((8*G)) $((8*G)) 3000000000; echo "100MiB / 8GiB" > "$FK/usage"; printf 'DEV_MEMORY_LIMIT=8g\nDEV_CPU_LIMIT=3\n' > "$MD/alice.limits"
lim reset alice
chk "reset: rc 0·파일 삭제" bash -c "[ $RC = 0 ] && [ ! -e '$MD/alice.limits' ]"
chk "reset: 전역 기본값으로 update" grep -qxF "docker update --memory 4g --memory-swap 4g --cpus 2 dev-alice" "$CL"
lim reset alice
chk "파일이 없어도 reset 은 성공(멱등)" [ "$RC" = 0 ]
ctr alice running $((8*G)) $((8*G)) 3000000000; printf 'DEV_MEMORY_LIMIT=8g\n' > "$MD/alice.limits"; touch "$FK/noapply"; lim reset alice
chk "reset 적용 불일치 → rc 1, 파일 복원" bash -c "[ $RC = 1 ] && grep -qx 'DEV_MEMORY_LIMIT=8g' '$MD/alice.limits'"; rm -f "$FK/noapply"
rm -f "$FK/noapply"; cp "$FR/opt/tst/config/dev-container.env" "$T/env.bak"; : > "$FR/opt/tst/config/dev-container.env"; lim reset alice
chk "전역 기본값을 못 읽으면 reset 거부(rc 1)·파일 그대로" bash -c "[ $RC = 1 ] && [ -e '$MD/alice.limits' ]"; cp "$T/env.bak" "$FR/opt/tst/config/dev-container.env"; rm -f "$MD/alice.limits"

echo "== get --json"
ctr alice running $((8*G)) $((8*G)) 3500000000; echo "1.5GiB / 8GiB" > "$FK/usage"; printf 'DEV_MEMORY_LIMIT=8g\nDEV_CPU_LIMIT=3.5\n' > "$MD/alice.limits"
lim get alice --json
chk "get: rc 0, 한 줄 JSON, docker 변경 호출 없음" bash -c "[ $RC = 0 ] && [ \$(wc -l <<<'$OUT') = 1 ] && ! grep -q 'docker update' '$CL'"
chk "JSON 스키마·값" python3 - "$OUT" <<'EOF2'
import json, sys
d = json.loads(sys.argv[1]); G = 2**30
assert list(d) == ["id","file","default","effective_file_or_default","container","usage","host"], list(d)
assert d["id"] == "alice" and d["file"] == {"memory":"8g","cpus":"3.5"}
assert d["default"] == {"memory":"4g","swap":"4g","cpus":"2"}
assert d["effective_file_or_default"] == {"memory":"8g","swap":"8g","cpus":"3.5"}   # 메모리만 있으면 swap=메모리(T0.4)
assert d["container"] == {"state":"running","memory_bytes":8*G,"swap_bytes":8*G,"cpus":3.5}
assert d["usage"] == {"memory_bytes": int(1.5*G)}
assert d["host"] == {"memory_bytes":16*G,"cpus":8}
EOF2
rm -f "$MD/alice.limits" "$FK/ctr_alice"; lim get alice --json
chk "파일·컨테이너 없음 → file/container/usage 가 null" python3 - "$OUT" <<'EOF2'
import json, sys
d = json.loads(sys.argv[1]); assert d["file"] is None and d["container"] is None and d["usage"] is None
assert d["effective_file_or_default"] == {"memory":"4g","swap":"4g","cpus":"2"}
EOF2
lim get alice
chk "get(텍스트) rc 0" [ "$RC" = 0 ]
lim get alice --bogus
chk "get 알 수 없는 인자 → rc 2" [ "$RC" = 2 ]

echo "== 과다 할당은 경고만"
ctr alice running $((4*G)) $((4*G)) 2000000000; ctr bob running $((4*G)) $((4*G)) 2000000000; echo "1GiB / 4GiB" > "$FK/usage"
lim set alice --memory 14g --cpus 7
chk "합계(alice 14g + bob 기본 4g > 16g) → 경고, rc 0" bash -c "[ $RC = 0 ] && grep -q '경고.*메모리' <<<'$ERR'"
chk "합계 CPU(7 + 2 > 8) → 경고" bash -c "grep -q '경고.*CPU' <<<'$ERR'"

echo "== 렌더·소스 규칙"
chk "렌더 결과에 @@ 없음·실행 가능·문법 OK" bash -c "[ -x '$R/host/sbin/tst-member-limits' ] && ! grep -q '@@' '$R/host/sbin/tst-member-limits' && python3 -c \"import ast;ast.parse(open('$R/host/sbin/tst-member-limits').read())\""
chk "shell=True·환경변수 시험 훅(os.environ) 없음" bash -c "! grep -qE 'shell=True|os\.environ' '$R/host/sbin/tst-member-limits'"
finish
