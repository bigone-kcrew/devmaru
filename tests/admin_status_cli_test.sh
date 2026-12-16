#!/usr/bin/env bash
# 번들 4 새 CLI 시험 — @@PFX@@-status-collect · @@PFX@@-member-db-info. 가짜 root·가짜 docker(호출 기록)만 쓴다. 운영 경로·실제 docker 는 건드리지 않는다.
# 실행: bash kit/tests/admin_status_cli_test.sh
set -uo pipefail
source "$(dirname "$0")/admin_fake_lib.sh"
build_render "$T/r"; new_root "$T/r" "$T/fr"
FK="$FR/fake"; CL="$FR/calls.log"; mkdir -p "$FK" "$FR/var/lib/tst" "$FR/srv/tst/users/alice" "$FR/srv/tst/users/bob-x" "$FR/srv/tst/users/ghosty"
rm -rf "$FR/srv/tst/users/ghosty"
SC="$FR/usr/local/sbin/tst-status-collect"; DI="$FR/usr/local/sbin/tst-member-db-info"
SECRET="FAKEENVSECRET$(printf 'x%.0s' 1 2 3 4)"      # 쪼갠 가짜 비밀(전체 inspect·logs·exec 를 부르면 이 값이 새어 나온다)
PW="Zq9fakePwNotReal$(printf 'k%.0s' 1 2 3 4 5 6)"
sed -E -e "s#DOCKER = \"/usr/bin/docker\"#DOCKER = \"$FR/bin/docker\"#" -e "s#SRV_PATH, ROOT_PATH = \"/srv\", \"/\"#SRV_PATH, ROOT_PATH = \"$FR/srv\", \"$FR/srv\"#" \
  -e "s#/var/lib/tst/backup-last.status#$FR/var/lib/tst/backup-last.status#" -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-status-collect" > "$SC"
sed -E -e "s#DOCKER, PG = \"/usr/bin/docker\", \"postgres\"#DOCKER, PG = \"$FR/bin/docker\", \"postgres\"#" -e "s#USERS_ROOT = \"/srv/tst/users\"#USERS_ROOT = \"$FR/srv/tst/users\"#" \
  -e 's/if os\.geteuid\(\) != 0:/if False:/' "$R/host/sbin/tst-member-db-info" > "$DI"
chmod +x "$SC" "$DI"
chk "렌더된 두 CLI 에 @@ 토큰이 남지 않음·문법 통과" bash -c "! grep -q '@@' '$R/host/sbin/tst-status-collect' '$R/host/sbin/tst-member-db-info' && python3 -c \"import ast;[ast.parse(open(f).read()) for f in ('$R/host/sbin/tst-status-collect','$R/host/sbin/tst-member-db-info')]\""
chk "시험 훅·환경변수 읽기 없음(os.environ·getenv 가 없다)" bash -c "! grep -qE 'os\.environ|getenv' '$R/host/sbin/tst-status-collect' '$R/host/sbin/tst-member-db-info' && ! grep -q 'shell=True' '$R/host/sbin/tst-status-collect' '$R/host/sbin/tst-member-db-info'"
# 가짜 docker: 필드 지정 호출에만 답한다. 전체 inspect·logs·exec 는 비밀을 «출력»한다(불리면 시험이 잡는다)
cat > "$FR/bin/docker" <<EOF2
#!/bin/bash
echo "\$*" >> "$CL"
[ -e "$FK/stdin" ] || :
case "\$1" in
  ps) [ -e "$FK/psfail" ] && exit 1; [[ "\$*" == *--format* ]] || exit 1; cat "$FK/ps";;
  inspect)
    if [ "\$2" = -f ] && [ \$# = 4 ]; then
      case "\$3" in
        *Health*) [ -e "$FK/health_\$4" ] && cat "$FK/health_\$4" || echo "none 0 false";;
        *StartedAt*) [ -e "$FK/start_\$4" ] && cat "$FK/start_\$4" || echo "0001-01-01T00:00:00Z";;
        *) exit 1;;
      esac
    else echo '[{"Config":{"Env":["DB_SECRET=$SECRET"]}}]'; fi;;
  logs|exec)
    if [ "\$1" = exec ] && [ "\$2" = -i ] && [ "\$3" = postgres ]; then
      cat > "$FK/stdin"; [ -e "$FK/pgfail" ] && exit 1; [ -e "$FK/pgjunk" ] && { echo "WARNING: 가짜 이상한 줄"; exit 0; }
      case " \$* " in *" id=alice "*) cat "$FK/pgrows";; *) ;; esac
    else echo "DB_SECRET=$SECRET"; fi;;
