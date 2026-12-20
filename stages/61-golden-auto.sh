#!/usr/bin/env bash
# Golden 자동 업데이트(선택 모듈 golden-auto, 기본 꺼짐): 설정 폴더·상태 폴더를 만들고 «작업 중 판정 표본» 타이머만 켠다.
# 주간·매일·하트비트 타이머는 켜지 않는다 — 켜는 것은 관리자 결정(docs/GOLDEN-AUTO.md «켜기»). 이미 있는 설정·HOLD·보관 목록은 보존한다.
# 모듈을 끄고 설치기를 다시 실행하면 타이머 4개를 끈다(설정·상태는 남김). 켠 적 없는 서버는 아무것도 하지 않는다.
# 켜 두면 원클릭(<접두어>-golden update-all)·<접두어>-member-update-all 의 작업 중 판정도 tmux 대신 <접두어>-member-busy 로 바뀐다.
set -uo pipefail
E=/etc/$PFX/golden-auto; V=/var/lib/$PFX/golden-auto; TOOL=/usr/local/sbin/$PFX-golden-auto; BUSY=/usr/local/sbin/$PFX-member-busy
TIMERS="$PFX-golden-auto.timer $PFX-golden-auto-members.timer $PFX-golden-auto-heartbeat.timer $PFX-member-busy-sample.timer"
echo "== Golden 자동 업데이트(golden-auto)"
case " $DEVMARU_MODULES " in *" golden-auto "*) ON=1;; *) ON=0;; esac
if [ "$ON" = 0 ]; then
  if [ -d "$V" ] || [ -d "$E" ]; then   # 켠 적 있음 — 타이머만 끈다
    # shellcheck disable=SC2086
    systemctl disable --now $TIMERS >/dev/null 2>&1
    echo "성공: Golden 자동 업데이트 타이머를 껐습니다(설정 $E · 상태 $V 는 남김 — 다시 켜면 이어서 씁니다). 회원 갱신의 작업 중 판정은 tmux 로 돌아갑니다"
  else echo "안내: golden-auto 모듈을 선택하지 않아 건너뜀"; fi
  echo "결과: 통과"; exit 0
fi
case " $DEVMARU_MODULES " in *" golden "*) ;; *) echo "실패: golden-auto 는 golden 모듈이 필요합니다"; echo "결과: 실패"; exit 1;; esac
[ -x "$TOOL" ] && [ -x "$BUSY" ] || { echo "실패: golden-auto 도구가 없습니다(20 단계를 다시 실행하세요)"; echo "결과: 실패"; exit 1; }
install -d -o root -g root -m 0755 "$E" "$E/guards.d" "$E/veto.d"
install -d -o root -g root -m 0700 "$V" "/var/lib/$PFX/member-busy"
if [ ! -e "$E/golden-auto.conf" ]; then
  cat > "$E/golden-auto.conf.new" <<'EOF'
# Golden 자동 업데이트 설정(docs/GOLDEN-AUTO.md). KEY=VALUE, # 뒤는 주석. 비밀은 넣지 마세요.
# 알림 메일 받을 주소(mail 모듈의 SMTP 설정으로 보냄). 비우면 메일 없음.
# 웹훅은 /etc/<접두어>/apps/config.json 의 notify_url · notify_token_file 을 씁니다(앱 동기화와 같은 값). 둘 다 없으면 로그·감사 기록만.
NOTIFY_EMAIL=
# 서버 메모리 기준(GiB, 0 = 보지 않음): 이 값 이상일 때만 RC 를 시작 / RC 도중 이 아래로 떨어지면 원클릭을 멈추고 다음 날 01:10 이어 함
MEM_START_GIB=0
MEM_ABORT_GIB=0
EOF
  chmod 0644 "$E/golden-auto.conf.new" && mv "$E/golden-auto.conf.new" "$E/golden-auto.conf" && echo "성공: 설정 $E/golden-auto.conf 생성(알림 메일 없음·메모리 기준 끔)"
fi
systemctl daemon-reload
if systemctl enable --now "$PFX-member-busy-sample.timer" >/dev/null 2>&1; then echo "성공: 작업 중 판정 표본 타이머 $PFX-member-busy-sample.timer(5분마다)"
else echo "실패: $PFX-member-busy-sample.timer 를 켜지 못함 — 표본이 없으면 모든 회원이 «작업 중» 으로 보여 회원 갱신이 미뤄집니다"; echo "결과: 실패"; exit 1; fi
if systemctl is-enabled --quiet "$PFX-golden-auto.timer" 2>/dev/null; then echo "안내: 주간 타이머가 이미 켜져 있습니다(그대로 둠)"
else
  echo "안내: 자동 업데이트 타이머는 켜지 않았습니다. 15분 뒤 «sudo $PFX-golden-auto run --plan» 으로 계획을 확인한 다음 켜세요:"
  echo "  sudo systemctl enable --now $PFX-golden-auto.timer $PFX-golden-auto-members.timer $PFX-golden-auto-heartbeat.timer"
fi
echo "결과: 통과"
