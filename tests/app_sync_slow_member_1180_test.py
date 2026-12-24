#!/usr/bin/env python3
"""1.18.0 시험 — app-sync 의 회원 호출 시간 초과 처리(장비·네트워크 없음).
확인: 느린 회원은 시간 초과 뒤 그 주기 동안 다시 부르지 않음 · 다른 회원은 그대로 · 시간 예산을 다 쓰면 기다리지 않고 건너뜀 · 정상 회원 결과 불변."""
import importlib.machinery, importlib.util, os, shutil, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'tree', 'host', 'sbin', '@@PFX@@-app-sync')
T = tempfile.mkdtemp(prefix='appsync-slow-')
PASS = FAIL = 0


def chk(name, ok, extra=''):
    global PASS, FAIL
    PASS, FAIL = (PASS + 1, FAIL) if ok else (PASS, FAIL + 1)
    print(('  성공: ' if ok else '  실패: ') + name + ('' if ok else f'  <- {extra}'))


open(os.path.join(T, 'bcrypt.py'), 'w').write('def hashpw(a, b): return b"x"\ndef gensalt(n=12): return b"y"\n')
helper = os.path.join(T, 'helper')
open(helper, 'w').write('#!/bin/sh\ncase "$2" in *slow*) exec sleep 5;; esac\necho ok\n'); os.chmod(helper, 0o755)
src = os.path.join(T, 'app_sync.py'); open(src, 'w').write(open(SRC, encoding='utf-8').read().replace('@@PFX@@', 'tst').replace('@@DOMAIN@@', 't.example'))
sys.path.insert(0, T); os.environ['AI_APP_MEMBER'] = helper
spec = importlib.util.spec_from_loader('app_sync', importlib.machinery.SourceFileLoader('app_sync', src))
A = importlib.util.module_from_spec(spec); spec.loader.exec_module(A)
A.os = type('O', (), {k: getattr(os, k) for k in dir(os) if not k.startswith('__')})
A.os.geteuid = staticmethod(lambda: 1000)   # setpriv 없이 도우미를 바로 부른다
logs = []; A.log = lambda *a: logs.append(' '.join(map(str, a)))
A.MEMBER_TIMEOUT = 1; A.RUN_BUDGET = 30; A._T0 = time.monotonic()

chk('빠른 회원: 결과 그대로', A.run_member('fast', ['read', '/h/fast']) == 'ok\n')
t = time.monotonic(); r = A.run_member('slow', ['read', '/h/slow']); el = time.monotonic() - t
chk('느린 회원: 시간 초과 → None(예외 없음)·제한 시간만큼만 기다림', r is None and el < 3, el)
chk('시간 초과 기록: «이번 주기만 건너뜀»', any('시간 초과 slow read' in x and '건너뜀' in x for x in logs), logs)
t = time.monotonic(); r = A.run_member('slow', ['static', '/w/slow']); el = time.monotonic() - t
chk('같은 주기 두 번째 호출: 기다리지 않고 None', r is None and el < 0.5, el)
chk('다른 회원은 그대로', A.run_member('fast', ['static', '/w/fast']) == 'ok\n')
A._T0 = time.monotonic() - 28   # 예산 30초 중 2초 남음
t = time.monotonic(); r = A.run_member('late', ['read', '/h/late']); el = time.monotonic() - t
chk('예산 소진: 부르지 않고 None·기록', r is None and el < 0.5 and any('예산' in x and 'late' in x for x in logs), logs[-1:])
A._T0 = time.monotonic() - 27   # 3초 남음 → 5초 미만이면 건너뜀(남은 시간보다 오래 기다리지 않는다)
chk('남은 시간 5초 미만이면 새로 부르지 않음', A.run_member('fast2', ['read', '/h/fast2']) is None)
txt = open(SRC, encoding='utf-8').read()
chk('유닛 TimeoutStartSec(120) > RUN_BUDGET 기본값(100) + 여유', 'TimeoutStartSec=120' in open(os.path.join(HERE, '..', 'tree', 'host', 'systemd', '@@PFX@@-app-sync.service')).read()
    and "E.get('AI_APP_RUN_BUDGET', 100)" in txt)
shutil.rmtree(T, ignore_errors=True)
print(f'== 결과: 성공 {PASS} · 실패 {FAIL}')
sys.exit(1 if FAIL else 0)
