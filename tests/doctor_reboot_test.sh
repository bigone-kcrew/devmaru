#!/usr/bin/env bash
# doctor 재부팅 대비 점검 R1~R8(1.9.0) 시험 — doctor 에서 «reboot-check» 블록만 잘라, 가짜 docker·systemctl·nvidia-smi 와 DOCTOR_* 환경변수 픽스처로 돌린다. 운영 경로 없음.
# 실행: bash kit/tests/doctor_reboot_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; DOC="$T/r/host/sbin/tst-doctor"
F="$T/f"; mkdir -p "$F/bin" "$F/etc/tst" "$F/etc/cdi" "$F/var/run/cdi"; ST="$F/st"; mkdir -p "$ST"
chk "doctor 문법" bash -n "$DOC"
sed -n '/^# >>> reboot-check/,/^# <<< reboot-check/p' "$DOC" | sed "s#/etc/\$PFX/#$F/etc/tst/#g" > "$F/block.sh"
chk "reboot-check 블록 추출" [ -s "$F/block.sh" ]
chk "블록은 읽기 전용(docker·systemctl 쓰기 호출·rm 없음)" bash -c "! grep -E '^[^#]*(docker (restart|rm|stop|start|create)|rm -|systemctl (start|restart|stop|disable|enable --now)|> /)' '$F/block.sh' | grep -q ."
# 가짜 docker: ps -q 는 ST/ids, inspect 는 인자 형식으로 구분(RestartPolicy / DeviceRequests)
cat > "$F/bin/docker" <<EOS
#!/bin/bash
case "\$1" in
  ps) if [[ "\$*" == *-aq* || "\$*" == *-q* ]]; then cat $ST/ids 2>/dev/null; fi;;
  inspect) case "\$*" in *RestartPolicy*) cat $ST/policy 2>/dev/null;; *DeviceRequests*) cat $ST/devreq 2>/dev/null;; esac;;
esac
exit 0
EOS
# 가짜 systemctl: is-enabled <유닛> 은 ST/en-<유닛> 파일이 있으면 성공 · --failed 는 ST/failed
cat > "$F/bin/systemctl" <<EOS
#!/bin/bash
case "\$1" in
  is-enabled) u="\${@: -1}"; [ -e "$ST/en-\$u" ] && { [[ "\$*" == *--quiet* ]] || echo enabled; exit 0; }; exit 1;;
  --failed) cat $ST/failed 2>/dev/null; exit 0;;
esac
exit 0
EOS
cat > "$F/bin/nvidia-smi" <<EOS
#!/bin/bash
[ -e $ST/smi-mismatch ] && { echo "Failed to initialize NVML: Driver/library version mismatch"; exit 18; }
cat $ST/smi
EOS
chmod +x "$F/bin/"*
# nvidia-smi 는 GPU 시험 때만 PATH 에 둔다(없는 서버를 흉내)
run(){ ( PATH="$F/bin:$PATH"; [ -e "$ST/gpu" ] || PATH=$(echo "$PATH" | sed "s#$F/bin:##"); [ -e "$ST/gpu" ] || { mkdir -p "$F/nogpu"; ln -sf "$F/bin/docker" "$F/bin/systemctl" "$F/nogpu/" 2>/dev/null; PATH="$F/nogpu:$PATH"; }
    PFX=tst; pass(){ echo "성공: $*"; }; wrn(){ echo "경고: $*"; }; has(){ case " ${MODS:-} " in *" $1 "*) return 0;; esac; return 1; }
    DOCTOR_REBOOT_FLAG="$ST/reboot-required" DOCTOR_CDI_DIRS="$F/etc/cdi $F/var/run/cdi" DOCTOR_NV_VERSION="$ST/nvversion" . "$F/block.sh" ) 2>&1; }
