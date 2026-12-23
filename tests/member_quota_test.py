#!/usr/bin/env python3
"""회원별 한도 덮어쓰기(<ID>.quota) 시험 — 장비·네트워크 없이(가짜 root 폴더·가짜 docker·가짜 회원 도우미).
사용: member_quota_test.py [도구 폴더]   도구 폴더 기본값: 이 파일 옆 ../files (이름 ai-*) 또는 킷 tree/host/sbin (@@PFX@@-* → ai-* 로 바꿔 복사).
확인: ① 파일이 없으면 전역 값 그대로(기본 동작 불변) ② 파일이 있으면 그 회원만 완화 ③ 잘못된 값·다른 회원는 영향 없음."""
import glob, importlib.machinery, importlib.util, json, os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = sys.argv[1] if len(sys.argv) > 1 else next(p for p in (os.path.join(HERE, '..', 'files'), os.path.join(HERE, '..', 'tree', 'host', 'sbin')) if os.path.isdir(p))
T = tempfile.mkdtemp(prefix='quota-test-'); BIN = os.path.join(T, 'bin'); os.makedirs(BIN)
PASS = FAIL = 0


def chk(name, ok, extra=''):
    global PASS, FAIL
    PASS, FAIL = (PASS + 1, FAIL) if ok else (PASS, FAIL + 1)
    print(('통과  ' if ok else '실패  ') + name + ('' if ok else f'  <- {extra}'))


for p in glob.glob(os.path.join(SRC, '*')):   # @@PFX@@-x → ai-x, 본문의 @@PFX@@ → ai
    n = os.path.basename(p).replace('@@PFX@@', 'ai')
    if os.path.isfile(p) and re.match(r'ai-', n):
        open(os.path.join(BIN, n), 'w', encoding='utf-8').write(open(p, encoding='utf-8').read().replace('@@PFX@@', 'ai')); os.chmod(os.path.join(BIN, n), 0o755)
Q = os.path.join(T, 'quota'); os.makedirs(Q)
def quota(m, txt): open(os.path.join(Q, m + '.quota'), 'w').write(txt)
quota('carol', 'APP_MAX_APPS=4\nAPP_DEFAULT_DAYS=60\nAPP_MAX_DAYS=200\nSITE_MAX_PROJECTS=5\nDB_CONNLIMIT=40\nBACKUP_MAX_FILE_MIB=1000\nBACKUP_WARN_GIB=60\n')
quota('bad', 'APP_MAX_APPS=0\nAPP_MAX_DAYS=abc\nSITE_MAX_PROJECTS=-3\nDB_CONNLIMIT=9x\nBACKUP_WARN_GIB=\n')

# ---------- 1. app-sync: 가짜 사용자·상태 폴더로 한 번 돌린다(AI_APP_DRY=1) ----------
sd = os.path.join(T, 'stub'); os.makedirs(sd)
open(os.path.join(sd, 'bcrypt.py'), 'w').write('def hashpw(a, b): return b"x"\ndef gensalt(n=12): return b"y"\n')
U, C, S = (os.path.join(T, d) for d in ('users', 'caddy', 'state'))
for m in ('carol', 'kk', 'bad'):
    os.makedirs(os.path.join(U, m, 'workspace')); os.makedirs(os.path.join(C, 'sites.d'), exist_ok=True); open(os.path.join(C, 'sites.d', m + '.caddy'), 'w').write('')
os.makedirs(os.path.join(S, 'ports')); open(os.path.join(C, 'Caddyfile'), 'w').write('')
for m, lo in (('carol', 8100), ('kk', 8110), ('bad', 8120)): open(os.path.join(S, 'ports', m), 'w').write(f'{lo} {lo + 9}\n')
json.dump({'max_apps': 2, 'default_days': 30, 'max_days': 100}, open(os.path.join(S, 'config.json'), 'w'))
helper = os.path.join(T, 'helper'); open(helper, 'w').write('''#!/bin/sh
m=$(basename "$2"); case "$1" in
 read) cat "$REQ/$m.json";; present) echo '[]';; *) cat >/dev/null;; esac
''') ; os.chmod(helper, 0o755)
REQ = os.path.join(T, 'req'); os.makedirs(REQ)
def req(m, base, n, days_first):
    return [dict(name=f'{m}app{i}', ok=True, error='', port=base + i, access='public', days=(days_first if i == 0 else None), start='', renewed='', dir='') for i in range(n)]