esac
exit 0
EOF2
chmod +x "$FR/bin/docker"
TAB=$'\t'
cat > "$FK/ps" <<EOF2
postgres${TAB}running${TAB}Up 2 hours (healthy)${TAB}pg:16
kordoc${TAB}running${TAB}Up 5 minutes (unhealthy)${TAB}kordoc:4.1
sftpgo${TAB}exited${TAB}Exited (1) 3 hours ago${TAB}sftpgo:2
dev-alice${TAB}running${TAB}Up 3 days${TAB}dev:1
dev-bob-x${TAB}exited${TAB}Exited (0) 1 day ago${TAB}dev:1
bad line without tabs
EOF2
echo "healthy 0 false" > "$FK/health_postgres"; echo "unhealthy 7 true" > "$FK/health_kordoc"; echo "none 1 false" > "$FK/health_sftpgo"
echo "2026-11-20T03:04:05.123456789Z" > "$FK/start_dev-alice"
printf 'result=FAIL\nfailed_step=Image archive\nstarted=2026-11-01T01:00:00Z\nfinished=2026-11-01T01:30:00Z\nimages=1\ndrive=0\nrestic_repo_password=%s\nrepo=/srv/tst/backups/restic\n' "$PW" > "$FR/var/lib/tst/backup-last.status"
: > "$CL"; OUT="$("$SC" --json 2>"$T/err")"; RC=$?
echo "== status-collect"
chk "정상 실행 rc 0·JSON" bash -c "[ $RC = 0 ] && echo '$OUT' | python3 -c 'import json,sys;json.load(sys.stdin)'"
J() { python3 -c "import json,sys;d=json.loads(sys.argv[1]);print(eval(sys.argv[2]))" "$OUT" "$1"; }
chk "서비스 3개(dev-* 제외)·이름 순서 유지" [ "$(J "','.join(s['name'] for s in d['services'])")" = "postgres,kordoc,sftpgo" ]
chk "헬스·재시작·OOM 파싱(kordoc unhealthy 7 oom)" [ "$(J "[(s['health'],s['restarts'],s['oom']) for s in d['services'] if s['name']=='kordoc'][0]")" = "('unhealthy', 7, True)" ]
chk "상태 문자열·이미지 포함" [ "$(J "[(s['state'],s['status'],s['image']) for s in d['services'] if s['name']=='postgres'][0]")" = "('running', 'Up 2 hours (healthy)', 'pg:16')" ]
chk "회원 컨테이너: ID·상태·시작 시각(초 단위로 정규화), 시작 안 한 것은 null" [ "$(J "d['members']")" = "[{'id': 'alice', 'state': 'running', 'started': '2026-11-20T03:04:05Z'}, {'id': 'bob-x', 'state': 'exited', 'started': None}]" ]
chk "형식이 틀린 줄은 unparsed 로 센다(무시하지 않음)" [ "$(J "d['unparsed']")" = 1 ]
chk "디스크: /srv·루트 여유·전체가 정수" [ "$(J "all(type(d['disk'][k][x]) is int for k in ('srv','root') for x in ('free','total'))")" = True ]
chk "백업: 알려진 6개 키만, 암호·경로 줄은 unparsed 로만 센다" [ "$(J "(d['backup']['result'],d['backup']['failed_step'],d['backup']['unparsed'])")" = "('FAIL', 'Image archive', 2)" ]
chk "알림: unhealthy·OOM·재시작 많음·종료된 서비스·백업 실패·백업 오래됨(10일)" [ "$(J "sorted(a['code'] for a in d['alerts'])")" = "['backup_failed', 'backup_stale', 'not_running', 'oom', 'restarts', 'unhealthy']" ]
chk "비밀(가짜 환경변수·가짜 백업 암호)이 출력에 없음" bash -c "! echo '$OUT' | grep -qE '$SECRET|$PW|restic'"
chk "docker 호출: ps(--format) 1회 + inspect(-f 필드 지정)만 — 전체 inspect·logs·exec 0" bash -c "grep -c '^ps ' '$CL' | grep -qx 1 && ! grep -vE '^(ps -a --format |inspect -f )' '$CL' | grep -q . && ! grep -qE '^(logs|exec)' '$CL'"
chk "inspect 템플릿은 허용된 둘뿐(헬스·재시작·OOM / 시작 시각)" bash -c "grep '^inspect' '$CL' | grep -vF -e 'Health.Status}}{{else}}none{{end}} {{.RestartCount}} {{.State.OOMKilled}}' -e '{{.State.StartedAt}}' | grep -q . && exit 1; exit 0"
chk "dev-* 컨테이너에는 시작 시각 inspect 만(헬스 inspect 없음)" bash -c "! grep -E 'inspect -f .*Health.* dev-' '$CL'"
rm "$FR/var/lib/tst/backup-last.status"; OUT="$("$SC" --json 2>/dev/null)"
chk "백업 파일이 없으면 backup=null(오류 아님)" [ "$(J "d['backup'] is None")" = True ]
touch "$FK/psfail"; : > "$CL"; OUT="$("$SC" --json 2>/dev/null)"; RC=$?
chk "docker ps 실패: rc 0·services=null·errors 에 docker·나머지(디스크)는 냄" [ "$RC" = 0 ] && [ "$(J "(d['services'] is None, 'docker' in d['errors'], d['disk']['srv'] is not None)")" = "(True, True, True)" ]
rm "$FK/psfail"
: > "$CL"; "$SC" 2>/dev/null; r1=$?; "$SC" --json extra 2>/dev/null; r2=$?; "$SC" --text 2>/dev/null; r3=$?
chk "사용법 오류(인자 없음·추가 인자·다른 옵션)는 rc 2·docker 호출 0" [ "$r1$r2$r3" = 222 ] && [ ! -s "$CL" ]
echo "== member-db-info"
printf 'alice_db|8001215|2\nalice_scratch|9437184|0\n' > "$FK/pgrows"
dbi(){ : > "$CL"; rm -f "$FK/stdin"; OUT="$("$DI" "$@" 2>"$T/err")"; RC=$?; }
dbi alice --json
chk "alice: rc 0·DB 두 개(이름·크기·연결 수)·reason null" [ "$RC" = 0 ] && [ "$(J "(d['reason'],[(x['name'],x['bytes'],x['connections']) for x in d['databases']])")" = "(None, [('alice_db', 8001215, 2), ('alice_scratch', 9437184, 0)])" ]
chk "ID 는 psql -v id=alice 변수로 전달(argv)·-c 없음·표준입력 SQL" bash -c "grep -q '^exec -i postgres psql -U postgres -X -At -v ON_ERROR_STOP=1 -v id=alice\$' '$CL' && ! grep -q ' -c ' '$CL'"
chk "SQL 은 :'id' 변수 참조·SQL 문자열에 ID 가 결합되지 않음" bash -c "grep -qF \":'id'\" '$FK/stdin' && ! grep -q alice '$FK/stdin' && [ \$(wc -l < '$FK/stdin') = 1 ]"
chk "출력에 ID·DB 이름·크기·연결 수 외의 값 없음(키 집합 고정)" [ "$(J "sorted(d)")" = "['databases', 'id', 'reason', 'version']" ]
cp "$H/kit/tests/fixtures/fx/psql-sample.txt" "$FK/pgrows"; dbi alice --json
chk "고정 사본(실제 psql -At 출력 형식 postgres|bytes|n)도 그대로 파싱" [ "$RC" = 0 ] && [ "$(J "[x['name'] for x in d['databases']]")" = "['postgres', 'template1', 'template0']" ]
: > "$FK/pgrows"; dbi alice --json
chk "DB 없음: reason=no_db·databases []" [ "$RC" = 0 ] && [ "$(J "(d['reason'],d['databases'])")" = "('no_db', [])" ]
dbi bob-x --json
chk "하이픈 ID 는 DB 없음(hyphen_id)·psql(docker) 호출 0" [ "$RC" = 0 ] && [ "$(J "(d['reason'],d['databases'])")" = "('hyphen_id', [])" ] && [ ! -s "$CL" ]
dbi ghosty --json; chk "회원 폴더가 없는 ID → rc 3·docker 0" [ "$RC" = 3 ] && [ ! -s "$CL" ]
ok_bad=1; for id in ALICE 'a;b' '../x' '-x' 'a' "$(printf 'a%.0s' $(seq 40))" 'al ice' 'alice"' ; do dbi "$id" --json; [ "$RC" = 2 ] && [ ! -s "$CL" ] || ok_bad=0; done
chk "형식이 틀린 ID(대문자·세미콜론·..·-시작·1자·40자·공백·따옴표)는 rc 2·docker 0" [ "$ok_bad" = 1 ]
dbi alice; r1=$RC; dbi alice --text; r2=$RC; dbi --json; r3=$RC; dbi alice --json x; r4=$RC
chk "사용법 오류 rc 2" [ "$r1$r2$r3$r4" = 2222 ]
cp "$H/kit/tests/fixtures/fx/psql-sample.txt" "$FK/pgrows"; touch "$FK/pgfail"; dbi alice --json
chk "psql 실패 → rc 1·stdout 비어 있음" [ "$RC" = 1 ] && [ -z "$OUT" ]; rm "$FK/pgfail"
touch "$FK/pgjunk"; dbi alice --json; chk "알 수 없는 조회 결과 줄 → rc 1(조용히 무시하지 않음)" [ "$RC" = 1 ] && [ -z "$OUT" ]; rm "$FK/pgjunk"
chk "비밀·환경변수 값이 두 CLI 의 출력·오류에 없음" bash -c "! grep -q '$SECRET' '$T/err'"
finish
