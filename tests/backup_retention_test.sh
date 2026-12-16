#!/usr/bin/env bash
# 백업 보관(retention) 시험 — 실제 렌더된 <접두어>-backup-retention·backup-run 을 가짜 root·가짜 restic(호출 인자를 기록하고 스냅샷 목록을 흉내)으로 돌린다.
# 가짜 restic 은 restic 의 «묶음(group-by)» 동작도 흉내 낸다: --group-by '' 가 없으면 스냅샷마다 따로 묶여 --keep-last 가 전부 보존한다(실제 restic 기본값 host,paths 와 DR 경로가 매번 달라지는 점).
# 실제 restic 으로 오래된 스냅샷이 지워지는지는 VM 에서만 확인할 수 있다. 실행: bash kit/tests/backup_retention_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
SBIN="$FR/usr/local/sbin"; FK="$FR/fake"; RL="$FR/restic.log"; SITE="$FR/etc/tst/site.env"; PASSF="$FR/etc/tst/secrets/restic-repository-password"
ST="$FR/var/lib/tst/backup-retention.status"; LASTST="$FR/var/lib/tst/backup-last.status"
mkdir -p "$FK" "$FR/var/lib/tst" "$FR/var/log" "$FR/var/lock" "$FR/etc/tst/secrets" "$FR/srv/tst/backups/restic" "$FR/empty"
touch "$FR/srv/tst/backups/restic/config"; echo SECRETPW > "$PASSF"
cp "$R/host/scripts/tst-maint-lib.sh" "$FR/opt/tst/scripts/"
# 경로 치환(f"/srv/{PFX}…" 형태 포함)·root 확인 제거·PATH 를 가짜 bin 으로 한정
mk_tool(){ sed -E -e "s#f\"/(srv|etc|var/lib|run)/\{PFX\}#f\"$FR/\1/{PFX}#g" -e 's/os\.geteuid\(\) != 0/False/' -e "s#\"PATH\": \"[^\"]*\"#\"PATH\": \"$2\"#" "$R/host/sbin/tst-backup-retention" > "$1"; chmod +x "$1"; }
mk_tool "$SBIN/tst-backup-retention" "$FR/bin"; mk_tool "$FR/tool-norestic" "$FR/empty"
TOOL="$SBIN/tst-backup-retention"
cat > "$FR/bin/restic" <<'PY'
#!/usr/bin/env python3
import sys, os, json
a = sys.argv[1:]; fk = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fake")
sys.stderr.write("repository 1a2b3c4d opened (version 2, compression level auto)\n")   # 실제 restic 은 stderr 에 이 안내 줄을 낸다 — stdout 의 JSON 에 섞이면 안 된다(VM 실측에서 발견)
open(os.path.join(fk, "..", "restic.log"), "a").write("restic " + " ".join("'%s'" % x if x == "" else x for x in a) + " PASSFILE=" + os.environ.get("RESTIC_PASSWORD_FILE", "") + "\n")
def opt(n, d=None): return a[a.index(n) + 1] if n in a else d
snaps = [dict(zip(("id", "age", "tag"), l.split())) for l in open(fk + "/snaps") if l.strip()]
tag = opt("--tag"); sel = [s for s in snaps if s["tag"] == tag] if tag else snaps
if a[0] == "snapshots": print(json.dumps([{"short_id": s["id"], "tags": [s["tag"]]} for s in sel])); sys.exit(0)
if a[0] == "forget":
    if os.path.exists(fk + "/fail_forget"): print("Fatal: unable to open password file " + os.environ["RESTIC_PASSWORD_FILE"], file=sys.stderr); sys.exit(1)
    days = int(opt("--keep-within").rstrip("d")); last = int(opt("--keep-last"))
    groups = [sel] if opt("--group-by") == "" and "--group-by" in a else [[s] for s in sel]
    res = []
    for g in groups:
        g = sorted(g, key=lambda s: float(s["age"])); newest = float(g[0]["age"])
        keep = [s for i, s in enumerate(g) if i < last or float(s["age"]) - newest <= days]
        res.append({"keep": keep, "remove": [s for s in g if s not in keep] or None})
    if "--dry-run" in a: print(json.dumps(res)); sys.exit(0)
    gone = {s["id"] for g in res for s in (g["remove"] or [])}
    open(fk + "/snaps", "w").write("".join("%s %s %s\n" % (s["id"], s["age"], s["tag"]) for s in snaps if s["id"] not in gone)); sys.exit(0)
