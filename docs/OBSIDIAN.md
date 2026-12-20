# 📓 Obsidian 노트 동기화 (선택 모듈 `obsidian`, 1.14.0)

> 회원이 폰·PC 의 **Obsidian** 앱에서 쓰는 노트를 서버의 `~/vault` 폴더와 **실시간 동기화**하고, 그 폴더를 회원의 AI(Claude·Codex)가 읽고 쓰게 하는 모듈입니다.
>
> **기본 꺼짐 · 회원별 옵트인.** 모듈을 켜도 회원마다 따로 연결하기 전에는 아무 일도 일어나지 않습니다. 켜지 않은 서버는 1.14.0 으로 업데이트해도 **달라지는 것이 없습니다**(도구 파일만 추가됨).

## 1. 구성

```
폰·PC 의 Obsidian + Self-hosted LiveSync 플러그인
        │  https://vault.<도메인>/ (Caddy: 경로 허용 목록 · 관리자 자격 403 · 접속 지역 제한)
        ▼
vault-couchdb (CouchDB 3.5, 127.0.0.1:5985 에만 게시)   ← 회원마다 DB vault-<ID> · 사용자 v_<ID> (본인만 접근)
        ▲  전용 docker 네트워크 <접두어>-vault-net
<접두어>-vault-<ID> (회원별 동기화 데몬 = 공식 livesync-cli + 상태 사이드카)
        │  바인드 마운트 /srv/<접두어>/vaults/<ID>
        ▼
회원 개발환경 컨테이너의 ~/vault   ← AI 가 읽고 씀(스킬: ~/vault/.ai-vault/SKILL.md)
```

- **E2EE(종단간 암호화)와 경로 난독화가 기본**입니다. DB 안의 노트는 암호화돼 있고, 데몬이 서버 안에서 복호해 폴더로 풀어 줍니다.
- 한글 파일 이름은 NFC(`pathNormalizationVersion=1`)로 맞춥니다.
- 서버 관리자(root)는 **이론상 노트를 읽을 수 있습니다**(데몬이 복호하고 암호문이 같은 서버에 있음). 내용은 열람하지 않는 것이 원칙입니다. 서버 관리자도 믿을 수 없는 구성이라면 이 모듈을 쓰지 마세요.
- 파일: 도구 `/usr/local/sbin/<접두어>-{member-vault-setup,vault-admin,vault-deliver,vault-couchdb-init,vault-setup-uri,vault-compact,member-recreate-one}`, 보조 파일 `/usr/local/libexec/<접두어>-vault/`, compose `/opt/<접두어>/compose/vault/`, 비밀 `/opt/<접두어>/config/{env/vault.env,vaults/<ID>/,vaults.json}`, 데이터 `/srv/<접두어>/services/vault/couchdb/data`, 회원 폴더 `/srv/<접두어>/vaults/<ID>`.

## 2. 켜기 · 끄기

**켜기** — DNS 에 `vault.<도메인>`(다른 이름은 설정의 `VAULT_HOST`) A 레코드를 이 서버로 만들고, `/etc/<접두어>/site.env` 의 `MODULES` 에 `obsidian` 을 넣은 뒤 설치기를 다시 실행합니다(웹·대화형 설치 화면에서 고를 수도 있습니다).

```bash
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --plan   # 먼저 계획
sudo python3 /opt/devmaru-kit/bin/devmaru-install --config /etc/<접두어>/site.env --yes
```

