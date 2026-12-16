#!/usr/bin/env bash
# SMB 연결 파일(smb-connect.bat) 생성 시험 — 56 단계의 생성 구간을 그대로 꺼내 임시 폴더에서 돌린다(운영 경로를 건드리지 않는다).
# 실행: bash kit/tests/smb_bat_test.sh   (Windows 에서 실제로 도는지는 이 시험으로 알 수 없다 — 사람이 한 번 실행해 본다)
set -uo pipefail
H="$(cd "$(dirname "$0")/../.." && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; bad=0
ok(){ echo "  성공: $*"; }; ng(){ echo "  실패: $*"; bad=1; }
cp -a "$H/kit/tree" "$T/tree" || { echo "실패: kit/tree 복사"; exit 1; }
python3 -I "$H/kit/tests/render.py" "$T/tree" "$T/r" --pfx tst --domain example.org >/dev/null || { echo "실패: 렌더링"; exit 1; }
SNIP=$(sed -n '/^# ---- Windows 연결 파일/,/^# ---- 서비스/p' "$H/kit/stages/56-smb.sh" | sed '$d')
[ -n "$SNIP" ] || { echo "실패: 56-smb.sh 에서 생성 구간을 못 찾음"; exit 1; }
run(){  # run <전송 목록> <출력 폴더> — 56 단계 변수 흉내
  ( PFX=tst; O="$T/r"; SMB_HOST=smb.example.org; TRANSPORTS="$1"; warns=0; warn(){ echo "경고: $*"; }
    sed "s#/srv/\$PFX/public/portal#$2#" <<<"$SNIP" > "$T/snip.sh"; source "$T/snip.sh" ) >/dev/null 2>"$T/err" || cat "$T/err"
}
echo "== quic:1443"; run "quic:1443" "$T/o1"; F="$T/o1/smb-connect.bat"
[ -s "$F" ] && ok "파일 생성" || { ng "파일 없음"; exit 1; }
grep -q '__' "$F" && ng "치환 안 된 자리표시자" || ok "자리표시자 없음"
grep -q 'SERVER=smb.example.org' "$F" && ok "서버 이름 채워짐" || ng "서버 이름 없음"
[ "$(grep -c '^net use .*/TRANSPORT:QUIC /QUICPORT:1443 /PERSISTENT:YES' "$F")" = 2 ] && ok "개인·공용 두 연결 모두 QUIC 옵션(포트 1443)" || ng "net use 줄이 2개(개인·공용)가 아니거나 QUIC 옵션 없음"
grep -q '^net use %SDRV%: \\\\%SERVER%\\shared ' "$F" && ok "공용 폴더(shared) 연결 줄" || ng "공용 폴더 연결 줄 없음"
grep -q '^if not defined SDRV goto done' "$F" && ok "공용 폴더는 선택(비워 두면 건너뜀)" || ng "공용 건너뛰기 없음"
[ "$(grep -c $'\r$' "$F")" = "$(wc -l < "$F")" ] && ok "모든 줄이 CRLF" || ng "CRLF 아님"
python3 -I -c "open('$F',encoding='utf-8').read()" && ok "UTF-8 로 읽힘" || ng "UTF-8 아님"
head -c3 "$F" | grep -q $'\xef\xbb\xbf' && ng "BOM 이 있음(cmd 가 첫 줄을 못 읽을 수 있다)" || ok "BOM 없음"
[ "$(grep -c '/pass' "$F")" = 1 ] && ok "비밀번호 값 없음(cmdkey /pass 는 입력창)" || ng "/pass 줄이 예상과 다름"
[ "$(stat -c %a "$F")" = 644 ] && ok "권한 644" || ng "권한 $(stat -c %a "$F")"
echo "== 다른 포트·tcp 만"; run "quic:2443,tcp:445" "$T/o2"; grep -q 'QUICPORT:2443' "$T/o2/smb-connect.bat" && ok "quic 포트를 따라감(2443)" || ng "포트 반영 안 됨"
run "tcp:445" "$T/o3"; grep -q 'QUIC' "$T/o3/smb-connect.bat" && ng "tcp 만인데 QUIC 옵션이 있음" || ok "tcp 만이면 QUIC 옵션 없음"
echo "== 생성 구간이 멱등"; run "quic:1443" "$T/o1"; cmp -s "$F" "$T/o1/smb-connect.bat" && ok "다시 만들어도 같음"
exit $bad
