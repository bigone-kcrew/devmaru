# Golden 자동 업데이트(선택 모듈 `golden-auto`)

> 기본은 **꺼짐**입니다. 모듈을 켜도 자동 실행 타이머는 관리자가 직접 켭니다. 손으로 하는 흐름은 [GOLDEN](GOLDEN.md)에 있습니다.
> 아래 `<접두어>` 는 설치 때 정한 접두어입니다(기본 `devmaru`).

## 1. 무엇을 하나

매주 일요일 01:10 에 원클릭 업데이트(`<접두어>-golden update-all`)를 사람 대신 한 번 돌립니다. 승인 단계는 없고, 알림은 한 방향으로만 보냅니다.

| 순서 | 단계 | 내용 | 멈추면 |
|---|---|---|---|
| 0 | 사전 점검 | HOLD·VETO 가 있으면 «이번 주 실행 안 함»(정보). 시간 창 00:40~04:25 밖이면 실행하지 않음. 루트 여유 < 15 GiB 면 긴급. 시작 조건(검사 파일 `GA_PHASE=start`)을 02:30 까지 2분 간격으로 기다림 | 포인터 그대로 |
| 1 | 후보 계산 | `golden check --json --refresh` → AUTO 항목의 패치·마이너 중 게시 뒤 `DEPS_MIN_AGE_HOURS`(Golden Dockerfile ARG — 빌드의 숙성 규칙과 같은 값, 기본 48)시간이 지난 판만 채택(1.18.0 까지 72). Paseo 는 `releases/mins.conf` 의 `PASEO_EVALUATED` 와 같을 때만(사람이 평가한 판) | ★major·손 핀·역행·deprecated/yanked·게시 시각 모름·평가 전 Paseo 는 그 항목만 건너뜀(주의) |
| 2 | RC·승격 | 채택 목록을 `pins.json` 으로 고정 → `golden update-all --yes --pin-file pins.json --no-members`. 시작 전 남은 시간 150분 이상. 04:25 하드 스톱(승격 단계 [4/5] 면 04:29 까지 기다림). 도중 HOLD·VETO 면 원클릭을 멈춤(승격 단계면 끝나기를 기다림) | ①~④·도중 HOLD/VETO = 주의 · ⑤(RC·selftest·canary·승격 FAIL)·하드 스톱·SIGTERM = 긴급 |
| 3 | 회원 컨테이너 갱신 | `<접두어>-member-update-all --skip-busy --deadline <04:20>`. 작업 중인 회원은 **절대 강제로 다시 만들지 않습니다**. 하드 스톱·SIGTERM·HOLD·VETO 는 회원과 회원 사이에서만 반영. 멈춘 컨테이너는 건드리지 않음 | 시간·정비 락 = 주의 · 실패·실행 중 컨테이너 감소 = 긴급 |
| 4 | 점검 | 승격이 있었으면 포인터 = 승격 결과 · 이미지 있음 | 긴급 |
| 5 | 이미지 정리 | §6 | — |

- 매일 03:10 `members`: 대기 회원 재시도와 이미지 정리(GitHub 조회 0회). 마지막 주간 실행 실패·마지막 승격 점검 비정상·포인터가 마지막 승격 기록과 다르면 **갱신하지 않고 주의만** 보냅니다.
- 매일 01:10 타이머는 일요일만 새로 시작합니다. 다른 날은 «메모리 부족으로 멈춘 실행» 을 이어 할 때만 일합니다.
- 월요일 08:30 `heartbeat`: 일요일 01:00~08:00 사이 실행 기록이 없으면 긴급 + `ALERT` 파일 + 유닛 실패(OnFailure 가 한 번 더 알림).
- 5분마다 `<접두어>-member-busy sample`: 작업 중 판정의 기준 표본(프로세스 이름·CPU·나이만).

### 작업 중 판정(모듈을 켜면 원클릭에도 적용)

