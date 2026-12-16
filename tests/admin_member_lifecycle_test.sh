#!/usr/bin/env bash
# T10a 회원 삭제 수명주기 CLI(@@PFX@@-member-lifecycle) 시험 — 가짜 root·가짜 member-suspend/archive/remove(호출 기록)만 쓴다. 운영 경로·실제 도구는 건드리지 않는다.
# 시각은 렌더된 도구의 now_ts() 한 줄을 sed 로 고정해 시험한다(운영 코드에 시험 훅 환경변수 없음).
# 실행: bash kit/tests/admin_member_lifecycle_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; R="$T/r"; FR="$T/fr"; rm -rf "$FR"
TOOL="$FR/usr/local/sbin/tst-member-lifecycle"; CL="$FR/calls.log"; FK="$FR/fake"; ST="$FR/var/lib/tst/admin/members"; AR="$FR/srv/tst/archives/members"
mkdir -p "$FK" "$ST" "$AR" "$FR/usr/local/sbin" "$FR/opt/tst/scripts" "$FR/etc/tst" "$FR/srv/tst/users"; : > "$CL"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$FR/usr/local/sbin/tst#g" -e "s#\"/var/lib/tst#\"$FR/var/lib/tst#" \
  -e "s/^NEED_ROOT_UID = 0/NEED_ROOT_UID = $(id -u)/" "$R/host/sbin/tst-member-lifecycle" > "$TOOL"; chmod +x "$TOOL"
# ── 가짜 도구: 호출을 calls.log 에 남기고, 실패·상태는 fake/ 안의 파일로 조절 ──
mkfake(){ sed "s#@FR@#$FR#g" > "$1"; chmod +x "$1"; }
LOGL='printf "%s\n" "$(basename "$0") $*" >> @FR@/calls.log'
mkfake "$FR/usr/local/sbin/tst-member-password" <<EOF
#!/bin/bash
$LOGL
exit 0
EOF
mkfake "$FR/usr/local/sbin/tst-member-suspend" <<EOF
#!/bin/bash
$LOGL
case "\$1" in
  suspend) [ -e @FR@/fake/fail_suspend ] && { echo "boom suspend"; exit 1; }; echo suspended > @FR@/fake/state_\$2; echo "정지 완료";;
  resume) [ -e @FR@/fake/fail_resume ] && exit 1; echo active > @FR@/fake/state_\$2; echo "재개 완료";;
  status) s=\$(cat @FR@/fake/state_\$2 2>/dev/null || echo active); echo "{\"id\":\"\$2\",\"state\":\"\$s\"}";;
esac
exit 0
EOF
mkfake "$FR/usr/local/sbin/tst-member-archive" <<EOF
#!/bin/bash
$LOGL
case "\$1" in
  create) [ -e @FR@/fake/fail_archive ] && { echo "실패: 여유 용량 부족" >&2; exit 1; }; echo "[1/4] 회원 데이터"; echo "성공: \$2-20261101-000000 (123 바이트, 구성요소 2개)";;
  verify) [ -e @FR@/fake/fail_verify ] && { echo "실패: sha256 불일치" >&2; exit 1; }; echo "성공: \$2 검증 통과";;
  delete) echo "삭제: \$2";;