- 켜면 30 단계가 관리자 자격 `vault.env`(무작위 이름·비밀번호·Erlang 쿠키)를 **없을 때만** 만들고, 50 단계가 Caddy 조각과 환경 파일(0600)·caddy 드롭인을, 59 단계가 네트워크·`vault-couchdb`·초기 설정(init)·건강 확인·**H3 자체 점검**·생성기 의존성 준비를 합니다. 회원 컨테이너·Golden 은 건드리지 않습니다.
- **H3 자체 점검**: 관리자 자격으로 `https://vault.<도메인>/_session` 을 부르면 프록시가 403, 대조 요청은 401 이어야 합니다. 401 이면 `sudo systemctl restart caddy` 를 안내합니다(모든 사이트가 1~3초 끊기므로 자동으로 하지 않습니다). 인증서가 아직 없으면 «확인 못 함» 경고이니 나중에 직접 확인하세요.
- 이미 회원 ID 가 `vault`·`obsidian`·`md` 인 서버는 켤 수 없습니다(`vault.<도메인>` 과 회원 웹 주소가 겹침). 새 회원 추가는 이 이름을 막습니다.
- `crawlguard` 를 enforce 로 쓰면 LiveSync 의 장시간 연결·잦은 요청이 한도에 걸릴 수 있습니다. 허용 목록에 회원 접속 대역을 넣거나 먼저 monitor 기록(`judge.jsonl`)에서 `vault.<도메인>` 이 `would` 로 잡히는지 확인하세요(자동 면제는 하지 않습니다).

**끄기** — `MODULES` 에서 `obsidian` 을 빼고 설치기를 다시 실행하면 **정지만** 합니다: 회원 데몬 전부와 `vault-couchdb` 를 멈추고, Caddy 조각을 뺍니다. 데이터·비밀·레지스트리·회원 폴더는 그대로이고, 다시 켜면 이어서 씁니다(켜져 있던 회원 데몬은 자동으로 다시 시작). 켠 적이 없는 서버에서는 아무것도 하지 않습니다.
- **킷을 `obsidian` 모듈이 없는 버전(예: 1.13.0)으로 되돌리기 전에 먼저 끄세요.** 끄지 않고 `update --force` 로 되돌리면 옛 버전은 모듈을 몰라 vault 컨테이너가 계속 돌고 vault 호스트가 Caddy 조각을 잃습니다(데이터는 보존). 순서: `MODULES` 에서 `obsidian` 제거 → 설치기 재실행 → 되돌리기.
- **완전 삭제**는 자동으로 하지 않습니다(사람 승인): `sudo docker rm vault-couchdb` → `sudo rm -rf /srv/<접두어>/services/vault /srv/<접두어>/vaults /opt/<접두어>/config/vaults /opt/<접두어>/config/vaults.json /opt/<접두어>/config/env/vault.env /opt/<접두어>/compose/vault` → `sudo docker network rm <접두어>-vault-net`. 노트 원본이 사라지므로 회원에게 먼저 알리고 백업을 확인하세요.

## 3. 회원 한 명 연결하기 (옵트인)

```bash
sudo <접두어>-member-vault-setup <ID> [--label 이름]   # DB·사용자·폴더·비밀·레지스트리 생성(데몬은 아직 꺼짐)
sudo <접두어>-member-recreate-one <ID>                  # 그 회원의 개발환경만 다시 만들어 ~/vault 를 마운트 (작업 중이면 거부)
sudo <접두어>-vault-admin enable <ID>                   # 데몬 기동 + 첫 pull, ~/vault/.ai-vault/ 에 상태 도구·스킬 설치
sudo <접두어>-vault-deliver <ID>                        # 연결 정보(Setup URI + URI 암호문) 전달
```

