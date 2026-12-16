#!/usr/bin/env bash
# 1.12.0 «검증된 latest 채널» 1단계 시험 — 렌더된 실제 <접두어>-versions 와 service-update·golden-update-all 의 lock 연결을 가짜 root·가짜 docker 로 돌린다.
#  A. 매니페스트 스키마(고정 입력 fixtures/versions.good.json 통과·필드별 위반 거부·만료 필드)  B. 채널 판정(stable 기본·latest 캐시 fresh/soft/hard·잘못된 값)
#  C. lock 기록·읽기(원자적 기록·history·실패 기록은 lock 불변·쓰기 불가여도 종료 코드 0)  D. fetch 조용한 실패(미설정·http·연결 불가·sha·서명·되감기·크기)
#  E. service-update 연결(plan 출력 불변·lock 있으면 한 줄 추가·apply 성공 기록)  F. golden-update-all --status 연결
# 실제 네트워크 조회·서버 적용은 하지 않는다. 실행: bash kit/tests/versions_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
TOOL="$T/r/host/sbin/tst-versions"; FX="$H/kit/tests/fixtures/versions.good.json"
export TST_VERSIONS_SITE="$T/site.env" TST_VERSIONS_DIR="$T/vd" TST_VERSIONS_KIT="$T/kitdir"
mkdir -p "$T/kitdir"; echo 1.12.0 > "$T/kitdir/VERSION"
V(){ python3 -I "$TOOL" "$@"; }
echo "== A. 스키마"
chk "고정 입력 versions.good.json 통과" bash -c "python3 -I '$TOOL' validate '$FX' --kit-version 1.12.0"
mut(){ python3 - "$FX" "$T/m.json" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); exec(sys.argv[3]); json.dump(d, open(sys.argv[2], "w"))
PY
}
bad(){ mut "$2"; chk "거부: $1" bash -c "! python3 -I '$TOOL' validate '$T/m.json' >/dev/null"; }
bad "schema 값이 다르다" 'd["schema"]="x/9"'
bad "status 없음" 'del d["status"]'
bad "status 값 이상" 'd["status"]="dead"'
bad "soft_expire_days 없음" 'del d["soft_expire_days"]'
bad "soft >= hard" 'd["soft_expire_days"]=120'
bad "hard 가 문자열" 'd["hard_expire_days"]="120"'
bad "generated_at 형식" 'd["generated_at"]="2026-12-14"'
bad "kit_min 형식" 'd["kit_min"]="1.12"'
bad "components 비어 있음" 'd["components"]=[]'
bad "id 중복" 'd["components"][1]["id"]=d["components"][0]["id"]'
bad "kind 이상" 'd["components"][0]["kind"]="magic"'
bad "digest 형식" 'd["components"][0]["resolved"]["digest"]="sha256:zz"'
bad "resolved_at 형식" 'd["components"][0]["resolved"]["resolved_at"]="어제"'
bad "tested.result 이상" 'd["components"][0]["tested"]["result"]="maybe"'
bad "apply.tool 이상" 'd["components"][0]["apply"]={"tool":"rm"}'
mut 'd["kit_min"]="1.13.0"'; chk "거부: kit_min 이 킷 버전보다 높다" bash -c "! python3 -I '$TOOL' validate '$T/m.json' --kit-version 1.12.0 >/dev/null"
chk "거부: JSON 이 아니다" bash -c "echo '{{' > '$T/m.json'; ! python3 -I '$TOOL' validate '$T/m.json' >/dev/null"
chk "허용: apply 가 없는 항목(host-apt 등)" bash -c "python3 - '$FX' '$T/m.json' <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d['components'][0].pop('apply', None); json.dump(d, open(sys.argv[2], 'w'))
PY
python3 -I '$TOOL' validate '$T/m.json'"

