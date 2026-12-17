# 시험 안내

> 개발 흐름은 [DEVELOPING](../docs/DEVELOPING.md). 시험은 **장비·네트워크 없이** 돕니다(운영 경로를 임시 «가짜 root» 로 바꾸고 docker·nft·systemctl 등은 호출만 기록하는 가짜 명령 사용).

## 1. 종류

| 종류 | 이름 | 실행 |
|---|---|---|
| 셸 시험 | `*_test.sh` | `bash kit/tests/<이름>_test.sh` |
| 파이썬 시험 | `*_test.py` | `python3 -I kit/tests/<이름>_test.py` |
| 공용 틀·도구 | `admin_fake_lib.sh`(셸 시험이 `source`) · `render.py`(tree → 렌더 결과) · `fixtures/`(고정 입력) | 단독 시험 아님 |

- **짝 파일(단독 실행 불가)**: `onboard_channels_test.py` · `paseo_mail_test.py` 는 `TREE`(렌더된 트리, 접두어 `tst`) 환경변수가 필요하고, `crawlguard_cases.py` 는 `CG_TREE` 가 필요합니다. 같은 이름의 `.sh`(`onboard_channels_test.sh`·`paseo_mail_test.sh`·`crawlguard_test.sh`)가 렌더 후 호출하므로 **`.sh` 를 실행**하세요. 단독 실행 대상이 아닌 파일은 `NOT-STANDALONE.list` 에 있고 `run-all.sh` 가 건너뜁니다.
- 종료 코드: 0 통과, 그 밖 실패. 출력의 마지막 줄 `통과 N · 실패 M`.

## 2. 실행

```bash
bash kit/tests/run-all.sh                 # 전체 — 약 13분(시험마다 별도 프로세스·타임아웃 300초, 끝나면 남은 프로세스 점검)
bash kit/tests/run-all.sh --fast          # SLOW.list 의 장시간 시험 제외 — 약 7분(파일이 있을 때)
bash kit/tests/run-all.sh crawlguard n8n  # 이름에 글자가 들어간 시험만(OR)
bash kit/tests/run-all.sh --list          # 대상 목록
dev/devmaru-dev test <이름 조각>           # 같은 동작의 래퍼
dev/devmaru-dev check                     # check-release + run-all --fast
```

결과표에 시험별 통과·실패·소요 시간이 나옵니다. 실패한 시험은 끝 20줄이 바로 출력되고 전체 로그 위치가 마지막 줄에 나옵니다(`RUN_ALL_LOG` 로 지정).

## 3. 가짜 도구 전제

- `kit/tests/admin_fake_lib.sh`: `build_render <폴더>`(kit/tree 복사 → 접두어 `tst` 렌더) · `new_root`(가짜 root 와 스텁 생성) · `fakeify`(렌더된 도구의 `/opt|/srv|/etc/tst` 를 가짜 root 로 치환) · `chk <설명> <명령>` · `finish`(통과/실패 집계).
- 가짜 `docker` 는 호출을 `$FR/docker.log` 에 남기고 컨테이너 상태는 환경변수(`FAKE_CONTAINERS` 등)로 조절합니다. `setpriv`·`runuser`·`su` 는 일부러 실패하는 가짜(웹 도우미의 권한 제약 재현).
- **가짜가 계약을 가리지 않게** 하세요: 가짜가 실제 도구보다 너그러우면 결함이 시험을 통과합니다. 실제와 같은 조건을 시험하세요.
- 입력은 `fixtures/` 의 **고정 사본**으로(운영 파일을 원본으로 쓰지 않기).

## 4. 시험 추가

1. 이름 `<주제>_test.sh`(또는 `.py`) — 파일 머리에 무엇을 시험하는지·실행 방법·«VM 에서만 확인되는 것» 을 주석으로.
2. 셸은 `source "$(dirname "$0")/admin_fake_lib.sh"` 후 `build_render` → 시험 → `finish`. 운영 경로를 건드리지 않습니다.
3. 렌더 트리가 필요한 파이썬은 짝 `.sh` 를 만들고 짝 파일은 `NOT-STANDALONE.list` 에 한 줄.
4. 시험이 실제로 실패할 수 있는지 한 번 확인(기대 문자열을 틀리게 해 실패 확인).
5. `dev/devmaru-dev scaffold module|service <이름>` 은 시험 틀도 만듭니다.

## 5. 느린 시험 (참고: 한 환경에서 순차 실행 시 측정, 병렬 실행 중이라 더 길어질 수 있음)

| 시험 | 소요 |
|---|---|
| `admin_member_suspend_test.sh` | 약 90초 |
| `admin_ssh_port_test.sh` | 약 55초 |
| `admin_member_lifecycle_test.sh` · `acl_lib_test.sh` · `admin_member_archive_test.sh` · `backup_retention_test.sh` | 15~25초 |
| 그 밖 대부분 | 수 초 |

정확한 값은 `run-all.sh` 결과표를 보세요. 기본 제한 시간은 300초(`--timeout`).

## 6. VM 이 있어야만 확인되는 것

정적·가짜 시험이 **보증하지 못하는** 것: 실제 `docker build`/기동, 실제 Caddy 가 설정을 받아들이는지, nft 적재·실제 접속 차단, restic 실삭제, `sshd`·PAM 동작, 실제 새 설치 및 `update`. 이런 것은 `stages/`·`bin/`·Golden Dockerfile·systemd 유닛·compose 구조를 바꿨을 때만 일회용 VM(예: LXD·Lima)에서 새 설치와 이전 버전 → 새 버전 `update` 로 확인합니다. VM 시험 스크립트는 공개 저장소에 포함되지 않을 수 있습니다(`PRIVATE.list` 는 그런 시험을 빼는 목록 — 없으면 해당 없음).

---
구현 상태 확인: `ls kit/tests/run-all.sh kit/tests/NOT-STANDALONE.list kit/tests/SLOW.list dev/devmaru-dev` — `SLOW.list` 가 없으면 `--fast` 는 아무것도 제외하지 않습니다.

## 6. VM·docker 전용 시험 (`tests/docker/`, run-all 대상 아님)

`obsidian-{couchdb,security,sync,setup-uri,member-setup,restore}.sh` — 실제 docker·CouchDB·livesync-cli 가 필요해 장비(VM)에서 직접 실행합니다: `bash kit/tests/docker/obsidian-<이름>.sh`(일회용 컨테이너만 만들고 끝나면 지움. restore 는 rsync 도 필요). **root 가 아닌 docker 그룹 사용자로 실행하세요** — root 에서는 도구가 시험용 환경 변수를 거부합니다(M2). 이미 같은 시험이 남긴 `~/vtask*` 폴더·네트워크가 있으면 먼저 지웁니다. 렌더한 도구를 원본 키트 모양으로 배치하는 `obsidian_layout.sh` 를 씁니다. 오프라인 시험은 `obsidian_{stage,hooks,deliver,skill,recreate,open,passkeep,purge,folderok}_test.sh`(`obsidian_open_test.sh` 는 `obsidian_open_page.js` 를 node 로 돌리며 node 가 없으면 그 부분만 건너뜀).