sys.exit(0)
PY
sed -i "1s#.*#!$(command -v python3)#" "$FR/bin/restic"; sed -i '1s#^!#\#!#' "$FR/bin/restic"; chmod +x "$FR/bin/restic"
# 스냅샷: DR 태그 6개(나이 일 단위 0·10·20·40·50·60) + 다른 태그(이미지) 2개(오래됨)
reset_snaps(){ printf 's0 0 tst-dr\ns1 10 tst-dr\ns2 20 tst-dr\ns3 40 tst-dr\ns4 50 tst-dr\ns5 60 tst-dr\nimg1 90 tst-img\nimg2 100 tst-img\n' > "$FK/snaps"; : > "$RL"; rm -f "$FK/fail_forget" "$ST"; }
printf 'BRAND=x\nDOMAIN=example.org\n' > "$SITE"; chmod 0640 "$SITE"
reset_snaps
cnt(){ grep -c "^s[0-9]" "$FK/snaps"; }; export -f cnt; export FK
OUT="$FR/o"; rc(){ "$@" > "$OUT" 2>&1; echo $?; }

echo "== 기본값·설정값·범위"
chk "기본 30일(status)" bash -c "'$TOOL' status | grep -q '보관 일수: 30일(기본값)'"
chk "status --json 은 days=30 source=기본값 snapshots=6(다른 태그 제외)" bash -c "'$TOOL' status --json | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d[\"days\"]==30 and d[\"source\"]==\"기본값\" and d[\"snapshots\"]==6 and d[\"last\"] is None,d'"
echo 'BACKUP_RETENTION_DAYS=45' >> "$SITE"
chk "site.env 설정값 45 를 읽음" bash -c "'$TOOL' status | grep -q '보관 일수: 45일(site.env)'"
for bad in 6 3651 abc 0 -5 '' 7.5; do chk "set '$bad' 거부(rc 2)·site.env 불변" bash -c "[ \$('$TOOL' set '$bad' >/dev/null 2>&1; echo \$?) = 2 ] && grep -q '^BACKUP_RETENTION_DAYS=45\$' '$SITE'"; done
chk "plan 3651 거부(rc 2)" bash -c "[ \$('$TOOL' plan 3651 >/dev/null 2>&1; echo \$?) = 2 ]"
chk "사용법 오류 rc 2" bash -c "[ \$('$TOOL' bogus >/dev/null 2>&1; echo \$?) = 2 ] && [ \$('$TOOL' run extra >/dev/null 2>&1; echo \$?) = 2 ]"
sed -i '/^BACKUP_RETENTION_DAYS=/d' "$SITE"

echo "== plan — dry-run 만, 아무것도 지우지 않음"
: > "$RL"; r=$(rc "$TOOL" plan 30)
chk "plan 30 rc 0" [ "$r" = 0 ]
chk "plan 30: 지워질 3개(40·50·60일 전)·남을 3개" grep -q '지워질 것 3개 · 남을 것 3개' "$OUT"
chk "plan: 용량은 «추정 불가»" grep -q '추정 불가' "$OUT"
chk "plan 은 forget --dry-run 만(--prune 없음)·스냅샷 목록은 그대로" bash -c "grep -q 'forget --tag tst-dr --group-by '\"''\"' --keep-within 30d --keep-last 3 --dry-run --json' '$RL' && ! grep -q -- '--prune' '$RL' && [ \$(cnt) = 6 ]"
chk "plan 10(최소 3개 보호): 지워질 것 3개가 아니라 keep-last 로 3개 남음" bash -c "'$TOOL' plan 10 --json | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d[\"remove\"]==3 and d[\"keep\"]==3 and d[\"estimate\"] is None,d'"
chk "plan 7(0일 전 최신 기준 7일): 5개 지움·1+최소3 → 남을 3개" bash -c "'$TOOL' plan 7 --json | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d[\"remove\"]==3 and d[\"keep\"]==3,d'"
chk "plan 3650: 지울 것 0" bash -c "'$TOOL' plan 3650 --json | python3 -c 'import json,sys;d=json.load(sys.stdin);assert d[\"remove\"]==0 and d[\"keep\"]==6,d'"

