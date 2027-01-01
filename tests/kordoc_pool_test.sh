#!/usr/bin/env bash
# Kordoc 풀(선택 모듈 kordoc-pool) 시험 — 컨트롤러 단위(가짜 환경)·렌더 결과·설치기 GPU 확인·설치 단계/도구 문법, 그리고 docker 와 이미지가 있을 때만 LB 라우팅(실제 haproxy.cfg + 가짜 백엔드).
# 실행: bash kit/tests/kordoc_pool_test.sh   (운영 경로·실제 풀 컨테이너를 건드리지 않는다)
# VM 에서만 확인되는 것: 실제 풀 컨테이너 기동·GPU OCR·kordoc 판이 바뀐 뒤의 풀 교체·netiso 허용 목록 적용.
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"
CTL="$T/r/host/sbin/tst-kordoc-pool"; SETUP="$T/r/host/sbin/tst-kordoc-pool-setup"; CD="$T/r/compose/kordoc-pool"
echo "== 컨트롤러 단위(판단·가드·교대·최소 개수)"
o=$(POOL_CTL="$CTL" python3 -I "$H/kit/tests/kordoc_pool_cases.py" 2>&1); rc=$?; echo "$o" | tail -3
chk "kordoc_pool_cases.py 전부 통과" bash -c "[ $rc = 0 ]"
echo "== 렌더 결과"
chk "미해결 토큰 없음(컨트롤러·도구·유닛·compose 조각)" bash -c "! grep -rE '@@[A-Z_0-9]+@@' '$CTL' '$SETUP' '$T/r/host/systemd/tst-kordoc-pool.service' '$CD'"
chk "컨트롤러·설치 도구는 실행 가능" bash -c "[ -x '$CTL' ] && [ -x '$SETUP' ]"
chk "컨트롤러·설치 도구·66 단계 문법" bash -c "python3 -I -c \"import ast,sys; ast.parse(open('$CTL').read())\" && bash -n '$SETUP' && bash -n '$H/kit/stages/66-kordoc-pool.sh'"
BAD='a''lio|ai-''club|do''ob'   # 개발 서버 고유 이름(소스에 글자 그대로 두지 않으려고 쪼갠다)
chk "개발 서버 고유 이름이 없다" bash -c "! grep -rliE '$BAD' '$CTL' '$SETUP' '$CD' '$H/kit/stages/66-kordoc-pool.sh'"
chk "기본값: 쉬는 분·임베딩 창은 비어 있다(시간 규칙을 강요하지 않음)" bash -c "grep -q '\"quiet_minutes\": \[\]' '$CTL' && grep -q '\"embed_windows\": \[\]' '$CTL'"
chk "컨트롤러가 kit 경로(/run/tst-maintenance.lock·/etc/tst/kordoc-pool.json)를 쓴다" bash -c "grep -q '/run/tst-maintenance.lock' '$CTL' && grep -q '/etc/tst/kordoc-pool.json' '$CTL'"
chk "compose: 풀 컨테이너 6 + LB(health.lua 마운트·health 응답기 컨테이너 없음), LB 고정 IP·이미지 변수" bash -c "[ \$(grep -c 'container_name: kordoc-[gh][123]' '$CD/compose.yml') = 6 ] && grep -q 'container_name: kordoc-lb' '$CD/compose.yml' && grep -q 'ipv4_address: \${LB_IP' '$CD/compose.yml' && grep -q 'image: \${POOL_IMAGE}' '$CD/compose.yml' && grep -q 'health.lua:/usr/local/etc/haproxy/health.lua' '$CD/compose.yml' && ! grep -q 'container_name: kordoc-health' '$CD/compose.yml' && [ \$(grep -c 'KORDOC_POOL: \"heavy\"' '$CD/compose.yml') = 3 ] && grep -q 'KORDOC_RETRY_BASE: \"http://kordoc-lb:3400\"' '$CD/compose.yml'"
chk "compose.gpu.yml: 풀 컨테이너 6개 모두 gpu 확장" bash -c "[ \$(grep -c '^  kordoc-[gh][123]: \*gpu' '$CD/compose.gpu.yml') = 6 ]"
chk "haproxy.cfg: 헤더·쿼리·크기 5MB·회원 우선순위(등급)·/health(Lua) 규칙" bash -c "grep -q 'req.hdr(x-kordoc-ocr)' '$CD/haproxy.cfg' && grep -q 'gt 5242880' '$CD/haproxy.cfg' && grep -q 'req.hdr(x-kordoc-source)' '$CD/haproxy.cfg' && grep -q 'set-priority-class int(0) if is_member' '$CD/haproxy.cfg' && grep -q 'use-service lua.kordoc_health if is_health' '$CD/haproxy.cfg' && ! grep -q 'be_health' '$CD/haproxy.cfg' && [ -s '$CD/health.lua' ]"
chk "modules.list: kordoc-pool 은 host·선택(꺼짐)·kordoc 의존" grep -q '^kordoc-pool|host|||0|0|kordoc|' "$H/kit/config/modules.list"
chk "관리형 MCP: 풀 표식 헤더·OCR 동시 제한·3600초 기본 타임아웃" bash -c "grep -q 'X-Kordoc-Ocr' '$T/r/managed-mcp/kordoc/server.mjs' && grep -q 'KORDOC_OCR_CONCURRENCY' '$T/r/managed-mcp/kordoc/server.mjs' && grep -q '|| 3600' '$T/r/managed-mcp/kordoc/server.mjs'"
chk "관리형 MCP 기본 호출처는 단일 kordoc(풀은 setup 이 바꿈)" bash -c "grep -q '\"http://kordoc:3400\"' '$T/r/managed-mcp/kordoc/server.mjs'"
if command -v node >/dev/null 2>&1; then chk "관리형 MCP node --check" node --check "$T/r/managed-mcp/kordoc/server.mjs"; else echo "  (건너뜀: node 없음 — MCP 문법)"; fi
echo "== 설치기: GPU 확인(finalize)"
cat > "$T/fin.py" <<'PY'
import importlib.machinery, importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_loader("inst", importlib.machinery.SourceFileLoader("inst", os.environ["INST"])); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
base = {"PFX": "tst", "BRAND": "Tst", "DOMAIN": "example.org", "ADMIN_USER": "root", "ADMIN_EMAIL": "a@example.org", "ADMIN_CIDRS": "10.0.0.0/8", "TZ": "Asia/Seoul", "SSH_PORT": "22", "MODULES": "postgres caddy golden portal kordoc-pool", "WORKSPACE_OTHERS": "none", "SHARED_DEFAULT": "rw", "MAIL_MODE": "none", "ONBOARD_CHANNELS": "screen"}
def run(extra, gpu, answer=None, interactive=False):
    m.detect_gpu = lambda: gpu
    asked = []; m.ask = lambda p, d: (asked.append(p) if 'GPU' in p else None, answer or d)[1]
    v = m.finalize({**base, **extra}, skip_golden=True, interactive=interactive); return v, asked
