#!/usr/bin/env python3
"""1.9.7 시험 — 회원 목록의 «삭제» 바로가기·상세 상단 «정지·삭제로 이동» 링크·수명주기 정보 없음 안내(원인 점검 명령). 화면 문자열만 본다(서버 기동 없음).
실행: python3 -I kit/tests/admin_delete_link_197_test.py"""
import sys; sys.dont_write_bytecode = True
import importlib.machinery, importlib.util, os, re, tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
src = open(os.path.join(ROOT, "kit/tree/host/sbin/@@PFX@@-admin-web"), encoding="utf-8").read().replace("@@PFX@@", "tst")
d = tempfile.mkdtemp(); p = os.path.join(d, "tst-admin-web"); open(p, "w", encoding="utf-8").write(src)
ld = importlib.machinery.SourceFileLoader("aw", p); sp = importlib.util.spec_from_loader("aw", ld); W = importlib.util.module_from_spec(sp); ld.exec_module(W)
P = F = 0
def chk(name, cond):
    global P, F
    if cond: P += 1
    else: F += 1; print("실패:", name)
rows = [{"id": "alice", "state": "running"}, {"id": "bob", "state": "running", "suspended": True}, {"id": "Bad_Name"}]
H = W.members_body({"members": rows}, life={})
chk("목록 머리글에 «바로가기»", "<th>바로가기</th>" in H)
chk("각 정상 행에 삭제 바로가기(#life 앵커)", '<a href="/member/alice#life">삭제</a>' in H and '<a href="/member/bob#life">삭제</a>' in H)
chk("형식이 틀린 ID 는 링크를 만들지 않는다", "Bad_Name#life" not in H)
chk("행 안의 칸 수가 머리글과 같다", all(len(re.findall(r"<td>|<td ", r)) == len(re.findall(r"<th>", H)) for r in re.findall(r"<tr><td>.*?</tr>", H, re.S)))
LIFE = {"alice": {"state": "active", "suspend_state": "active"}}
D = W.detail_body("TOK", {"id": "alice", "state": "running"}, life=LIFE, archives=[])
chk("상세 상단에 «정지·삭제로 이동» 링크", '<a href="#life">정지·삭제로 이동' in D and D.index('href="#life"') < D.index("<dl"))
chk("정지·삭제 구역에 id=life 앵커", '<h2 id="life">정지·삭제</h2>' in D)
chk("삭제 요청 버튼(step-up 폼)은 그대로 있다", "delete-request" in D)
D2 = W.detail_body("TOK", {"id": "alice", "state": "running"}, life=None, archives=None)
chk("수명주기 정보를 못 읽으면 버튼 숨김 + 원인 점검 명령 안내", "숨겼습니다" in D2 and "tst-member-lifecycle status --json" in D2)
chk("그 경우에도 #life 앵커가 있어 링크가 끊기지 않는다", 'id="life"' in D2 and 'href="#life"' in D2)
chk("정보가 없을 때 삭제 버튼은 나오지 않는다", "delete-request" not in D2 and "delete-final" not in D2)
print(f"통과 {P} · 실패 {F}"); sys.exit(1 if F else 0)
