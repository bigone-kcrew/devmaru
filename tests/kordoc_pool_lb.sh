#!/usr/bin/env bash
# LB 라우팅 시험 도구(kordoc_pool_test.sh 가 docker·이미지가 있을 때 부른다 — 단독 시험 아님). 운영과 격리된 임시 네트워크·가짜 백엔드에서 실제 haproxy.cfg 를 돌린다.
#   HCFG=<렌더된 haproxy.cfg> bash kit/tests/kordoc_pool_lb.sh   → 경로별로 어느 풀이 받았는지 표시하고 전부 맞으면 종료 코드 0
set -u
N=kpooltest-$$; fail=0; W=$(mktemp -d /dev/shm/lbt.XXXX)
cleanup(){ docker rm -f $N-g1 $N-h1 $N-lb >/dev/null 2>&1; docker network rm $N >/dev/null 2>&1; rm -rf "$W"; }; trap cleanup EXIT
docker network create $N >/dev/null || exit 1; chmod 755 "$W"
cat > $W/stub.conf <<'EOS'
server { listen 3400; location / { add_header X-Backend $hostname always; return 200 "ok\n"; } }
EOS
# 실제 설정의 서버 이름(kordoc-g1·kordoc-h1)을 쓰기 위해 별칭을 준다(이 시험 네트워크 안에서만)
mkstub(){ docker run -d --name $N-$1 --hostname $2 --network $N --network-alias $3 -v $W/stub.conf:/etc/nginx/conf.d/default.conf:ro nginx:1.31.6-alpine >/dev/null; }
mkstub g1 g1 kordoc-g1; mkstub h1 h1 kordoc-h1
mkdir -p $W/h; printf '{"ok":true,"status":"ok","service":"kordoc","ts":%s,"lb":true}' "$(date +%s)" > $W/h/health.json; chmod -R a+rX $W
docker run -d --name $N-lb --network $N -v $HCFG:/usr/local/etc/haproxy/haproxy.cfg:ro -v $HLUA:/usr/local/etc/haproxy/health.lua:ro -v $W/h:/health:ro haproxy:3.0.35-alpine >/dev/null
for i in $(seq 1 30); do docker exec $N-lb wget -qO- http://127.0.0.1:8404/stats\;csv 2>/dev/null | grep -E "^be_(general|heavy),(g1|h1)," | grep -c "UP" | grep -q 2 && break; sleep 1; done
head -c 6291456 /dev/urandom > $W/big.bin; head -c 1000 /dev/urandom > $W/small.bin
call(){ # 설명 기대백엔드 -- curl 인자…
  local what=$1 want=$2; shift 3
  local out got; out=$(docker run --rm --network $N -v $W:/w:ro curlimages/curl:8.10.1 -s -m 20 -D - -o /dev/null "$@" 2>&1 | tr -d '\r')
  got=$(printf '%s\n' "$out" | awk -F': ' 'tolower($1)=="x-backend"{print $2}')
  [ -n "${DEBUG:-}" ] && printf '%s\n' "$out" | head -5 >&2
  if [ "$got" = "$want" ]; then printf 'ok   %-46s → %s\n' "$what" "$got"; else printf 'FAIL %-46s → %s (기대 %s)\n' "$what" "${got:-없음}" "$want"; fail=1; fi
}
U=http://$N-lb:3400/v1/parse
call "표식 없음·작은 파일"                   g1 -- -X POST --data-binary @/w/small.bin $U
call "헤더 true·작은 파일"                   h1 -- -X POST -H "X-Kordoc-Ocr: true" --data-binary @/w/small.bin $U
call "헤더 force·큰 파일(6MB)"               h1 -- -X POST -H "X-Kordoc-Ocr: force" --data-binary @/w/big.bin $U
call "헤더 false·큰 파일(텍스트층 큰 PDF)"   g1 -- -X POST -H "X-Kordoc-Ocr: false" --data-binary @/w/big.bin $U
call "헤더 대소문자(TRUE)"                    h1 -- -X POST -H "x-kordoc-ocr: TRUE" --data-binary @/w/small.bin $U
call "쿼리 ?ocr=force·작은 파일"             h1 -- -X POST --data-binary @/w/small.bin "$U?ocr=force"
call "쿼리 ?ocr=false·큰 파일"               g1 -- -X POST --data-binary @/w/big.bin "$U?ocr=false"
call "표식 없음·큰 파일(안전 규칙)"          h1 -- -X POST --data-binary @/w/big.bin $U
call "헤더가 쿼리보다 우선(false+쿼리 true)" g1 -- -X POST -H "X-Kordoc-Ocr: false" --data-binary @/w/small.bin "$U?ocr=true"
call "알 수 없는 헤더 값·큰 파일(크기 규칙)" h1 -- -X POST -H "X-Kordoc-Ocr: auto" --data-binary @/w/big.bin $U
call "알 수 없는 헤더 값·작은 파일"          g1 -- -X POST -H "X-Kordoc-Ocr: auto" --data-binary @/w/small.bin $U
call "회원 표식+헤더 true"                    h1 -- -X POST -H "X-Kordoc-Source: member" -H "X-Kordoc-Ocr: true" --data-binary @/w/small.bin $U
hc(){ docker run --rm --network $N curlimages/curl:8.10.1 -s -m 10 -o /dev/null -w '%{http_code}' "$@" 2>/dev/null; }
code=$(hc http://$N-lb:3400/health); if [ "$code" = 200 ]; then echo "ok   /health 신선한 health.json                    → 200"; else echo "FAIL /health 신선한 health.json                    → $code (기대 200)"; fail=1; fi
printf '{"ok":true,"status":"ok","ts":%s}' "$(( $(date +%s) - 120 ))" > $W/h/health.json; code=$(hc http://$N-lb:3400/v1/health); if [ "$code" = 503 ]; then echo "ok   /v1/health 오래된 health.json(컨트롤러 정지) → 503"; else echo "FAIL /v1/health 오래된 health.json → $code (기대 503)"; fail=1; fi
rm -f $W/h/health.json; code=$(hc http://$N-lb:3400/health); if [ "$code" = 503 ]; then echo "ok   /health 파일 없음                              → 503"; else echo "FAIL /health 파일 없음 → $code (기대 503)"; fail=1; fi
[ $fail = 0 ] && echo "== LB 라우팅 전부 통과" || echo "== 실패 있음"; exit $fail