echo "== B. 채널 판정(네트워크 없음)"
st(){ V status --json --now "${1:-2026-12-14T00:00:00Z}"; }
jf(){ python3 -c "import json,sys;print(json.load(sys.stdin)['$1'])"; }; export -f jf
rm -f "$TST_VERSIONS_SITE"; chk "site.env 없음 → 설정 stable·적용 stable" bash -c "[ \"\$(python3 -I '$TOOL' status --json | python3 -c \"import json,sys;d=json.load(sys.stdin);print(d['configured'],d['effective'])\")\" = 'stable stable' ]"
echo "UPDATE_CHANNEL=bogus" > "$TST_VERSIONS_SITE"; o=$(st); chk "알 수 없는 값 → stable·알림" bash -c "[ \"\$(echo '$o' | jf effective)\" = stable ] && echo '$o' | grep -q bogus"
echo "UPDATE_CHANNEL=latest" > "$TST_VERSIONS_SITE"; o=$(st); chk "latest 인데 캐시 없음 → stable 로 간주(state none)" bash -c "[ \"\$(echo '$o' | jf effective)\" = stable ] && [ \"\$(echo '$o' | jf state)\" = none ]"
mkdir -p "$TST_VERSIONS_DIR"; cp "$FX" "$TST_VERSIONS_DIR/channel-cache.json"   # generated_at 2026-12-14
o=$(st 2026-12-20T00:00:00Z); chk "신선(6일) → latest 적용" bash -c "[ \"\$(echo '$o' | jf effective)\" = latest ] && [ \"\$(echo '$o' | jf state)\" = fresh ]"
o=$(st 2027-02-10T00:00:00Z); chk "soft 초과(58일) → 경고하지만 latest 유지" bash -c "[ \"\$(echo '$o' | jf effective)\" = latest ] && [ \"\$(echo '$o' | jf state)\" = soft ] && echo '$o' | grep -q 갱신되지"
o=$(st 2027-05-01T00:00:00Z); chk "hard 초과(138일) → stable 로 간주" bash -c "[ \"\$(echo '$o' | jf effective)\" = stable ] && [ \"\$(echo '$o' | jf state)\" = hard ]"
python3 - "$FX" "$TST_VERSIONS_DIR/channel-cache.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["status"] = "archived"; json.dump(d, open(sys.argv[2], "w"))
PY
o=$(st 2026-12-20T00:00:00Z); chk "archived 는 알림에 표시" bash -c "echo '$o' | grep -q archived"
echo "{}" > "$TST_VERSIONS_DIR/channel-cache.json"; o=$(st); chk "깨진 캐시 → stable" bash -c "[ \"\$(echo '$o' | jf effective)\" = stable ]"
echo "UPDATE_CHANNEL=stable" > "$TST_VERSIONS_SITE"; cp "$FX" "$TST_VERSIONS_DIR/channel-cache.json"; o=$(st 2026-12-20T00:00:00Z)
chk "stable 설정이면 캐시가 있어도 stable" bash -c "[ \"\$(echo '$o' | jf effective)\" = stable ]"