for m, lo in (('carol', 8100), ('kk', 8110), ('bad', 8120)): json.dump(req(m, lo, 4, 150), open(os.path.join(REQ, m + '.json'), 'w'))
FB = os.path.join(T, 'fakebin'); os.makedirs(FB)
for c_ in ('caddy', 'systemctl', 'docker'): open(os.path.join(FB, c_), 'w').write('#!/bin/sh\nexit 0\n'); os.chmod(os.path.join(FB, c_), 0o755)
env = dict(os.environ, PATH=FB + ':' + os.environ['PATH'], AI_APP_DRY='1', AI_APP_USERS=U, AI_APP_HOMES=os.path.join(T, 'home'), AI_APP_CADDY=C, AI_APP_STATE=S, AI_APP_OUT=os.path.join(T, 'pub.json'), AI_APP_MEMBER=helper,
           AI_APP_LOCK=os.path.join(T, 'l1'), AI_APP_RUNLOCK=os.path.join(T, 'l2'), AI_APP_NOW='1800000000', AI_QUOTA_DIR=Q, REQ=REQ, PYTHONPATH=sd, PYTHONFAULTHANDLER='1', AI_APP_TEST_IPS='{}')
r = subprocess.run(['timeout', '-s', 'ABRT', '15', sys.executable, os.path.join(BIN, 'ai-app-sync')], env=env, capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL)
chk('app-sync 실행 rc=0', r.returncode == 0, r.stderr[-300:])
if os.environ.get('QT_DEBUG'): print(r.stdout[-1500:], r.stderr[-800:], json.load(open(os.path.join(S, 'registry.json')))['apps'].keys())
reg = json.load(open(os.path.join(S, 'registry.json')))['apps']
mine = lambda m: {n: a for n, a in reg.items() if a['member'] == m}
chk('quota 없는 kk: 전역 최대 2개만', len(mine('kk')) == 2, len(mine('kk')))
chk('quota 없는 kk: days 150 > 전역 100 거부(app0 없음)', 'kkapp0' not in mine('kk'), list(mine('kk')))
chk('잘못된 값만 있는 bad: 전역 값 그대로(2개)', len(mine('bad')) == 2, len(mine('bad')))
chk('carol: 최대 4개', len(mine('carol')) == 4, len(mine('carol')))
chk('carol: days 150 허용(전역 100 초과, 개인 200 이하)', 'carolapp0' in mine('carol') and mine('carol')['carolapp0']['days'] == 150)
chk('carol: 기본 기간 60일', mine('carol')['carolapp1']['expires'] - 1800000000 == 60 * 86400, mine('carol')['carolapp1']['expires'])
chk('kk: 기본 기간 30일(전역)', mine('kk')['kkapp1']['expires'] - 1800000000 == 30 * 86400)

# ---------- 2. site-sync(들): 회원별 공개 프로젝트 수 ----------
for tool in sorted(glob.glob(os.path.join(BIN, 'ai-site-sync*'))):
    n = os.path.basename(tool)
    env2 = dict(os.environ, AI_QUOTA_DIR=Q, AI_SITE_USERS=U)
    mod = importlib.machinery.SourceFileLoader('m_' + n.replace('-', '_'), tool)
    sp = importlib.util.spec_from_loader(mod.name, mod); mo = importlib.util.module_from_spec(sp)
    os.environ.update(env2); mod.exec_module(mo)
    chk(f'{n}: carol 5(개인) · kk {mo.MAX_PROJECTS}(전역) · bad 전역 · 이름 이상은 전역',
        (mo.member_max_projects('carol'), mo.member_max_projects('kk'), mo.member_max_projects('bad'), mo.member_max_projects('../x')) == (5, mo.MAX_PROJECTS, mo.MAX_PROJECTS, mo.MAX_PROJECTS))