- **마운트는 그 회원의 컨테이너를 다음에 만들 때 적용**됩니다. 업데이트가 회원 컨테이너를 재생성하지 않습니다. 위 `member-recreate-one` 은 **그 한 명만**(작업 중이면 거부, 정비 락 사용) 다시 만듭니다. 모듈은 켰지만 폴더가 없는 회원의 컨테이너는 1.13.0 과 똑같이 만들어집니다.
- 새 회원 자동 발급은 `site.env` 의 `VAULT_AUTO_PROVISION=1` 일 때만이며 **기본 0** 입니다(폴더·DB·사용자만 만들고 데몬은 꺼 둠. 쓰려면 위 `enable`·`deliver` 가 필요).
- 회원이 삭제되면(`member-remove`) 레지스트리에 있는 회원만 자동으로 `retire`(접근 차단·보관, DB·폴더·비밀은 지우지 않음)됩니다. 정지(`member-suspend`)는 데몬을 멈추고 재개 때 켜져 있던 것만 되살립니다. `member-archive` 는 vault 를 담지 않습니다.
- 회원이 쓸 폰·PC 연결법은 [회원 시작 안내](MEMBER-GUIDE.md#5-obsidian-노트-동기화-쓰는-경우) 에 있습니다.

### 연결 정보 전달 (`<접두어>-vault-deliver`)
| 채널 | 동작 |
|---|---|
| `stdout`(기본) | 관리자 터미널에 **한 번만** Setup URI 와 **URI 암호문**을 출력합니다. 둘은 **다른 경로**(예: URI 는 메신저, 암호문은 구두)로 전달하세요. 같은 경로로 보내면 URI 의 보호가 사라집니다. |
| `webhook` | n8n 등 웹훅으로 **URI 만** POST 합니다(암호문은 보내지 않고 터미널에만 출력). 설정 파일 `/opt/<접두어>/config/vault-deliver.env`(root 소유·0600/0640): `VAULT_DELIVER_WEBHOOK_URL=…` `VAULT_DELIVER_WEBHOOK_TOKEN=…`(16자 이상) `[VAULT_DELIVER_MAIL_TO=…]`. https 만 허용(루프백·내부 이름은 http 가능), 토큰은 argv 에 나오지 않습니다. `--to 주소` 가 설정보다 우선. 본문 필드: `kind=vault-setup, id, label, server, db, uri, expires_at, mail_to``(+ `VAULT_OPEN_PAGE=1` 이면 `open_url`, 아래 «안내 페이지»). |

- URI 암호문은 **메일에 넣지 않습니다**. 성공하면 서버에 저장된 `uri`·`uri-pass` 는 지워지고 다시 볼 수 없습니다(필요하면 `deliver` 를 다시 실행 — 새 URI·새 암호문).
- 웹훅은 편의 기능이며 이 킷의 설치 시험에서는 가짜 수신기로만 확인했습니다(실제 n8n·SMTP 는 **확인 못 함**). 텔레그램 등 다른 채널은 없습니다.

### 안내 페이지 `/open` (선택, 기본 꺼짐)
휴대폰에서 메일의 긴 URI 를 길게 눌러 고르는 대신, 버튼 한 번으로 복사·열기 하게 하는 정적 페이지입니다. `https://vault.<도메인>/open#<Setup URI>` — URI 는 주소의 `#조각`에만 실려 **서버·접근 로그·n8n·CouchDB 어디에도 가지 않습니다**.
- 페이지 자체는 모듈을 켜면 항상 생깁니다(`GET`/`HEAD` `/open`·`/open/` 만, 모든 회원에게 같은 파일 `/usr/local/libexec/<접두어>-vault/open.html`). 다른 메서드·경로는 404 이고 CouchDB 허용 목록·관리자 자격 차단(H3)·지역 제한·접근 로그는 그대로입니다. 헤더: `Cache-Control: no-store`, `Referrer-Policy: no-referrer`, `X-Robots-Tag: noindex, nofollow`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Content-Security-Policy`(`default-src 'none'` + 인라인 스크립트·스타일 해시 2개, 네트워크 요청·외부 자원 불가).
- 페이지는 `location.hash` 가 `obsidian://setuplivesync?settings=…`(허용 문자·8000자 이하)일 때만 버튼을 보여 주고, 그 밖은 오류 문구만 보입니다. 암호문은 페이지에 없고 입력란도 없습니다(관리자가 따로 전달).
- **전달에 쓰려면**: `vault-deliver.env` 에 `VAULT_OPEN_PAGE=1`(기본 0)을 두면 `<접두어>-vault-deliver` 가 웹훅 본문에 `open_url=<VAULT_PUBLIC_URL>/open#<URI>` 를 더합니다(https 만, 호스트는 본문의 `server` 와 같음. `0`·`1` 외의 값은 거부). stdout 채널은 영향 없음. `open_url` 을 버튼으로 쓰는 메일 워크플로는 이 킷에 들어 있지 않습니다 — 받는 쪽 워크플로가 직접 처리합니다(https·같은 호스트·경로 `/open` 일 때만 링크로 만들 것).
- `open.html` 을 고치면 `vault.caddy` 의 CSP 해시 두 개를 다시 계산해야 하며 `tests/obsidian_open_test.sh` 가 어긋남을 잡습니다.
- 남는 위험: 메일 링크 검사기(SafeLinks 등)가 링크를 검사 서버로 보내거나 다시 쓰면 `#조각`(암호화된 URI)이 밖으로 나갈 수 있습니다. 암호문은 메일에 없으므로 URI 만으로는 풀 수 없고, 메일 본문에는 이미 같은 URI 가 있어 `open_url` 이 새 비밀을 더하지는 않습니다. 참조 설치(운영 서버)에서 실제 폰의 메일 버튼 → `/open` → «URI 복사»·«Obsidian 에서 열기» 는 확인했습니다(Gmail iOS 앱의 전체 선택은 앱이 `user-select` 를 무시해 안 됩니다 — `/open` 이 그 대응). 고객 환경 같은 새 설치에서의 실제 메일 발송은 **확인 못 함**.

### 메일 연동
이 킷에는 vault 메일 워크플로가 **들어 있지 않습니다**(모듈을 꺼도 n8n 에 남는 것이 없습니다). 웹훅 채널은 아래 같은 본문만 POST 하며, 메일 발송은 받는 쪽 워크플로가 만듭니다.

```json
{"kind":"vault-setup","id":"alice","label":"alice","server":"https://vault.example.com","db":"vault-alice",
 "uri":"obsidian://setuplivesync?settings=…","expires_at":"2026-12-25T00:00:00Z","mail_to":"alice@example.com",
 "open_url":"https://vault.example.com/open#obsidian%3A%2F%2Fsetuplivesync…"}
```
(`open_url` 은 `VAULT_OPEN_PAGE=1` 일 때만 들어갑니다.)

- 받는 쪽 규칙: `open_url` 은 **https 이고, 호스트가 `server` 와 같고, 경로가 정확히 `/open` 이며, 사용자 정보(`user:pw@`)가 없을 때만** 링크로 만드세요. 아니면 버튼을 만들지 마세요.
- n8n Code 노드 샌드박스에는 JS `URL` 클래스가 없습니다. `URL` 로 파싱하지 말고 정규식으로 검사하세요(예: `^https://([^/@:?#]+)(?::\d+)?/open#`, 호스트 그룹을 `server` 의 호스트와 비교).
- **URI 암호문(passphrase)은 절대 메일로 보내지 마세요.** 별도 경로(터미널·`pass-show`)로 전달합니다.

### URI 암호문 임시 저장 (관리자가 URI 수명 동안 다시 볼 수 있게)
- 회원 발급(`<접두어>-member-vault-setup`)과 `<접두어>-vault-deliver` 가 **성공한 뒤에만** URI 암호문을 `/opt/<접두어>/config/vaults/<ID>/uri-pass.keep`(root 0600, 1줄 만료 epoch + 2줄 암호문)에 보관합니다. 만료는 생성기의 실제 `usableUntil`(없으면 지금+7일). 전달·표시되지 않은 쌍(`rotate` 등)은 저장하지 않고, `rotate-credentials` 는 옛 보관분을 지웁니다. 새 쌍은 옛것을 대체합니다.
- `sudo <접두어>-vault-admin pass-show <ID> --passphrase-fd N` — 저장된 암호문을 **fd N 에만** 씁니다(stdout 은 비어 있음; rc 0 성공·1 없음/만료·2 사용법). `pass-clear <ID>` 는 삭제(멱등). `status` 는 `pass_saved_until=<epoch>` 만 보여 주고 값은 보이지 않습니다.
- 만료분은 **아무 vault-admin 호출이나 주 1회 compaction** 때 지워집니다. `disable` 은 유지, `retire`·`purge` 는 삭제.
- **DR 백업(`config-extra/vaults`)에서 제외**됩니다(킷 DR 은 회원 비밀을 담지만 이 임시 파일은 빼서 «URI 와 암호문이 한 백업에 함께» 가 되지 않게 함).

## 4. 운영 명령 (`<접두어>-vault-admin`)
| 명령 | 설명 |
|---|---|
| `status [ID]` | 회원별 레지스트리·컨테이너·사이드카 상태(시각·개수·용량만, 노트 이름·내용·비밀 없음) |
| `enable ID` · `disable ID` | 데몬 기동 · 정지(폴더·DB·비밀 유지). 첫 enable 은 vault 폴더가 비어 있어야 합니다(먼저 서버에서 pull) |
| `conflicts ID` | 충돌 경로 조회(같은 줄을 두 기기에서 동시에 고치면 조용히 갈라집니다 — 5분 규칙은 스킬이 안내) |
| `rotate ID` | Setup URI 파일만 다시 만듭니다(아무것도 폐기하지 않음) |
| `rotate-credentials ID [--resume\|--rollback] [--channel …] [--to …]` | **접속 자격 회전**(유출 의심·회원 변경): CouchDB 비밀번호를 바꿔 모든 기기·옛 URI 를 끊고 서버 데몬은 재구축 없이 새 자격으로 이어 붙입니다. 새 Setup URI 를 `deliver` 로 전달. 중간에 끊기면 `rotate.state` 가 남아 새 회전을 거부 → `--resume` 또는 `--rollback`. rc: 1 변경 없음/자동 복원, 2 복원도 실패(수동 명령 출력), 3 전달만 실패(회전은 완료) |
| `retire ID` | 접근 차단 후 보관(DB·폴더·비밀은 지우지 않음) |
| `pass-show ID --passphrase-fd N` · `pass-clear ID` | 저장된 URI 암호문을 fd 로만 꺼내기 · 삭제(위 «URI 암호문 임시 저장») |
| `purge ID [--plan] --yes` | **보관 상태(retired)인 vault 영구 삭제**(아래). 되돌릴 수 없음 |

`rotate-credentials`·`retire`·`disable`·`purge` 는 **관리자 승인이 필요한 명령**입니다(AI 에이전트는 명령을 준비만).

### 보관 상태 vault 영구 삭제 (`<접두어>-vault-admin purge ID [--plan] --yes`)
`retire` 는 DB·폴더·복구 코드·E2EE 암호문을 지우지 않고 남겨 두며(보관 상태) 같은 회원 ID 의 재사용을 거부합니다. 시험 계정처럼 같은 ID 를 반복해 쓰려면 보관 상태의 vault 를 영구 삭제해야 하며 `purge` 가 그 일을 합니다. **되돌릴 수 없습니다.**
- 순서: `retire ID` → 회원 계정 삭제(`member-remove`) → `purge ID --plan`(지울 것만 출력, 변경 없음) → `purge ID --yes`. 끝나면 같은 ID 를 다시 발급할 수 있습니다.
- 지우는 순서(`[n/5]` 진행 줄): ① 사전 점검 ② CouchDB DB `vault-<ID>`(+남은 `v_<ID>` 사용자 문서) ③ 폴더 `/srv/<접두어>/vaults/<ID>` ④ 비밀·실행 상태 `/opt/<접두어>/config/vaults/<ID>` ⑤ 레지스트리 항목(**맨 마지막** — 중간에 끊기면 «보관» 항목이 남으므로 같은 명령을 다시 실행). 마지막에 `OK purge <ID>`.
- 거부(rc 1, 한 줄 사유): 보관 상태 아님 · 시스템 회원 계정이 아직 있음 · 데몬 `<접두어>-vault-<ID>` 실행 중 · 폴더·비밀 경로가 «심볼릭 링크 아님·정확히 root/<ID>» 가 아님. `--yes`·`--plan` 둘 다 없거나 잘못된 ID 는 rc 2, 정비 락 사용 중은 rc 75.
- **백업은 건드리지 않습니다**: DR 스냅샷에는 옛 데이터(노트·암호문 포함)가 남아 있을 수 있고, 복원하면 되살아납니다. 완전 삭제가 목적이면 백업 보관 기간을 따로 정리하세요. 정지된 채 남은 컨테이너 `<접두어>-vault-<ID>` 는 지우지 않습니다(다시 발급한 뒤 `enable` 이 이어 씀).
- `purge` 는 **관리자 승인이 필요한 명령**입니다.

### E2EE 암호문 자체를 바꿔야 할 때
암호문(`e2ee-passphrase`)이 유출된 경우에만 필요합니다(접속 비밀번호만 샌 경우 `rotate-credentials` 로 충분). **DB 를 재구축**하고 모든 기기가 «가져오기(fetch)» 로 다시 받아야 해서 자동화하지 않았습니다. 순서: ① 회원에게 알리고 기기 동기화를 끔 → ② `disable ID` 후 vault 폴더·`/opt/<접두어>/config/vaults/<ID>` 를 복사해 백업(서버 폴더가 기준 원본) → ③ 새 무작위 값(24바이트 이상)을 `e2ee-passphrase` 에 씀(0600) → ④ 관리자 자격으로 `vault-<ID>` DB 를 지우고 다시 만들어 `_security`(members=[`v_<ID>`])를 복원 → ⑤ 데몬의 `run/db`·`run/cfg/.synced` 를 지우고 `enable`(폴더를 비운 뒤 DB 에서 다시 받게 하거나, 폴더가 기준이면 위 복원 절의 resync 사용) → ⑥ 모든 기기에서 새 URI 로 연결하며 **로컬 DB 는 버리고 fetch** → ⑦ 옛 URI·암호문 폐기. **이 절차는 시험 환경에서도 끝까지 돌려 보지 않았습니다(확인 못 함)** — 운영 vault 에서 하기 전에 시험 회원으로 먼저 연습하세요.

### `--no-e2ee`
`<접두어>-vault-setup-uri` 는 `--no-e2ee`(E2EE·경로 난독화 끔) 변형을 만들 수 있지만, `member-vault-setup`·`vault-admin`·`vault-deliver` 흐름은 **항상 E2EE 켬**입니다(회원별 «끔» 설정은 구현하지 않음).

## 5. 백업과 복원

### 무엇이 어디에 들어가나 (원본 운영 환경 방식과 다릅니다)
| 대상 | DR 백업(`<접두어>-dr-backup-create`, restic) |
|---|---|
| CouchDB 데이터 `/srv/<접두어>/services/vault/couchdb/data` | ✅ **중지 복사**(1차 rsync 는 실행 중, 2차는 `vault-couchdb` 를 잠깐(보통 수 초) 멈추고) → `vault/couchdb-data/` |
| 레지스트리 `vaults.json` | ✅ `vault/vaults.json` |
| 회원 비밀(CouchDB 비밀번호·**E2EE 암호문**·복구 코드) `/opt/<접두어>/config/vaults/` | ✅ `config-extra/vaults/` |
| URI 암호문 임시 저장 `config/vaults/<ID>/uri-pass.keep` | ❌ **일부러 뺍니다**(config-extra 복사에서 제외, 위 «URI 암호문 임시 저장») |
| 관리자 자격 `env/vault.env` | ✅ `config/env/vault.env`(기존 env 포함 규칙) |
| 회원 노트 폴더 `/srv/<접두어>/vaults/<ID>` | ❌ DB 의 작업 사본이라 넣지 않습니다(복원 뒤 데몬이 DB 에서 다시 만들거나 폴더의 새 파일을 올림). 회원 홈·workspace 백업(`backup-run`)에도 들어가지 않습니다 |

> ⚠ **보안 경계 차이.** 원본 운영 환경은 E2EE 암호문을 DR 과 **다른 저장소**에 따로 두어 «백업 하나로는 복호 불가» 를 지켰습니다. 이 킷은 restic 저장소가 하나이므로 **DB 와 E2EE 암호문이 같은 DR 에 들어갑니다 — DR 백업 하나로 노트를 복호할 수 있습니다.** 이 경우 DR 저장소 암호(`/etc/<접두어>/secrets/restic-repository-password`)가 신뢰 경계입니다. 분리하려면 `dr.conf`·백업 제외 규칙으로 `vaults` 를 빼고 암호문을 별도로 보관해야 하며 이 킷은 그 경로를 제공하지 않습니다.

### 복원 런북 (CouchDB 데이터를 되살릴 때)
이 순서는 `tests/docker/obsidian-restore.sh`(실제 CouchDB, DB 삭제 → 복원 → 파일 일치)가 따르는 순서입니다.

1. 복원할 DR 스냅샷을 임시 폴더로 꺼냅니다(`restic restore … --target /tmp/dr`, [RECOVERY](RECOVERY.md)). 필요한 것: `vault/couchdb-data/`, `vault/vaults.json`, `config-extra/vaults/`, `config/env/vault.env`.
2. 서버에서 비밀·레지스트리가 없으면 `/opt/<접두어>/config/vaults/`, `vaults.json`, `config/env/vault.env`(0600) 를 되돌립니다(**E2EE 암호문과 CouchDB 사용자 비밀번호는 여기에만 있습니다.** 잃으면 DB 를 복호할 수 없습니다).
3. `sudo docker stop vault-couchdb` → 데이터 디렉터리를 복원본으로 교체(`/srv/<접두어>/services/vault/couchdb/data`, 소유자 5984:5984) → `sudo docker start vault-couchdb` 하고 healthy 를 기다립니다(`docker inspect -f '{{.State.Health.Status}}' vault-couchdb`).
4. **`sudo <접두어>-vault-couchdb-init` 를 다시 실행**합니다(CouchDB 설정은 컨테이너·데이터에 따라 사라질 수 있습니다. 멱등).
5. **데몬 재동기화(resync)** — 복원 시점 이후 회원이 폴더에 쓴 파일이 DB 에 올라가야 하는 경우, 재시작만으로는 올라가지 않을 수 있습니다(데몬의 로컬 DB 캐시가 «이미 올렸다» 고 기억). 회원마다:
   ```bash
   sudo docker stop <접두어>-vault-<ID>
   sudo mv /opt/<접두어>/config/vaults/<ID>/run/db /opt/<접두어>/config/vaults/<ID>/run/db.old   # 캐시 초기화. run/cfg/.synced 는 유지
   sudo mkdir /opt/<접두어>/config/vaults/<ID>/run/db && sudo chown <회원uid>:<회원gid> /opt/<접두어>/config/vaults/<ID>/run/db && sudo chmod 700 /opt/<접두어>/config/vaults/<ID>/run/db
   sudo docker start <접두어>-vault-<ID>
   ```
   기동하면 sync → mirror 가 폴더의 새 파일을 DB 로 올립니다. 확인: `sudo <접두어>-vault-admin status <ID>`(마지막 정상 동기화 시각). 옛 `run/db.old` 는 확인 후 지웁니다.
6. 회원 기기는 같은 URI·자격 그대로 이어서 동기화됩니다(자격을 `rotate-credentials` 로 바꿨다면 복원본의 비밀이 최신인지 확인).
7. `sudo <접두어>-doctor` 로 마무리합니다.
- `purge` 한 회원도 복원본에는 남아 있습니다 — 복원 뒤 레지스트리·DB 에 되살아날 수 있으니, 지웠던 ID 는 복원 후 `retire`/`purge` 를 다시 확인하세요(백업은 `purge` 가 건드리지 않습니다).

- 서버 전체를 다른 서버로 옮길 때는 데이터 디렉터리와 `/opt/<접두어>/config/{vaults,vaults.json,env/vault.env}` 를 함께 옮기고, 새 서버에서 모듈을 켠 뒤 3~4 단계를 따릅니다(자세히는 [MIGRATE-LIVE](MIGRATE-LIVE.md)). 켜기 단계는 기존 `vault.env` 를 **덮어쓰지 않습니다**.
- **한 번도 실제 운영 서버의 DR 로 복원해 보지 못했습니다(확인 못 함).** 위 시험은 일회용 CouchDB 에서 한 것입니다.

## 6. 용량·정리
- 주 1회 compaction 타이머는 설치돼 있지만 **켜지 않습니다**: `sudo systemctl enable --now <접두어>-vault-compact.timer`(일요일 03:25, 정비 락이 잡혀 있으면 건너뜀). 수동: `sudo <접두어>-vault-compact`. 사이드카가 회원 폴더 크기를 기록하며 5GB 를 넘으면 `doctor` 가 경고합니다.
- GC(청크 삭제)는 하지 않습니다. compaction 만으로 LiveSync DB 는 많이 줄지 않을 수 있습니다.

## 7. 점검 (`<접두어>-doctor`)
모듈이 켜져 있을 때만: `vault-couchdb` healthy · 무인증 요청 401 · Caddy 에 vault 블록 · (켜진 회원) 데몬 실행·`status.json` 의 `last_sync_ok` 10분 이내 · 충돌·5GB 초과는 **경고**(실패 아님).

## 8. 문제 해결
| 증상 | 확인 |
|---|---|
| 설치 59 단계 «H3 … 401» 경고 | `sudo systemctl restart caddy` 후 다시 점검(관리자 이름 접두어 환경 변수가 caddy 에 안 들어간 상태) |
| 설치 중 «생성기 의존성 준비 실패» | 네트워크(GitHub raw·Docker Hub). 설치는 계속되며 첫 `vault-setup-uri` 실행 때 다시 시도합니다 |
| `enable` 이 «폴더가 비어 있어야» 로 거부 | 첫 enable 은 비어 있어야 합니다. 내용을 확인·이동한 뒤 다시 |
| 데몬은 도는데 동기화 지연 | `vault-admin status ID` 의 `last_sync_ok`, `docker logs <접두어>-vault-<ID>` |
| iOS 에서 한글 이름이 둘로 보임 | NFC/NFD 차이 — 앱 설정의 파일 이름 정규화가 켜져 있는지(URI 는 NFC 로 만들어짐) |
| URI 로 연결했는데 `//vault-…` 404 | 서버 주소 끝의 `/` 중복. 서버 주소는 `https://vault.<도메인>`(끝 슬래시 없음)이어야 합니다 — 원본 운영에서도 폰 실연결은 이 킷 공개 전 확인 대상이었습니다 |

## 9. 핀(고정 버전)과 라이선스
CouchDB `3.5.4`·livesync-cli `1.0.56-cli`·Deno `2.5.6`(생성기용) 이미지는 태그+digest 로, 생성기 파일은 커밋 `GEN_SHA`+sha256 으로 고정합니다(위치는 [PINS](PINS.md) 의 `vault/*`). 올릴 때는 이 순서: 새 digest 를 정하고 → `tests/docker/obsidian-*.sh` 를 VM 에서 모두 통과 → 핀 변경. 업스트림: Apache CouchDB(Apache-2.0) · Self-hosted LiveSync/livesync-cli(MIT) · Deno(MIT) — [THIRD_PARTY](../THIRD_PARTY.md).

## 10. 한계와 확인하지 못한 것
- **arm64**: 실행 시험을 하지 못했습니다(**확인 못 함**). 레지스트리 조회(읽기 전용, 2026-12-17)로 태그 `couchdb:3.5.4`·`denoland/deno:2.5.6`·`livesync-cli:1.0.56-cli` 모두 arm64 매니페스트가 있음만 확인했습니다(핀한 digest 가 같은 인덱스인지는 확인 못 함).
- 실제 Obsidian 앱(폰·PC)과의 연결·양방향 전파, `rotate-credentials` 뒤 옛 기기 차단·새 URI 재연결은 킷 시험에서 **확인 못 함**(합성 클라이언트로만 시험).
- 같은 줄을 두 기기에서 동시에 고치면 조용히 갈라집니다(`conflicts`).
- 웹 관리 화면에는 vault 탭이 없습니다(CLI 만). 단 회원 **최종 삭제** 폼에 «vault 도 함께 영구 삭제» 체크(기본 체크, vault 가 있을 때만 보임)가 있어, 체크하면 회원 삭제 뒤 `purge <ID> --yes` 를 같은 작업에서 이어서 실행합니다(1.15.0 — [INSTALL.md](INSTALL.md) «회원 삭제»).
- `~/vault/.ai-vault/`·`.livesync/` 는 동기화 상태·설정용이며 회원이 지우면 상태 표시가 사라집니다(동기화 자체는 데몬이 계속).