fail = 0
def ok(c, msg):
    global fail; print(("  성공: " if c else "  실패: ") + msg); fail |= (not c)
v, a = run({}, "NVIDIA RTX 3050, 6144 MiB"); ok(v["KORDOC_POOL_GPU"] == "0" and not a, "GPU 감지·비대화형·값 없음 → 묻지 않고 0")
v, a = run({}, "NVIDIA RTX 3050, 6144 MiB", "y", True); ok(v["KORDOC_POOL_GPU"] == "1" and len(a) == 1 and "RTX 3050" in a[0], "GPU 감지·대화형 y → 확인 질문 1번 후 1")
v, a = run({}, "NVIDIA RTX 3050, 6144 MiB", None, True); ok(v["KORDOC_POOL_GPU"] == "0", "GPU 감지·대화형 Enter(기본 n) → 0")
v, a = run({}, "", "y", True); ok(v["KORDOC_POOL_GPU"] == "0" and not a, "GPU 없음 → 묻지 않고 0")
v, a = run({"KORDOC_POOL_GPU": "1"}, "NVIDIA X", None, True); ok(v["KORDOC_POOL_GPU"] == "1" and not a, "값을 이미 준 경우(설정 파일·웹) → 다시 묻지 않음")
try: run({"KORDOC_POOL_GPU": "yes"}, ""); ok(False, "잘못된 값 거부")
except m.PlanError: ok(True, "KORDOC_POOL_GPU=yes 는 거부")
v, a = run({"MODULES": "postgres caddy golden portal kordoc-pool"}, ""); ok("kordoc" in v["MODULES"].split(), "kordoc-pool 을 고르면 kordoc 이 같이 켜짐")
v, a = run({"MODULES": "postgres caddy golden portal kordoc"}, "NVIDIA X", "y", True); ok("KORDOC_POOL_GPU" not in v and not a, "풀을 안 고르면 GPU 키를 만들지도 묻지도 않음")
sys.exit(fail)
PY
o=$(INST="$H/kit/bin/devmaru-install" python3 -I "$T/fin.py" 2>&1); rc=$?; echo "$o"
chk "finalize GPU 시험 전부 통과" bash -c "[ $rc = 0 ]"
echo "== LB 라우팅(docker·이미지가 있을 때만)"
if docker version >/dev/null 2>&1 && docker image inspect haproxy:3.0.35-alpine nginx:1.31.6-alpine curlimages/curl:8.10.1 >/dev/null 2>&1; then
  HCFG="$CD/haproxy.cfg"; HLUA="$CD/health.lua"
  o=$(HCFG="$HCFG" HLUA="$HLUA" bash "$H/kit/tests/kordoc_pool_lb.sh" 2>&1); rc=$?; echo "$o" | tail -16
  chk "LB 라우팅 전부 통과(헤더>쿼리>크기, 회원 표식, /health 응답기)" bash -c "[ $rc = 0 ]"
else echo "  (건너뜀: docker 또는 haproxy:3.0.35-alpine·nginx:1.31.6-alpine·curlimages/curl 이미지가 없음 — 서버·VM 에서 확인)"; fi
finish