# ---------- 3. DB 연결 수: 가짜 docker ----------
dk = os.path.join(BIN, 'docker'); open(dk, 'w').write('''#!/bin/sh
case "$*" in *"count(*)"*) echo 0;; *"select 1"*) echo 1;; esac
echo "$*" >> "$DKLOG"; exit 0
''') ; os.chmod(dk, 0o755)
env3 = dict(os.environ, PATH=BIN + ':' + os.environ['PATH'], AI_QUOTA_DIR=Q, DKLOG=os.path.join(T, 'dk.log'))
for m in ('carol', 'kk', 'bad'):
    r = subprocess.run(['bash', os.path.join(BIN, 'ai-member-db-setup'), m, '--dry-run'], env=env3, capture_output=True, text=True, timeout=60)
    want = {'carol': '40', 'kk': '20', 'bad': '20'}[m]
    chk(f'db-setup {m}: CONNECTION LIMIT {want}', f'CONNECTION LIMIT {want}' in r.stdout, (r.stdout + r.stderr)[-200:])
# db-policy: -1(무제한) 역할을 회원별 값으로 고친다
dk2 = os.path.join(BIN, 'docker'); open(dk2, 'w').write('''#!/bin/sh
echo "$*" >> "$DKLOG"
case "$*" in *"count(*) from pg_roles"*) echo 1;; *"rolconnlimit from pg_roles"*) echo -1;; *"select 1"*) echo 1;; esac
exit 0
''')
os.environ['DKLOG'] = env3['DKLOG'] = os.path.join(T, 'dk2.log')
env3.update(AI_DB_USERS=U, AI_DB_OUT=os.path.join(T, 'dbp.json'), AI_DB_CONFIG=os.path.join(T, 'none.json'), AI_DB_STATE=os.path.join(T, 'dbs'), AI_DB_LOCK=os.path.join(T, 'dbl'), AI_DB_DUMPDIR=os.path.join(T, 'dd'))
subprocess.run(['bash', os.path.join(BIN, 'ai-db-policy')], env=env3, capture_output=True, text=True, timeout=60)
lg = open(env3['DKLOG']).read() if os.path.exists(env3['DKLOG']) else ''
chk('db-policy: carol 40 · kk 20 · bad 20', all(re.search(rf'ALTER ROLE "{m}" CONNECTION LIMIT {v}\b', lg) for m, v in (('carol', 40), ('kk', 20), ('bad', 20))), lg[-300:])

# ---------- 4. 백업(서버 도구에만 있음) ----------
bk = os.path.join(BIN, 'ai-members-backup')
if os.path.exists(bk):
    sys.argv = [bk]; os.environ['AI_QUOTA_DIR'] = Q
    mod = importlib.machinery.SourceFileLoader('bk', bk); sp = importlib.util.spec_from_loader('bk', mod); mo = importlib.util.module_from_spec(sp); mod.exec_module(mo)
    c = dict(mo.DEF)
    chk('backup mconf: carol 1000/60 · kk 500/30(그대로) · bad 그대로', (mo.mconf(c, 'carol')['MAX_FILE_MIB'], mo.mconf(c, 'carol')['WARN_GIB'], mo.mconf(c, 'kk') is c, mo.mconf(c, 'bad')['WARN_GIB']) == ('1000', '60', True, c['WARN_GIB']))
    chk('backup mconf: 원본 c 는 바뀌지 않는다', c['MAX_FILE_MIB'] == '500')
print(f'\n통과 {PASS} · 실패 {FAIL}'); shutil.rmtree(T, ignore_errors=True); sys.exit(1 if FAIL else 0)