echo "== C. lock"
rm -rf "$TST_VERSIONS_DIR"
chk "lock 없음: show 는 안내·get 은 아무것도 안 냄" bash -c "python3 -I '$TOOL' lock show | grep -q '기록 없음' && [ -z \"\$(python3 -I '$TOOL' lock get n8n)\" ]"
V lock record n8n n8nio/n8n:2.47.5 --tool service-update --group n8n; rc=$?
chk "record 성공: rc 0·lock.json 0644·last-run.json" bash -c "[ $rc = 0 ] && [ \"\$(stat -c %a '$TST_VERSIONS_DIR/lock.json')\" = 644 ] && grep -q n8nio '$TST_VERSIONS_DIR/lock.json' && grep -q '\"result\": \"ok\"' '$TST_VERSIONS_DIR/last-run.json'"
chk "get: ref·시각·도구 한 줄" bash -c "python3 -I '$TOOL' lock get n8n | grep -qE '^n8nio/n8n:2.47.5 20[0-9-]+T[0-9:]+Z service-update$'"
chk "첫 기록에는 history 없음" bash -c "[ ! -d '$TST_VERSIONS_DIR/history' ] || [ -z \"\$(ls '$TST_VERSIONS_DIR/history')\" ]"
sleep 1; V lock record n8n n8nio/n8n:2.47.9 --tool service-update --group n8n; V lock record golden.image tst-dev:0.6.7 --tool golden-update-all --group golden
chk "두 번째 기록: 값 갱신·history 에 이전 lock 보존·다른 구성요소 유지" bash -c "python3 -I '$TOOL' lock get n8n | grep -q 2.47.9 && python3 -I '$TOOL' lock get golden.image | grep -q 0.6.7 && grep -l 2.47.5 '$TST_VERSIONS_DIR'/history/*.json >/dev/null"
V lock record n8n "" --tool service-update --group n8n --result fail
chk "실패 기록: lock 의 ref 는 그대로·last-run 만 fail" bash -c "python3 -I '$TOOL' lock get n8n | grep -q 2.47.9 && grep -q '\"result\": \"fail\"' '$TST_VERSIONS_DIR/last-run.json'"
chk "lock.json 은 읽을 수 있는 JSON·schema·channel(stable)" python3 -I -c "
import json; d=json.load(open('$TST_VERSIONS_DIR/lock.json')); assert d['schema']=='devmaru-lock/1' and d['channel']=='stable' and d['kit_version']=='1.12.0', d"
chk "쓰기 불가 경로여도 rc 0(호출한 업데이트를 막지 않는다)" bash -c "TST_VERSIONS_DIR=/proc/nope python3 -I '$TOOL' lock record x y --tool t 2>/dev/null; [ \$? = 0 ]"
chk "history 는 20개까지만" bash -c "for i in \$(seq 1 25); do touch \"$TST_VERSIONS_DIR/history/2020010\$(printf %02d \$i).json\"; done; python3 -I '$TOOL' lock record n8n a:b --tool t; [ \$(ls '$TST_VERSIONS_DIR/history' | wc -l) -le 20 ]"

echo "== D. fetch 조용한 실패"
cat > "$T/ft.py" <<'PY'
import importlib.machinery, importlib.util, json, os, subprocess, sys, tempfile, time
tool, fx, td = sys.argv[1:4]
os.environ["TST_VERSIONS_SITE"] = td + "/site.env"; os.environ["TST_VERSIONS_DIR"] = td + "/fd"; os.environ["TST_VERSIONS_KIT"] = td + "/kitdir"
l = importlib.machinery.SourceFileLoader("v", tool); m = importlib.util.module_from_spec(importlib.util.spec_from_loader("v", l)); l.exec_module(m)
import hashlib
P = F = 0
def ok(n, c):
    global P, F
    if c: P += 1; print("  성공:", n)
    else: F += 1; print("  실패:", n)
good = open(fx, "rb").read(); cache = td + "/fd/channel-cache.json"
def site(**kw):
    open(td + "/site.env", "w").write("".join("%s=%s\n" % kv for kv in kw.items()))
def serve(files):
    def fb(url):
        if url not in files: raise OSError("unreachable")
        b = files[url]
        if len(b) > m.MAX_BYTES: raise ValueError("too big")
        return b
    m.fetch_bytes = fb