echo "== run — 정확한 인자, 해당 태그에만"
: > "$RL"; r=$(rc "$TOOL" run)
chk "run rc 0·결과 문구" bash -c "[ '$r' = 0 ] && grep -q '지운 스냅샷 3개 · 남은 스냅샷 3개' '$OUT'"
chk "forget 호출이 정확히 --tag tst-dr --group-by '' --keep-within 30d --keep-last 3 --prune" bash -c "[ \$(grep -c '^restic forget' '$RL') = 1 ] && grep -q \"^restic forget --tag tst-dr --group-by '' --keep-within 30d --keep-last 3 --prune PASSFILE=\" '$RL'"
chk "다른 태그 인자·--tag 는 한 번뿐" bash -c "[ \$(grep '^restic forget' '$RL' | grep -o -- '--tag' | wc -l) = 1 ] && ! grep -q 'tst-img' '$RL'"
chk "지운 것은 DR 3개뿐·이미지 태그 2개는 그대로" bash -c "[ \$(cnt) = 3 ] && [ \$(grep -c '^img' '$FK/snaps') = 2 ]"
chk "결과 파일 result=OK removed=3 kept=3" bash -c "grep -q '^result=OK' '$ST' && grep -q '^removed=3' '$ST' && grep -q '^kept=3' '$ST'"
chk "status 가 마지막 정리 결과를 보여 줌" bash -c "'$TOOL' status | grep -q '마지막 정리: OK'"
chk "암호 파일 경로·내용은 어떤 출력·결과 파일에도 없음" bash -c "! grep -rq -e '$PASSF' -e SECRETPW '$OUT' '$ST' && ! '$TOOL' status | grep -q -e restic-repository-password -e SECRETPW && ! '$TOOL' plan 30 | grep -q restic-repository-password"
chk "암호는 RESTIC_PASSWORD_FILE 경로로만 전달" bash -c "grep -q \"PASSFILE=$PASSF\$\" '$RL'"
reset_snaps; echo 'BACKUP_RETENTION_DAYS=7' >> "$SITE"; : > "$RL"; "$TOOL" run >/dev/null 2>&1
chk "설정 7일이면 --keep-within 7d, 백업이 멈춰도(전부 오래됨) 최소 3개 남음" bash -c "grep -q -- '--keep-within 7d --keep-last 3 --prune' '$RL' && [ \$(cnt) = 3 ]"
printf 's0 200 tst-dr\ns1 210 tst-dr\ns2 220 tst-dr\ns3 230 tst-dr\ns4 240 tst-dr\n' > "$FK/snaps"; "$TOOL" run >/dev/null 2>&1
chk "모든 스냅샷이 7일보다 훨씬 오래돼도 최신 기준·최소 3개 보호(전부 안 지워짐)" bash -c "[ \$(cnt) = 3 ]"
sed -i '/^BACKUP_RETENTION_DAYS=/d' "$SITE"
printf '' > "$FK/snaps"; : > "$RL"; r=$(rc "$TOOL" run)
chk "스냅샷이 없으면 forget 을 부르지 않고 성공" bash -c "[ '$r' = 0 ] && ! grep -q '^restic forget' '$RL'"

echo "== 실패·락·restic 없음"
reset_snaps; touch "$FK/fail_forget"; r=$(rc "$TOOL" run)
chk "forget 실패: rc 1·결과 파일 FAIL·스냅샷 그대로" bash -c "[ '$r' = 1 ] && grep -q '^result=FAIL' '$ST' && [ \$(cnt) = 6 ]"
chk "restic 오류 메시지의 암호 파일 경로가 가려짐" bash -c "! grep -q '$PASSF' '$OUT' '$ST' && grep -q '<암호 파일>' '$OUT'"
rm -f "$FK/fail_forget"
( flock -n 9 && echo "backup-run pid=1 since=x" >&9 && sleep 4 ) 9>"$FR/run/tst-maintenance.lock" & sleep 1
reset_snaps; r=$(rc "$TOOL" run)
chk "정비 락을 다른 작업이 잡고 있으면 run 거부(rc 75)·아무것도 안 지움" bash -c "[ '$r' = 75 ] && grep -q '다른 정비 작업이 실행 중' '$OUT' && [ \$(cnt) = 6 ] && ! grep -q '^restic forget' '$RL'"
chk "락 중에도 status·plan 은 막히지 않음(읽기 전용)" bash -c "'$TOOL' status >/dev/null && '$TOOL' plan 30 >/dev/null"
wait
r=$(TST_MAINT_HELD=backup-run rc "$TOOL" run)
chk "상위 작업이 락을 쥔 채 부르면(재진입 환경변수) 다시 잡지 않고 실행" bash -c "[ '$r' = 0 ]"
reset_snaps; r=$(rc "$FR/tool-norestic" run)
chk "restic 없음: rc 1·명확한 메시지" bash -c "[ '$r' = 1 ] && grep -q 'restic 이 없습니다' '$OUT'"
mv "$FR/srv/tst/backups/restic/config" "$FR/cfg.keep"; r=$(rc "$TOOL" run)
chk "저장소 없음: rc 1·명확한 메시지" bash -c "[ '$r' = 1 ] && grep -q '저장소 또는 암호 파일이 없습니다' '$OUT'"
chk "저장소 없어도 status 는 rc 0 으로 문제를 알림" bash -c "'$TOOL' status | grep -q '확인 못 함'"
mv "$FR/cfg.keep" "$FR/srv/tst/backups/restic/config"