모듈을 켜면 `<접두어>-member-update-all`(웹 «Golden» 탭의 원클릭 포함)이 tmux 세션 수 대신 `<접두어>-member-busy` 로 판정합니다.

- 작업 중: 최근 15분 안에 시작한 에이전트 프로세스(claude·codex·agy·gemini·opencode) **또는** 최근 15분 CPU 합 30초 이상(Paseo 데몬·tmux 제외).
- 작업 중 아님: 오래 떠 있고 CPU 를 쓰지 않는 대기 세션. 멈춘 컨테이너.
- 판정할 수 없으면(표본 없음·도구 없음·오류) **작업 중**으로 봅니다. 그래서 모듈을 켠 직후 15분 동안은 실행 중인 회원이 모두 «작업 중» 입니다.
- 판정은 세 번 합니다(점검 때 · 그 회원 차례 · `docker rm` 바로 앞).
- 모듈이 꺼져 있으면 예전과 같이 tmux 로 판정합니다.

## 2. 파일

| 위치 | 내용 |
|---|---|
| `/usr/local/sbin/<접두어>-golden-auto` | 컨트롤러(python 표준 라이브러리) |
| `/usr/local/sbin/<접두어>-member-busy` | 작업 중 판정. 종료 **10 = 작업 중 아님**, 그 밖 전부 = 작업 중 |
| `/etc/systemd/system/<접두어>-golden-auto*.{service,timer}` · `<접두어>-member-busy-sample.*` | 유닛 9개 |
| `/etc/<접두어>/golden-auto/golden-auto.conf` | 알림 메일(`NOTIFY_EMAIL`)·메모리 기준(`MEM_START_GIB`·`MEM_ABORT_GIB`, 0 = 보지 않음 — 사례: 원본 운영 서버는 `MEM_START_GIB=14`·`MEM_ABORT_GIB=10`) |
| `/etc/<접두어>/golden-auto/HOLD` | 있으면 멈춤 |
| `/etc/<접두어>/golden-auto/veto.d/` | 다른 시스템이 «지금은 하지 마» 를 놓는 곳(§5) |
| `/etc/<접두어>/golden-auto/guards.d/` | 사이트 검사 파일(§5) |
| `/etc/<접두어>/golden-auto/keep-images.list` | 지우지 않을 이미지(태그 또는 `sha256:` ID, `#` 주석) |
| `/etc/<접두어>/golden-auto/github.token` | (선택) GitHub 읽기 전용 토큰 — root 소유 0600 일 때만 씀. 1.18.0 부터 `golden check`(웹 «Golden» 탭·원클릭 업데이트)도 이 파일을 읽음 — 모듈을 켜지 않아도 파일만 두면 됨 |
| `/var/lib/<접두어>/golden-auto/` | 상태·감사 기록·outbox·ALERT·로그(root 0700/0600) |

## 3. 켜기

1. `/etc/<접두어>/site.env` 의 `MODULES` 에 `golden-auto` 를 더하고 설치기를 다시 실행합니다(`golden` 모듈 필요). 설치기는 설정·폴더를 만들고 **표본 타이머만** 켭니다.
2. 알림 대상을 정합니다.
   - 웹훅: `/etc/<접두어>/apps/config.json` 의 `notify_url`·`notify_token_file`(앱 동기화와 같은 값, `{"text": …}` + `X-Token` 헤더).
   - 메일: `golden-auto.conf` 의 `NOTIFY_EMAIL`(mail 모듈의 SMTP 설정 필요).
   - 둘 다 없으면 로그·감사 기록에만 남습니다. 나중에 켜도 옛 알림이 한꺼번에 나가지 않습니다.
3. 15분 이상 기다린 뒤 확인합니다.
   - `sudo <접두어>-member-busy check dev-<ID>; echo $?` → `idle …`(10) 또는 `busy …`(0).
   - `sudo <접두어>-golden-auto run --plan` → 계획만(아무것도 바꾸지 않음).
   - `sudo <접두어>-golden-auto members --plan` → 회원 점검·정리 대상.