U = "https://chan.example/latest.json"
site(); ok("CHANNEL_URL 없음 → skip·캐시 안 만듦", m.fetch().startswith("skip") and not os.path.exists(cache))
site(CHANNEL_URL="http://chan.example/x"); ok("http 주소 → skip", m.fetch().startswith("skip"))
site(CHANNEL_URL=U); serve({}); r = m.fetch(); ok("연결 불가 → ignored·예외 없음·캐시 없음", r.startswith("ignored") and not os.path.exists(cache))
serve({U: good}); r = m.fetch(); ok("sha256 없이도(서명 키 없음) 올바른 매니페스트 → 캐시(0600)", r.startswith("ok") and oct(os.stat(cache).st_mode & 0o777) == "0o600")
before = open(cache, "rb").read()
serve({U: good, U + ".sha256": b"0" * 64 + b"  latest.json\n"}); ok("sha256 불일치 → 무시·캐시 그대로", m.fetch().startswith("ignored") and open(cache, "rb").read() == before)
serve({U: good, U + ".sha256": hashlib.sha256(good).hexdigest().encode() + b"  latest.json\n"}); ok("sha256 일치 → 통과", m.fetch().startswith("ok"))
bad = json.loads(good); bad["status"] = "dead"; bb = json.dumps(bad).encode(); serve({U: bb}); ok("스키마 위반 → 무시·캐시 그대로", m.fetch().startswith("ignored") and open(cache, "rb").read() == before)
old = json.loads(good); old["generated_at"] = "2026-12-01T00:00:00Z"; ob = json.dumps(old).encode(); serve({U: ob}); ok("되감기(캐시보다 오래된 generated_at) → 무시", "되감기" in m.fetch() and open(cache, "rb").read() == before)
serve({U: b"x" * (m.MAX_BYTES + 1)}); ok("크기 상한 초과 → 무시", m.fetch().startswith("ignored"))
kb = json.loads(good); kb["kit_min"] = "99.0.0"; serve({U: json.dumps(kb).encode()}); os.remove(cache); ok("kit_min 이 킷보다 높다 → 무시(캐시 안 만듦)", m.fetch().startswith("ignored") and not os.path.exists(cache))
# 서명(선택 기능): 실제 ssh-keygen 으로
k = td + "/sk"; subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", k], check=True)
signers = td + "/signers"; open(signers, "w").write("devmaru-channel " + open(k + ".pub").read())
dp = td + "/data.json"; open(dp, "wb").write(good); subprocess.run(["ssh-keygen", "-q", "-Y", "sign", "-f", k, "-n", "devmaru-channel", dp], check=True)
sig = open(dp + ".sig", "rb").read()
site(CHANNEL_URL=U, CHANNEL_PUBKEYS=signers); serve({U: good, U + ".sig": sig}); ok("키 설정 + 올바른 서명 → 통과", m.fetch().startswith("ok"))
os.remove(cache); serve({U: good + b" ", U + ".sig": sig}); ok("키 설정 + 변조된 본문 → 무시(오류 아님)", m.fetch().startswith("ignored") and not os.path.exists(cache))
serve({U: good}); ok("키 설정 + 서명 없음 → 무시", m.fetch().startswith("ignored") and not os.path.exists(cache))
site(CHANNEL_URL=U, CHANNEL_PUBKEYS=td + "/nofile"); serve({U: good}); ok("키 파일이 없으면 서명은 보지 않는다(sha256 만)", m.fetch().startswith("ok"))
print("통과 %d · 실패 %d" % (P, F)); sys.exit(1 if F else 0)
PY
mkdir -p "$T/ftd/kitdir"; echo 1.12.0 > "$T/ftd/kitdir/VERSION"
out=$(python3 -I "$T/ft.py" "$TOOL" "$FX" "$T/ftd" 2>&1); rc=$?; echo "$out" | grep -E "^  (성공|실패)|Traceback|Error"
chk "fetch 시험 묶음 전체 통과" bash -c "[ $rc = 0 ]"
chk "진짜 연결 불가 주소(127.0.0.1:9)도 5초 안에 rc 0" bash -c "echo 'CHANNEL_URL=https://127.0.0.1:9/x' > '$TST_VERSIONS_SITE'; s=\$(date +%s); python3 -I '$TOOL' fetch | grep -q '^ignored'; [ \$(( \$(date +%s) - s )) -le 8 ]"