esac
exit 0
EOF
mkfake "$FR/usr/local/sbin/tst-maintenance" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/busy ] && exit 2
exit 0
EOF
mkfake "$FR/opt/tst/scripts/tst-member-remove" <<EOF
#!/bin/bash
$LOGL
[ -e @FR@/fake/fail_remove ] && exit 1
exit 0
EOF
for n in notify-mail onboard-deliver; do mkfake "$FR/usr/local/sbin/tst-$n" <<EOF
#!/bin/bash
$LOGL
cat >> @FR@/fake/notice_$n
echo >> @FR@/fake/notice_$n
[ -e @FR@/fake/fail_notice ] && exit 1
exit 0
EOF
done
for u in bob ra rb rc rd re fa fs ca fd act tk tr tl tn pg bad1 bad2 bad3 sj; do mkdir -p "$FR/srv/tst/users/$u"; done
export PATH="/usr/bin:/bin"
SITE="$FR/etc/tst/site.env"
site(){ printf '%s\n' "$@" > "$SITE"; }       # site.env 다시 쓰기
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"
T0=1800000000; DAY=86400
at(){ sed -i -E "s/^def now_ts\(\).*/def now_ts(): return $1/" "$TOOL"; }
lc(){ OUT=$(python3 -I "$TOOL" "$@" 2>&1); RC=$?; }
calls(){ grep -c "^$1" "$CL" || true; }            # 호출 기록에서 접두어로 줄 수 세기
nrm(){ calls tst-member-remove; }
reset_log(){ : > "$CL"; }
jget(){ python3 -I -c 'import json,sys
try: v=json.load(open(sys.argv[1])).get(sys.argv[2])
except OSError: v=None
print("" if v is None else v)' "$ST/$1.lifecycle.json" "$2"; }
mkjson(){ python3 -I -c 'import json,sys; json.dump(json.loads(sys.argv[2]), open(sys.argv[1],"w"))' "$ST/$1.lifecycle.json" "$2"; }
mkarch(){ mkdir -p "$AR/$1"; printf '{"version":1,"archive":"%s","components":[],"skipped":%s}\n' "$1" "${2:-[]}" > "$AR/$1/MANIFEST.json"; }

nn(){ grep -c "^tst-$1 notice" "$CL" || true; }
export CL FK ST AR TOOL; export -f calls nrm nn jget
echo "== 렌더 결과"
chk "렌더되고 @@ 토큰이 없다" bash -c "[ -x '$R/host/sbin/tst-member-lifecycle' ] && ! grep -q '@@' '$R/host/sbin/tst-member-lifecycle'"
chk "문법(python compile)" python3 -c "import ast;ast.parse(open('$R/host/sbin/tst-member-lifecycle').read())"
chk "운영 코드에 시험 훅 환경변수 없음(os.environ·shell=True 0건)" bash -c "! grep -qE 'os\.environ|shell=True' '$R/host/sbin/tst-member-lifecycle'"
chk "외부 명령은 절대 경로 상수(상수 줄 바깥에서 /usr·/opt 경로 리터럴 없음)" bash -c "[ \"\$(grep -vE '^(SUSPEND|ARCHIVE|REMOVE|MAINTENANCE|NOTIFY_MAIL|MEMBER_PASSWORD|STATE_DIR|ENV_FILE)|^#|ENV = |is_member' '$R/host/sbin/tst-member-lifecycle' | grep -cE '\"/(usr|opt)/')\" = 0 ]"

echo "== request-delete: 순서·인자·delete_after"
at $T0; reset_log; lc request-delete bob
chk "성공(rc 0)" [ $RC = 0 ]
chk "호출 순서: suspend → archive create (그 외 호출 없음)" bash -c "[ \"\$(cat '$CL')\" = \"\$(printf 'tst-member-suspend suspend bob\ntst-member-archive create bob')\" ]"
chk "state=pending_delete · archive 이름 기록" bash -c "[ '$(jget bob state)' = pending_delete ] && [ '$(jget bob archive)' = bob-20261101-000000 ]"
chk "기본 보관 7일: delete_after_ts = 요청 + 7일" [ "$(jget bob delete_after_ts)" = $((T0 + 7*DAY)) ]
chk "requested_at·delete_after 가 ISO 로 기록됨" bash -c "[ '$(jget bob requested_at)' = 2027-01-15T08:00:00Z ] && [ '$(jget bob delete_after)' = 2027-01-22T08:00:00Z ]"
chk "상태 파일 권한 0600·임시 파일 안 남음" bash -c "[ \"\$(stat -c %a '$ST/bob.lifecycle.json')\" = 600 ] && ! ls '$ST' | grep -q tmp"
chk "member-remove 호출 0건" [ "$(nrm)" = 0 ]
lc request-delete bob; chk "이미 삭제 예정이면 다시 요청 거부(rc 2)" [ $RC = 2 ]
site "ADMIN_RETENTION_DAYS=3"; lc request-delete ra; chk "ADMIN_RETENTION_DAYS=3 → 3일" [ "$(jget ra delete_after_ts)" = $((T0 + 3*DAY)) ]
site "ADMIN_RETENTION_DAYS=365"; lc request-delete rb; chk "365(상한) 허용" [ "$(jget rb delete_after_ts)" = $((T0 + 365*DAY)) ]
site "ADMIN_RETENTION_DAYS=400"; lc request-delete rc; chk "400(상한 초과) → 기본 7일" [ "$(jget rc delete_after_ts)" = $((T0 + 7*DAY)) ]
site "ADMIN_RETENTION_DAYS=0"; lc request-delete rd; chk "0(하한 미만) → 기본 7일" [ "$(jget rd delete_after_ts)" = $((T0 + 7*DAY)) ]
site "ADMIN_RETENTION_DAYS=abc"; lc request-delete re; chk "숫자 아님 → 기본 7일" [ "$(jget re delete_after_ts)" = $((T0 + 7*DAY)) ]
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"

echo "== 아카이브 실패 → 정지 유지·오류 기록·재시도"
reset_log; touch "$FK/fail_archive"; lc request-delete fa
chk "비0 종료·이유 출력" bash -c "[ $RC != 0 ] && echo '$OUT' | grep -q '아카이브 실패'"
chk "lifecycle = suspended + last_error, archive 없음" bash -c "[ '$(jget fa state)' = suspended ] && [ -n '$(jget fa last_error)' ] && [ -z '$(jget fa archive)' ]"
chk "정지는 유지(resume 호출 없음)·remove 0건" bash -c "[ \"\$(calls 'tst-member-suspend resume')\" = 0 ] && [ '$(cat "$FK/state_fa")' = suspended ] && [ \"\$(nrm)\" = 0 ]"
rm -f "$FK/fail_archive"; reset_log; lc request-delete fa
chk "재시도 성공 → pending_delete·오류 지움" bash -c "[ $RC = 0 ] && [ '$(jget fa state)' = pending_delete ] && [ -z '$(jget fa last_error)' ]"
touch "$FK/fail_suspend"; reset_log; lc request-delete fs; rm -f "$FK/fail_suspend"
chk "정지 실패 → 아카이브를 만들지 않고 오류 기록(suspended)" bash -c "[ $RC != 0 ] && [ \"\$(calls tst-member-archive)\" = 0 ] && [ '$(jget fs state)' = suspended ] && [ -n '$(jget fs last_error)' ]"

echo "== cancel"
at $T0; lc request-delete ca >/dev/null; mkarch ca-20261101-000000; reset_log; lc cancel ca
chk "resume 호출·state=active" bash -c "[ $RC = 0 ] && [ \"\$(calls 'tst-member-suspend resume ca')\" = 1 ] && [ '$(jget ca state)' = active ]"
chk "아카이브는 지우지 않고 목록에 남음(delete 호출 0·폴더 존재·archive 값 유지)" bash -c "[ \"\$(calls tst-member-archive delete)\" = 0 ] && [ -d '$AR/ca-20261101-000000' ] && [ '$(jget ca archive)' = ca-20261101-000000 ]"
chk "취소 뒤 초기 비밀번호 만료 재점검(member-password expire ca — state 가 active 가 된 뒤 1회)" bash -c "[ \"\$(calls 'tst-member-password expire ca')\" = 1 ]"
reset_log; lc cancel ca; chk "활성 회원 취소는 거부(rc 2)·resume 없음" bash -c "[ $RC = 2 ] && [ \"\$(calls 'tst-member-suspend resume')\" = 0 ]"
reset_log; lc cancel nobody; chk "기록 없는 회원 취소는 거부(rc 2)" [ $RC = 2 ]
lc request-delete fs >/dev/null; reset_log; lc cancel fs
chk "삭제 요청 중 오류로 suspended 된 회원도 취소 가능" bash -c "[ $RC = 0 ] && [ '$(jget fs state)' = active ]"

echo "== final-delete 거부 조건(각각 member-remove 0건)"
site "ADMIN_RETENTION_DAYS=1"; at $T0; lc request-delete fd >/dev/null; ARCH=fd-20261101-000000; mkarch $ARCH; DUE=$((T0 + DAY))
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"
refuse(){ local d="$1"; shift; reset_log; lc final-delete "$@"; chk "$d" bash -c "[ $RC = 2 ] && [ \"\$(nrm)\" = 0 ] && [ '$(jget "${ID_:-fd}" state)' != deleted ]"; }
ID_=act; refuse "pending_delete 가 아닌 회원(기록 없음)" act --archive act-20261101-000000 --confirm act; ID_=
ID_=ca;  refuse "active 로 돌아간 회원" ca --archive ca-20261101-000000 --confirm ca; ID_=
at $DUE
refuse "ARCH 불일치" fd --archive fd-20261101-999999 --confirm fd
refuse "--confirm 불일치" fd --archive $ARCH --confirm bob
at $((T0 + 1000)); refuse "기한 전" fd --archive $ARCH --confirm fd
chk "기한 전 거부 때 verify·remove 호출 없음(값싼 검사가 먼저)" bash -c "[ \"\$(calls tst-member-archive)\" = 0 ] && [ \"\$(nrm)\" = 0 ]"
at $DUE
touch "$FK/fail_verify"; refuse "verify 실패" fd --archive $ARCH --confirm fd; rm -f "$FK/fail_verify"
echo active > "$FK/state_fd"; refuse "회원이 정지 상태가 아님" fd --archive $ARCH --confirm fd; echo suspended > "$FK/state_fd"
touch "$FK/busy"; refuse "정비 락 사용 중" fd --archive $ARCH --confirm fd; rm -f "$FK/busy"
reset_log; lc final-delete fd --archive $ARCH
chk "인자 누락은 사용법 오류(rc 2)" bash -c "[ $RC = 2 ] && [ \"\$(nrm)\" = 0 ]"
echo "== 성공 경로"
mkarch $ARCH '["db: 회원이 소유한 DB 없음"]'; reset_log; lc final-delete fd --archive $ARCH --confirm fd
chk "성공(rc 0)·삭제 완료 출력" bash -c "[ $RC = 0 ] && echo '$OUT' | grep -q '삭제 완료'"
chk "호출 순서: verify → 정지 확인 → 정비 락 확인 → member-remove fd --force" bash -c "[ \"\$(cat '$CL' | tr '\n' '|')\" = 'tst-member-archive verify $ARCH|tst-member-suspend status fd --json|tst-maintenance status|tst-member-remove fd --force|' ]"
chk "아카이브 MANIFEST 의 skipped 경고 출력" bash -c "echo '$OUT' | grep -q '경고: 아카이브에 빠진 항목 1개'"
chk "state=deleted · deleted_at 기록 · 아카이브는 남김" bash -c "[ '$(jget fd state)' = deleted ] && [ -n '$(jget fd deleted_at)' ] && [ -d '$AR/$ARCH' ] && [ \"\$(calls 'tst-member-archive delete')\" = 0 ]"
reset_log; lc final-delete fd --archive $ARCH --confirm fd; chk "이미 deleted 면 다시 거부(rc 2)·remove 0건" bash -c "[ $RC = 2 ] && [ \"\$(nrm)\" = 0 ]"
echo "== member-remove 실패"
site "ADMIN_RETENTION_DAYS=1"; at $T0; lc request-delete ra >/dev/null 2>&1; lc cancel ra >/dev/null; lc request-delete ra >/dev/null; mkarch ra-20261101-000000; at $DUE; touch "$FK/fail_remove"; reset_log
lc final-delete ra --archive ra-20261101-000000 --confirm ra; rm -f "$FK/fail_remove"
chk "실패 시 rc 1·state 를 pending_delete 로 되돌리고 오류 기록(deleted 아님)" bash -c "[ $RC = 1 ] && [ '$(jget ra state)' = pending_delete ] && [ -n '$(jget ra last_error)' ]"
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"

echo "== tick: 알림(1일 전·도래 각 1회)·자동 삭제"
site "ADMIN_RETENTION_DAYS=7" "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"
rm -f "$ST"/*.lifecycle.json   # 앞 절의 회원이 이 절의 알림 횟수를 흐리지 않게
at $T0; lc request-delete tk >/dev/null; mkarch tk-20261101-000000; for n in notify-mail onboard-deliver; do : > "$FK/notice_$n"; done
reset_log; at $((T0 + 3600)); lc tick
chk "기한 6일 이상 남음: 알림 없음" bash -c "[ \"\$(nn notify-mail)\" = 0 ] && [ \"\$(nn onboard-deliver)\" = 0 ]"
reset_log; at $((T0 + 6*DAY + 3600)); lc tick; lc tick
chk "1일 전: 메일 1통·webhook 1건(두 번 tick 해도 반복 없음)" bash -c "[ \"\$(nn notify-mail)\" = 1 ] && [ \"\$(nn onboard-deliver)\" = 1 ]"
chk "메일은 ADMIN_EMAIL 로" grep -q 'tst-notify-mail notice --email ops@example.org' "$CL"
chk "삭제 가능 전: 삭제 표시 없음·remove 0건" bash -c "! echo '$OUT' | grep -q '삭제 가능:' && [ \"\$(nrm)\" = 0 ]"
reset_log; at $((T0 + 7*DAY)); lc tick; lc tick
chk "도래: 메일 1통·webhook 1건 추가(두 번 tick 해도 반복 없음)" bash -c "[ \"\$(nn notify-mail)\" = 1 ] && [ \"\$(nn onboard-deliver)\" = 1 ]"
chk "자동 삭제 기본 꺼짐: remove 0건·«삭제 가능» 표시만" bash -c "[ \"\$(nrm)\" = 0 ] && echo '$OUT' | grep -q '삭제 가능: tk' && [ '$(jget tk state)' = pending_delete ]"
chk "status: due=true·days_left=0" bash -c "python3 -I '$TOOL' status tk --json | python3 -I -c 'import json,sys; m=json.load(sys.stdin)[\"members\"][\"tk\"]; sys.exit(0 if m[\"due\"] is True and m[\"days_left\"]==0 and m[\"state\"]==\"pending_delete\" else 1)'"
chk "알림 문구: 회원 ID·날짜(2027-01-22)만 — 비밀·경로·링크·아카이브 이름 0건" bash -c "cat '$FK/notice_notify-mail' '$FK/notice_onboard-deliver' | grep -q 'tk' && cat '$FK/notice_notify-mail' '$FK/notice_onboard-deliver' | grep -q '2027-01-22' && ! cat '$FK/notice_notify-mail' '$FK/notice_onboard-deliver' '$CL' | grep -qiE 'password|비밀번호|https?://|/srv|/opt|/var|archives|tk-2026|token|secret'"
site "ADMIN_AUTO_DELETE=1" "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"; reset_log; lc tick
chk "ADMIN_AUTO_DELETE=1: 같은 검사 후 member-remove tk --force 1회 → deleted" bash -c "[ \"\$(calls 'tst-member-remove tk --force')\" = 1 ] && [ '$(jget tk state)' = deleted ]"
echo "== 자동 삭제도 검사에 걸리면 지우지 않음"
site "ADMIN_RETENTION_DAYS=1" "ADMIN_AUTO_DELETE=1"; at $T0; lc request-delete tr >/dev/null; mkarch tr-20261101-000000; touch "$FK/fail_verify"; reset_log; at $DUE; lc tick; rm -f "$FK/fail_verify"
chk "verify 실패면 자동 삭제 안 함(remove 0건)·pending_delete 유지" bash -c "[ \"\$(nrm)\" = 0 ] && [ '$(jget tr state)' = pending_delete ] && echo '$OUT' | grep -q '자동 삭제 거부: tr'"
site "ADMIN_AUTO_DELETE=0"
echo "== 알림 채널: 실패 재시도·채널 없음·기한 지난 뒤 첫 관찰"
site "ADMIN_RETENTION_DAYS=7" "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS=screen"
at $T0; lc request-delete tl >/dev/null; mkarch tl-20261101-000000; touch "$FK/fail_notice"; reset_log; at $((T0 + 8*DAY)); lc tick
chk "메일만 설정·전송 실패 → 알림 시도했지만 표시 안 함(다음 tick 재시도)" bash -c "[ \"\$(nn notify-mail)\" = 1 ] && [ \"\$(nn onboard-deliver)\" = 0 ]"
rm -f "$FK/fail_notice"; reset_log; lc tick; lc tick
chk "복구 뒤 1회만 전송(1일 전 알림은 건너뛰고 도래 알림만)" [ "$(nn notify-mail)" = 1 ]
site "MAIL_MODE=none" "ONBOARD_CHANNELS=screen"; at $T0; lc request-delete tn >/dev/null; reset_log; at $((T0 + 8*DAY)); lc tick; lc tick
chk "채널이 없으면 알림 도구를 부르지 않고 반복도 없음" bash -c "[ \"\$(nn notify-mail)\" = 0 ] && [ \"\$(nn onboard-deliver)\" = 0 ] && [ -n '$(python3 -I -c "import json;print(json.load(open('$ST/tn.lifecycle.json'))['notified'].get('due',''))")' ]"

echo "== tick: 삭제 뒤 아카이브 보관(ADMIN_ARCHIVE_KEEP_DAYS)"
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"
TD=$((T0 + 100*DAY)); rm -f "$ST"/*.lifecycle.json
for m in pg pp; do mkarch $m-20261101-000000; mkjson $m "{\"version\":1,\"id\":\"$m\",\"state\":\"deleted\",\"archive\":\"$m-20261101-000000\",\"deleted_ts\":$TD,\"deleted_at\":\"x\",\"notified\":{},\"last_error\":\"\"}"; done
reset_log; at $((TD + 10*DAY)); lc tick
chk "30일 전: 알림도 삭제도 없음" bash -c "[ \"\$(nn notify-mail)\" = 0 ] && [ \"\$(calls 'tst-member-archive delete')\" = 0 ]"
reset_log; at $((TD + 29*DAY + 43200)); lc tick; lc tick
chk "삭제 1일 전: 두 회원 각 1회 알림(메일 2·webhook 2)·아직 삭제 안 함" bash -c "[ \"\$(nn notify-mail)\" = 2 ] && [ \"\$(nn onboard-deliver)\" = 2 ] && [ \"\$(calls 'tst-member-archive delete')\" = 0 ]"
chk "삭제 알림에 아카이브 이름·경로 없음" bash -c "! cat '$FK/notice_notify-mail' | tail -n 4 | grep -qE 'pg-2026|pp-2026|/srv'"
reset_log; at $((TD + 30*DAY)); lc tick; lc tick
chk "30일 경과: 알림 뒤 tick 에서 member-archive delete 각 1회(재실행해도 1회)" bash -c "[ \"\$(calls 'tst-member-archive delete pg-20261101-000000')\" = 1 ] && [ \"\$(calls 'tst-member-archive delete pp-20261101-000000')\" = 1 ] && [ '$(jget pg archive_deleted)' = True ]"
mkjson pq "{\"version\":1,\"id\":\"pq\",\"state\":\"deleted\",\"archive\":\"pq-20261101-000000\",\"deleted_ts\":$TD,\"notified\":{}}"; mkarch pq-20261101-000000
reset_log; at $((TD + 40*DAY)); lc tick
chk "알림 기록이 없던 회원은 첫 tick 에 알리기만 하고 삭제는 다음 tick" bash -c "[ \"\$(calls 'tst-member-archive delete pq')\" = 0 ] && [ \"\$(nn notify-mail)\" = 1 ]"
lc tick; chk "다음 tick 에서 삭제" [ "$(calls 'tst-member-archive delete pq')" = 1 ]
site "ADMIN_ARCHIVE_KEEP_DAYS=2" "MAIL_MODE=none" "ONBOARD_CHANNELS=screen"
mkjson pr "{\"version\":1,\"id\":\"pr\",\"state\":\"deleted\",\"archive\":\"pr-20261101-000000\",\"deleted_ts\":$TD,\"notified\":{\"purge1\":1}}"
reset_log; at $((TD + 2*DAY)); lc tick; chk "ARCHIVE_KEEP_DAYS=2 반영(2일 뒤 삭제)" [ "$(calls 'tst-member-archive delete pr')" = 1 ]
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"

echo "== 깨진·알 수 없는 lifecycle 파일"
printf '{not json' > "$ST/bad1.lifecycle.json"
mkjson bad2 '{"version":1,"id":"bad2","state":"exploding","archive":"bad2-20261101-000000","delete_after_ts":1}'
mkjson bad3 '{"version":1,"id":"somebody","state":"pending_delete","archive":"bad3-20261101-000000","delete_after_ts":1}'
for u in bad1 bad2 bad3; do
  reset_log; lc final-delete $u --archive $u-20261101-000000 --confirm $u; r1=$RC
  lc cancel $u; r2=$RC; lc request-delete $u; r3=$RC
  chk "$u: final-delete·cancel·request-delete 모두 거부(rc 2)·외부 호출 0건" bash -c "[ $r1 = 2 ] && [ $r2 = 2 ] && [ $r3 = 2 ] && [ ! -s '$CL' ]"
done
reset_log; at $DUE; lc tick
chk "tick 은 깨진 파일을 건너뛰고(알림·삭제 없음) 다른 회원 처리를 계속" bash -c "echo '$OUT' | grep -q '건너뜀: bad1' && echo '$OUT' | grep -q '건너뜀: bad2' && [ \"\$(nrm)\" = 0 ]"
lc status --json
chk "status --json: 깨진 파일은 state=unknown·오류 문구(한 줄 JSON)" bash -c "echo '$OUT' | python3 -I -c 'import json,sys; t=sys.stdin.read(); assert t.count(chr(10))==1; m=json.loads(t)[\"members\"]; sys.exit(0 if m[\"bad1\"][\"state\"]==\"unknown\" and m[\"bad2\"][\"state\"]==\"unknown\" and m[\"bad3\"][\"state\"]==\"unknown\" and m[\"bad1\"][\"last_error\"] else 1)'"
chk "깨진 파일은 그대로(덮어쓰지 않음)" [ "$(cat "$ST/bad1.lifecycle.json")" = '{not json' ]

echo "== status 내용"
at $T0; lc status sj --json; chk "기록 없는 회원: state=none" bash -c "echo '$OUT' | grep -q '\"state\":\"none\"'"
lc request-delete sj >/dev/null; at $((T0 + 2*DAY)); lc status sj --json
chk "필드: retention_days·state·delete_after·days_left(5)·due(false)·archive·suspend_state(suspended)·last_error" bash -c "echo '$OUT' | python3 -I -c 'import json,sys; m=json.load(sys.stdin)[\"members\"][\"sj\"]; k=[\"retention_days\",\"state\",\"delete_after\",\"days_left\",\"due\",\"archive\",\"suspend_state\",\"last_error\"]; sys.exit(0 if all(x in m for x in k) and m[\"days_left\"]==5 and m[\"due\"] is False and m[\"suspend_state\"]==\"suspended\" and m[\"archive\"]==\"sj-20261101-000000\" else 1)'"
site "ADMIN_RETENTION_DAYS=12"; lc status sj --json
chk "retention_days = 설정값(최상위·레코드 모두, 12)·members 는 ID 별 객체" bash -c "echo '$OUT' | python3 -I -c 'import json,sys; j=json.load(sys.stdin); sys.exit(0 if j[\"retention_days\"]==12 and j[\"members\"][\"sj\"][\"retention_days\"]==12 else 1)'"
site "ADMIN_EMAIL=ops@example.org" "MAIL_MODE=smtp" "ONBOARD_CHANNELS='screen webhook'"
lc status sj; chk "사람용 출력에 상태·삭제 가능일·아카이브" bash -c "echo '$OUT' | grep -q 'sj: pending_delete' && echo '$OUT' | grep -q '삭제 가능일 2027-01-22'"

echo "== 잘못된 ID·주입 문자열(외부 호출 0건)"
reset_log; bad=0
for id in 'Bob' 'a' 'x;rm -rf /' '../etc' 'a b' '$(id)' '`id`' 'bob
rm' "bob'" '-x' ''; do
  for c in request-delete cancel status; do lc $c "$id"; [ $RC = 2 ] || { bad=1; echo "    rc=$RC: $c [$id]"; }; done
  lc final-delete "$id" --archive bob-20261101-000000 --confirm "$id"; [ $RC = 2 ] || { bad=1; echo "    rc=$RC: final-delete [$id]"; }
done
chk "모든 잘못된 ID 가 rc 2" [ $bad = 0 ]
lc final-delete bob --archive '../../x' --confirm bob; r1=$RC; lc final-delete bob --archive 'bob-20261101-000000;id' --confirm bob; r2=$RC
chk "잘못된 ARCH 형식 거부(rc 2)" [ "$r1$r2" = 22 ]
lc request-delete ghost; chk "존재하지 않는 회원 거부(rc 2)" [ $RC = 2 ]
lc frobnicate; r1=$RC; lc; r2=$RC; lc tick extra; r3=$RC
chk "알 수 없는 서브커맨드·인자 거부(rc 2)" [ "$r1$r2$r3" = 222 ]
chk "위 모든 거부 동안 외부 도구 호출 0건" bash -c "[ ! -s '$CL' ]"

echo "== 동시 실행 방지"
( exec 9>"$ST/lifecycle.lock"; flock -n 9 && sleep 3 ) & sleep 0.5
lc request-delete bob; r1=$RC; lc tick; r2=$RC; wait
chk "락이 잡혀 있으면 request-delete rc 75·tick 은 조용히 건너뜀(rc 0)" [ "$r1$r2" = 750 ]

echo "== 비밀·경로 누출"
chk "가짜 root 의 모든 알림·기록에 비밀 형태 문자열 0건" bash -c "! grep -rqiE 'password=|passwd|bearer|token=' '$FK' '$CL' '$ST'"
finish