4. **유휴 회원 1명으로 Paseo 세션 복구를 시험합니다.** 세션을 열어 둔 채 15분 이상 손대지 않은 회원(관리자 본인 권장)이 `idle` 인지 보고, `sudo <접두어>-member-update-all --skip-busy` 로 그 컨테이너가 다시 만들어진 뒤 Paseo 세션이 이어지는지 확인합니다.
5. 지울 이미지를 먼저 봅니다(§6). 남길 판은 `keep-images.list` 에 적습니다.
6. 켭니다.
   ```bash
   sudo systemctl enable --now <접두어>-golden-auto.timer <접두어>-golden-auto-members.timer <접두어>-golden-auto-heartbeat.timer
   ```

## 4. 멈추기·끄기·되돌리기

| 하고 싶은 것 | 명령 |
|---|---|
| 멈춤 | `sudo touch /etc/<접두어>/golden-auto/HOLD`(해제: `rm`). 실행 도중에 만들어도 원클릭은 멈추고(승격 단계면 끝난 뒤), 회원 갱신은 지금 회원을 마친 뒤 멈춥니다 |
| 자동 실행 끄기 | `sudo systemctl disable --now <접두어>-golden-auto.timer <접두어>-golden-auto-members.timer <접두어>-golden-auto-heartbeat.timer` |
| 모듈 끄기 | `MODULES` 에서 `golden-auto` 를 빼고 설치기 실행 → 타이머 4개를 끄고, 작업 중 판정은 tmux 로 돌아갑니다(설정·상태는 남음) |
| Golden 되돌리기 | 자동으로 하지 않습니다. 긴급 알림을 보고 `sudo <접두어>-golden rollback` |
| 상태 보기 | `sudo <접두어>-golden-auto status`(대기 회원은 인원만) · `sudo tail /var/lib/<접두어>/golden-auto/audit.jsonl` · 로그 `…/logs/`(회원 이름이 있으니 root 만) |

## 5. 사이트 슬롯 — 다른 작업과 함께 쓰기

같은 서버에서 밤에 도는 다른 작업(대량 변환·색인 등)이 있으면, 컨트롤러를 고치지 말고 아래 두 곳에 넣습니다.

- **VETO**: `veto.d/` 에 파일(또는 다른 시스템의 VETO 파일을 가리키는 링크)을 둡니다.
  - 있으면 유효합니다. 내용에 `expires=<epoch>` 줄이 있고 그 시각이 지났으면 무효입니다. 못 읽으면 유효로 봅니다.
  - `reason=<사유>` 는 알림에 실립니다.
  - 시작 때·단계 사이·실행 도중에 봅니다(HOLD 와 같음).
- **검사 파일**: `guards.d/NN-이름[.sh]`.
  - 조건: root 소유, 그룹·기타 쓰기 없음, 실행 가능, 일반 파일(링크 아님). 규칙을 어긴 파일이 하나라도 있으면 진행하지 않습니다.
  - 인자 없이, 환경 `GA_PHASE=start|rc|members` 로 부릅니다. 시간 제한은 20초이고 종료 0 이면 통과입니다.
  - `start`: 주간 흐름은 02:30 까지 2분 간격으로 기다리고 안 되면 그 주를 건너뜁니다(주의). 매일 흐름은 기다리지 않습니다.
  - `rc`·`members`: 실패하면 5분 간격으로 3번 보고 그 단계를 건너뜁니다(주의).
  - 자기 단계가 아니면 `exit 0` 하세요. 예:
    ```sh
    #!/bin/sh
    # 10-night-job — 밤 작업이 끝난 뒤에만 시작
    [ "$GA_PHASE" = start ] || exit 0
    pgrep -f my-night-job >/dev/null && { echo "night job running"; exit 1; }
    exit 0
    ```