echo "== E. service-update 연결(가짜 docker)"
SBIN="$FR/usr/local/sbin"; SU="$FR/su"
mkdir -p "$FR/opt/devmaru-kit/config" "$FR/opt/tst/compose/n8n" "$FR/var/backups" "$FR/var/lib/tst"
cp "$H/kit/config/modules.list" "$FR/opt/devmaru-kit/config/"
echo 'MODULES="n8n"' > "$FR/etc/tst/site.env"; printf 'services:\n  n8n:\n    image: n8nio/n8n:2.47.5\n' > "$FR/opt/tst/compose/n8n/compose.yml"
sed -E -e "s#/usr/local/sbin/#$SBIN/#g" -e "s#(=|\")/(etc|opt|var|srv)/#\\1$FR/\\2/#g" -e 's/"\$\(id -u\)" != 0/1 = 0/' "$T/r/host/sbin/tst-service-update" > "$SU"; chmod +x "$SU"
cat > "$FR/bin/docker" <<'EOS'
#!/bin/bash
echo "docker $*" >> "$FR/docker.log"
case "$1" in
  compose) shift; [ "$1" = config ] && { echo '{"services":{"n8n":{"image":"n8nio/n8n:2.47.5"}}}'; exit 0; }; exit 0;;
  inspect) case "$*" in *Config.Image*) echo n8nio/n8n:2.47.5;; *State.Health*|*Health*) echo healthy;; *.Image*) echo sha256:OLD;; esac;;
  *) exit 0;;
esac
EOS
chmod +x "$FR/bin/docker"
export FR PATH="$FR/bin:$PATH"
plan_before=$(bash "$SU" n8n --plan 2>&1); rc=$?
chk "lock 도구가 없으면 plan 출력에 lock 줄이 없다(기존 동작 불변)" bash -c "[ $rc = 0 ] && ! grep -q 'lock 기록' <<<'$plan_before' && grep -q '컨테이너 n8n' <<<'$plan_before'"
sed -E "s#\"/(etc|var/lib)/#\"$FR/\\1/#g; s#f\"/var/lib#f\"$FR/var/lib#" "$TOOL" > "$SBIN/tst-versions"; chmod +x "$SBIN/tst-versions"
sed -i "s#^SITE = .*#SITE = '$FR/etc/tst/site.env'#; s#^DIR = .*#DIR = '$FR/var/lib/tst/versions'#; s#^KITDIR = .*#KITDIR = '$FR/opt/devmaru-kit'#" "$SBIN/tst-versions"
plan_novers=$(bash "$SU" n8n --plan 2>&1)
chk "도구가 있어도 lock 이 비어 있으면 plan 출력은 그대로" bash -c "[ \"\$(cat <<<'$plan_before')\" = \"\$(cat <<<'$plan_novers')\" ]"
out=$(bash "$SU" n8n --apply 2>&1); rc=$?
chk "apply 성공(가짜 docker): rc 0·성공 메시지" bash -c "[ $rc = 0 ] && grep -q '5/5 성공' <<<'$out'"
chk "apply 성공 뒤 lock 에 n8n 이미지가 기록됐다" bash -c "python3 -I '$SBIN/tst-versions' lock get n8n | grep -q '^n8nio/n8n:2.47.5 '"
plan_after=$(bash "$SU" n8n --plan 2>&1)
chk "lock 이 있으면 plan 에 «lock 기록» 한 줄이 더해질 뿐 나머지는 같다" bash -c "grep -q '  lock 기록: n8nio/n8n:2.47.5 ' <<<'$plan_after' && [ \"\$(grep -v 'lock 기록' <<<'$plan_after')\" = \"\$(cat <<<'$plan_before')\" ]"

echo "== F. golden-update-all --status 연결"
G="$T/r/host/sbin/tst-golden-update-all"
chk "렌더된 golden-update-all 이 문법 통과·vrec/vget 연결(승격 PASS·되돌리기 뒤 기록, status 에 lock 줄)" bash -c "python3 -c \"import ast;ast.parse(open('$G').read())\" && [ \$(grep -c 'vrec(' '$G') = 3 ] && grep -q 'lock 기록' '$G'"
finish