echo "== set — site.env 백업·원자 갱신"
reset_snaps; r=$(rc "$TOOL" set 38 --plan)
chk "set --plan: 미리보기만·site.env 불변·백업본 없음" bash -c "[ '$r' = 0 ] && ! grep -q BACKUP_RETENTION '$SITE' && ! ls '$SITE'.bak.* >/dev/null 2>&1 && grep -q '지워질 것' '$OUT'"
r=$(rc "$TOOL" set 38)
chk "set 38: plan 결과를 먼저 출력하고 키를 추가" bash -c "[ '$r' = 0 ] && grep -q '지워질 것' '$OUT' && grep -q '^BACKUP_RETENTION_DAYS=38\$' '$SITE' && grep -q '^BRAND=x' '$SITE'"
chk "백업본 .bak.<날짜> 에 원래 내용(키 없음)" bash -c "f=\$(ls '$SITE'.bak.* | head -1); grep -q '^BRAND=x' \"\$f\" && ! grep -q BACKUP_RETENTION \"\$f\""
chk "site.env 권한(0640) 유지·임시 파일 안 남음" bash -c "[ \$(stat -c %a '$SITE') = 640 ] && [ -z \"\$(ls '$FR/etc/tst' | grep -e '^\.tmp-')\" ] && [ -z \"\$(ls -A '$FR/etc/tst' | grep -e '^\.tmp-')\" ]"
chk "set 은 스냅샷을 지우지 않음(설정만)" bash -c "[ \$(cnt) = 6 ] && ! grep -q -- '--prune' '$RL'"
sleep 1; r=$(rc "$TOOL" set 60)
chk "set 60: 기존 키를 한 줄로 교체(중복 없음)" bash -c "[ '$r' = 0 ] && [ \$(grep -c '^BACKUP_RETENTION_DAYS=' '$SITE') = 1 ] && grep -q '^BACKUP_RETENTION_DAYS=60\$' '$SITE'"
chk "status 가 60일(site.env)" bash -c "'$TOOL' status | grep -q '보관 일수: 60일(site.env)'"
sed -i '/^BACKUP_RETENTION_DAYS=/d' "$SITE"