reset(){ rm -rf "${ST:?}"/* "$F"/etc/cdi/* "$F"/var/run/cdi/* "$F"/etc/tst/*; for u in docker containerd caddy ssh; do touch "$ST/en-$u"; done; }

echo "== R1 재부팅 필요"
reset; o=$(run); chk "플래그 없음 → 성공" grep -q '^성공: 재부팅 필요 없음' <<<"$o"
printf 'linux-image\nlibc6\nopenssl\n' > "$ST/reboot-required.pkgs"; touch "$ST/reboot-required"; o=$(run)
chk "플래그 있음 → 경고(패키지 3개)" grep -q '^경고: 재부팅이 필요합니다(패키지 3개)' <<<"$o"

echo "== R2 재시작 정책 없는 컨테이너"
reset; echo "a b c d" > "$ST/ids"; printf '/postgres unless-stopped\n/caddyx always\n/dev-alice no\n/oneshot no\n/dev-bob \n' > "$ST/policy"; o=$(run)
chk "서비스 컨테이너 이름은 표시" grep -q '^경고: 재부팅 뒤 자동으로 안 뜨는 실행 중 컨테이너 3개: oneshot' <<<"$o"
chk "회원 컨테이너는 개수만(이름 미출력)" bash -c "grep -q '회원 컨테이너 2개' <<<\"\$1\" && ! grep -qE 'alice|bob' <<<\"\$1\"" _ "$o"
printf '/postgres always\n/dev-a unless-stopped\n' > "$ST/policy"; o=$(run); chk "모두 정책 있음 → 성공" grep -q '^성공: 실행 중 컨테이너는 모두 재시작 정책이 있음' <<<"$o"
: > "$ST/ids"; o=$(run); chk "실행 중 컨테이너 0개 → 출력 없음" bash -c "! grep -q '컨테이너' <<<\"\$1\"" _ "$o"

echo "== R3 부팅 복원 유닛"
reset; echo 'table bridge x {}' > "$F/etc/tst/netiso.nft"; o=$(run)
chk "netiso.nft 있고 유닛 disabled → 경고" grep -q '^경고: 재부팅하면 nft 표가 사라집니다.*tst-netiso' <<<"$o"
touch "$ST/en-tst-netiso"; o=$(run); chk "enabled 면 성공" grep -q '^성공: 부팅 복원 유닛 enabled' <<<"$o"
echo 'x' > "$F/etc/tst/geo-server.nft"; o=$(run); chk "geo-server.nft 있고 유닛 disabled → 경고" grep -q '경고: 재부팅하면.*tst-geo-server' <<<"$o"
reset; MODS=crawlguard o=$(MODS=crawlguard run); chk "crawlguard 모듈 켜짐 + 유닛 disabled → 경고" grep -q '경고: 재부팅하면.*tst-crawlguard-nft' <<<"$o"
rm "$ST/en-caddy"; o=$(run); chk "caddy disabled → 경고" grep -q '^경고: 재부팅 뒤 시작되지 않는 서비스: caddy' <<<"$o"

echo "== R5~R7 GPU"
reset; o=$(run); chk "GPU 없음 → GPU 줄 0개(건너뜀 줄도 없음)" bash -c "! grep -qiE 'GPU|CDI|드라이버' <<<\"\$1\"" _ "$o"
touch "$ST/gpu"; echo "NVRM version: NVIDIA UNIX x86_64 Kernel Module  595.91.07  Wed Oct  1 00:00:00 UTC 2026" > "$ST/nvversion"; echo 595.112.07 > "$ST/smi"
printf 'cdiVersion: 0.5.0\nannotations:\n  host-driver-version: 595.91.07\n' > "$F/etc/cdi/nvidia.yaml"
printf 'cdiVersion: 0.5.0\nannotations:\n  host-driver-version: 595.112.07\n' > "$F/var/run/cdi/nvidia.yaml"
echo "/ollama {\"x\":[{\"Driver\":\"cdi\",\"DeviceIDs\":[\"nvidia.com/gpu=all\"]}]}" > /dev/null; echo '[{"Driver":"cdi","DeviceIDs":["nvidia.com/gpu=all"]}]' > "$ST/devreq"; echo "a" > "$ST/ids"; echo '/ollama always' > "$ST/policy"
o=$(run)
chk "적재 모듈(595.91.07) ≠ 라이브러리(595.112.07) → 재부팅 전 경고" grep -q '^경고: GPU 드라이버가 교체됐고 아직 재부팅 전입니다(적재 모듈 595.91.07 · 사용자 라이브러리 595.112.07)' <<<"$o"
chk "/etc/cdi 옛 사양 경고(재생성 유닛 안내)" grep -q '^경고: CDI 사양 .*etc/cdi/nvidia.yaml 의 드라이버가 595.91.07 인데 설치된 드라이버는 595.112.07.*nvidia-cdi-refresh' <<<"$o"
chk "/var/run/cdi 는 일치 → 그 경고 없음" bash -c "! grep -q 'CDI 사양 [^ ]*/var/run/cdi' <<<\"\$1\"" _ "$o"
chk "R7 영향받는 GPU 컨테이너 개수(이름 없음)" bash -c "grep -q '^경고: GPU 를 쓰는 컨테이너 1개가' <<<\"\$1\" && ! grep -q ollama <<<\"\$1\"" _ "$o"
printf 'host-driver-version: 595.91.07\n' > "$F/var/run/cdi/nvidia.yaml"; o=$(run); chk "/var/run/cdi 불일치 → 지금 실패 가능 경고" grep -q '^경고: CDI 사양 .*var/run/cdi/nvidia.yaml.*지금 GPU 컨테이너가 재시작되면' <<<"$o"
touch "$ST/smi-mismatch"; o=$(run); chk "nvidia-smi 불일치 실패 → 재부팅 전 경고" grep -q '^경고: GPU 드라이버가 교체됐고 아직 재부팅 전입니다(nvidia-smi' <<<"$o"
rm "$ST/smi-mismatch"; echo 595.91.07 > "$ST/smi"; printf 'host-driver-version: 595.91.07\n' > "$F/etc/cdi/nvidia.yaml"; o=$(run); chk "모두 일치 → 성공 한 줄·경고 없음" bash -c "grep -q '^성공: GPU 드라이버 595.91.07 · CDI 사양 일치' <<<\"\$1\" && ! grep -q '^경고: .*\(GPU\|CDI\)' <<<\"\$1\"" _ "$o"

echo "== R8 실패 유닛"
reset; o=$(run); chk "실패 유닛 없음 → 성공" grep -q '^성공: 실패한 systemd 유닛 없음' <<<"$o"
printf '● a.service loaded failed failed A\n● b.service loaded failed failed B\n' > "$ST/failed"; o=$(run); chk "실패 유닛 2개 → 경고(이름)" grep -q '^경고: 실패한 systemd 유닛 2개: a.service b.service' <<<"$o"

echo "== --json: 유효 JSON · status=pass 유지(fail 추가 없음)"
{ sed -n '1,/^\[ -r "\$SITE" \]/p' "$DOC" | sed '$d'; echo 'MODULES=""; has(){ return 1; }'; cat "$F/block.sh"; echo '[ "$JSON" = 1 ] && emit_json'; } | sed "s#/etc/\$PFX/#$F/etc/tst/#g" > "$F/jsontest.sh"
reset; echo "a" > "$ST/ids"; echo '/x no' > "$ST/policy"; touch "$ST/reboot-required"
J=$(PATH="$F/nogpu:$F/bin:$PATH" DOCTOR_REBOOT_FLAG="$ST/reboot-required" DOCTOR_NV_VERSION="$ST/nvversion" bash "$F/jsontest.sh" --json 2>/dev/null)
chk "JSON 파싱 · status=pass · 경고 ≥ 2" python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d['status']=='pass' and d['warnings']>=2 and any('재부팅이 필요' in c['message'] for c in d['checks']) and not any(c['status']=='fail' for c in d['checks'])" "$J"
chk "R1~R8 블록이 최종 결과 출력(emit_json) 앞에 있다" bash -c "[ \$(grep -n '^# <<< reboot-check' '$DOC' | cut -d: -f1) -lt \$(grep -n '^\[ \"\$JSON\" = 1 \] && emit_json' '$DOC' | cut -d: -f1) ]"
finish