## 6. 이미지 정리

- 대상은 `<접두어>-dev:X.Y.Z` 와 `<접두어>-dev:X.Y.Z-rcN` 태그뿐입니다.
- 지우지 않는 것: 현재 포인터 · 직전 1개(`golden-update/last-promote.json` 의 from, 없으면 현재보다 낮은 정식 판 중 가장 높은 것) · 컨테이너(멈춘 것 포함)가 쓰는 이미지 · `keep-images.list`.
- 나머지 중 포인터에서 밀려난 지 7일 지났고 **마지막 승격 점검이 정상**인 것만 `docker rmi`(강제 아님) 합니다.
- 포인터가 정식 판이 아니면(RC 태그 등) 정리하지 않습니다. 빌드 캐시는 건드리지 않습니다.

## 7. 알림 등급

| 등급 | 언제 |
|---|---|
| 정보 | 주간 시작 · 완료 요약 · 이번 주 실행 안 함(HOLD·VETO) |
| 주의 | 이번 주 건너뜀(시작 조건) · 메모리 부족 · 항목 건너뜀 · 원클릭 ①~④ 멈춤 · 도중 HOLD/VETO · GitHub 한도 부족 · 시간 부족 · 정비 락 · 검사 파일 거부 · 7일 넘게 대기한 회원(하루 한 번) · 매일 갱신 안 함 · 개발 컨테이너 없는 회원 |
| 긴급 | 원클릭 ⑤ 실패 · 하드 스톱 · SIGTERM · 회원 갱신 실패 · 실행 중 컨테이너 감소 · 점검 실패 · 루트 여유 부족 · 하트비트 누락 · 유닛 실패 · 컨트롤러 오류 |

- 회원 이름은 알림에 넣지 않습니다(인원만).
- 웹훅 일시 실패(연결·5xx)는 `outbox.jsonl` 에 남겨 다음 알림 때 다시 보냅니다(최대 50개). 영구 거부(4xx)는 `outbox.rejected.jsonl` 로 옮깁니다. 새 긴급은 밀린 것보다 먼저 보냅니다.
- 메일은 한 번만 시도합니다(실패는 감사 기록에 남음).
- 알림이 모두 막혀도 하트비트 누락·유닛 실패는 `ALERT` 파일에 남고 `status` 가 보여 줍니다.

## 8. 이어하기·한계

- 단계마다 상태를 적습니다. 같은 실행이 12시간 안에 끝나지 않았으면 다음 `run` 이 그 단계부터 이어 합니다. 손으로 이어 하려면 창 안(00:40~04:25)에서 `sudo <접두어>-golden-auto run`.
- SIGTERM(시간 제한·`systemctl stop`): 컨트롤러만 신호를 받고(`KillMode=mixed`) 원클릭·회원 갱신을 안전하게 멈춘 뒤 긴급 알림을 보냅니다.
- 작업 중 판정은 기준 표본 뒤에 시작해서 이미 끝난 프로세스의 CPU 를 세지 못합니다. 마지막 판정과 `docker rm` 사이(몇 초)에 시작한 작업은 막지 못합니다. 표본 타이머가 멈추면 모두 «작업 중» 이 되고 7일 대기 주의로 드러납니다.
- 업스트림 조회 실패 행이 하나라도 있으면 그 주를 건너뜁니다.
- 자동 되돌리기는 없습니다(긴급 알림 → 사람이 `rollback`).
- RC 빌드 메모리는 «떨어지면 멈춤» 으로만 지킵니다(상한 아님, 기본 꺼짐). 빌드는 dockerd 안에서 돌아 컨트롤러 쪽 자원 제한이 닿지 않습니다.
- Paseo 자동 평가 도구는 없습니다. 새 Paseo 는 사람이 평가해 `PASEO_EVALUATED` 를 올려야 채택됩니다([PINS](PINS.md)).