echo "== backup-run 연동"
BR="$SBIN/tst-backup-run"
sed -E -e "s#/(opt|srv|run|etc)/tst#$FR/\1/tst#g" -e "s#/usr/local/sbin/tst#$SBIN/tst#g" -e "s#/var/(lib|log|lock)/#$FR/var/\1/#g" -e 's/\[ "\$\(id -u\)" -eq 0 \]/true/' "$R/host/sbin/tst-backup-run" > "$BR"; chmod +x "$BR"
sed -i -e "s#/run/tst-maintenance.lock#$FR/run/tst-maintenance.lock#" "$FR/opt/tst/scripts/tst-maint-lib.sh"
mkdir -p "$FR/var/lib/tst"
printf '#!/bin/bash\necho DR-BACKUP >> %s\n[ -e %s/fail_dr ] && exit 1; exit 0\n' "$RL" "$FK" > "$SBIN/tst-dr-backup-create"
printf '#!/bin/bash\necho IMAGE-ARCHIVE >> %s\nexit 0\n' "$RL" > "$SBIN/tst-image-archive-create"
chmod +x "$SBIN/tst-dr-backup-create" "$SBIN/tst-image-archive-create"
# 기존 형식의 상태 파일 키 6개
KEYS='result failed_step started finished images drive'
reset_snaps; r=$(rc "$BR" --images)
chk "DR 성공 → 보관 정리 실행(DR 뒤, 이미지 앞)" bash -c "[ '$r' = 0 ] && [ \"\$(grep -o -e '^DR-BACKUP' -e '^restic forget' -e '^IMAGE-ARCHIVE' '$RL' | tr '\n' ',')\" = 'DR-BACKUP,restic forget,IMAGE-ARCHIVE,' ]"
chk "정리가 실제로 적용됨(DR 3개 남음)·결과 파일 OK" bash -c "[ \$(cnt) = 3 ] && grep -q '^result=OK' '$ST'"
chk "backup-last.status 는 기존 키 6개 그대로(새 키 없음)·result=PASS" bash -c "[ \"\$(cut -d= -f1 '$LASTST' | tr '\n' ' ')\" = 'result failed_step started finished images drive ' ] && grep -q '^result=PASS' '$LASTST'"
reset_snaps; touch "$FK/fail_forget"; r=$(rc "$BR" --images)
chk "정리 실패해도 백업은 PASS(rc 0)·이미지 단계는 계속·경고 한 줄" bash -c "[ '$r' = 0 ] && grep -q '^RESULT: PASS' '$OUT' && grep -q IMAGE-ARCHIVE '$RL' && grep -q '보관 정리 실패' '$OUT'"
chk "정리 실패는 retention 상태 파일에만 FAIL·backup-last.status 는 PASS 와 6키" bash -c "grep -q '^result=FAIL' '$ST' && grep -q '^result=PASS' '$LASTST' && [ \$(wc -l < '$LASTST') = 6 ]"
rm -f "$FK/fail_forget"; reset_snaps; touch "$FK/fail_dr"; r=$(rc "$BR")
chk "DR 실패 → 보관 정리를 부르지 않음(forget 없음)·결과 FAIL" bash -c "[ '$r' != 0 ] && grep -q '^RESULT: FAIL' '$OUT' && ! grep -q '^restic' '$RL' && [ \$(cnt) = 6 ] && grep -q '^result=FAIL' '$LASTST'"
rm -f "$FK/fail_dr"
rm -f "$SBIN/tst-backup-retention"; reset_snaps; r=$(rc "$BR")
chk "보관 도구가 없어도(옛 설치) 백업은 PASS" bash -c "[ '$r' = 0 ] && grep -q '^result=PASS' '$LASTST'"
echo "== doctor 항목(해당 블록만 잘라 시험)"
sed -n '/^if has backup && \[ -x "\/usr\/local\/sbin\/\$PFX-backup-retention" \]/,/^fi$/p' "$R/host/sbin/tst-doctor" | sed "s#/usr/local/sbin/#$SBIN/#g" > "$FR/doc.sh"
chk "doctor 에 보관 블록이 있음" [ -s "$FR/doc.sh" ]
mk_tool "$SBIN/tst-backup-retention" "$FR/bin"; reset_snaps
dr(){ ( PFX=tst; MODULES=backup; has(){ case " $MODULES " in *" $1 "*) return 0;; esac; return 1; }; pass(){ echo "성공: $*"; }; wrn(){ echo "경고: $*"; }; . "$FR/doc.sh" ) 2>&1; }
chk "doctor: 보관 일수·스냅샷 수·정리 기록 없음 표시(경고 없음)" bash -c "$(declare -f dr); PFX=tst; FR='$FR'; dr | grep -q '성공: 백업 보관 30일(기본값)·최소 3개 보존·스냅샷 6개·정리 기록 없음' && ! dr | grep -q 경고"
"$TOOL" run >/dev/null 2>&1; chk "doctor: 정리 성공 기록 표시" bash -c "$(declare -f dr); FR='$FR'; dr | grep -q '마지막 정리 OK'"
printf 'result=FAIL\nerror=x\n' > "$ST"; chk "doctor: 마지막 정리 FAIL 이면 경고" bash -c "$(declare -f dr); FR='$FR'; dr | grep -q '^경고: 마지막 백업 보관 정리가 실패'"
chk "doctor 블록은 읽기 전용(status 만 호출·forget 없음)" bash -c "! grep -q 'backup-retention\\\" *run' '$FR/doc.sh' && ! grep -q -- '--prune' '$FR/doc.sh'"
chk "렌더 결과에 조직 이름·미치환 토큰 없음" bash -c "! grep -n '@@' '$R/host/sbin/tst-backup-retention' '$R/host/sbin/tst-backup-run'"
finish
