#!/usr/bin/env python3
# @@PFX@@-fdacl.py — 회원이 바꿀 수 있는 경로에 root 로 setfacl 을 거는 «경합 없는» 도우미(1.8.3 X3). access-lib.sh 가 부른다.
# 검사(-L)와 setfacl 사이에 회원이 폴더를 링크로 바꿔치면 root 의 setfacl 이 링크 대상에 걸린다. 여기서는 신뢰 폴더(anchor)에서 시작해 한 단계씩
# O_NOFOLLOW|O_DIRECTORY 로 열고(링크면 거부), 열린 fd 를 /proc/self/fd/N 로 setfacl 에 넘긴다 — 이름이 다시 풀리지 않으므로 열린 뒤의 교체는 영향이 없다.
# 사용: @@PFX@@-fdacl.py <anchor> <anchor 아래 상대경로(없으면 "")> one <setfacl 인자…>          그 폴더 하나
#       @@PFX@@-fdacl.py <anchor> <상대경로> tree <폴더 ACL> <파일 ACL> [건너뛸 이름…]       재귀(폴더 -m 폴더ACL, 일반 파일 -m 파일ACL; 링크·특수 파일 제외)
#       @@PFX@@-fdacl.py <anchor> <상대경로> children <ACL> <제외할 이름>                      바로 아래 항목(링크 제외)
# 종료 코드: 0 정상 · 3 링크 등으로 건너뜀(경고 출력) · 그 밖은 setfacl 의 실패
import os, stat, subprocess, sys

F = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC
BATCH = 64   # setfacl 한 번에 넘길 fd 수(pass_fds 라 번호가 그대로 유지된다)

def skip(why, what):
    print(f"  경고: {why}라 건너뜀(보안): {what}", file=sys.stderr)
    return 3

def open_below(anchor, rel):
    fd = os.open(os.path.realpath(anchor), os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)   # anchor 는 신뢰 경로(관리자가 링크로 둔 설치도 허용)
    for c in [x for x in rel.split("/") if x]:
        if c in (".", ".."): os.close(fd); raise ValueError(rel)
        try: nfd = os.open(c, F | os.O_DIRECTORY, dir_fd=fd)
        finally: os.close(fd)
        fd = nfd
    return fd

def run_setfacl(args, fds):
    if not fds: return 0
    try: return subprocess.run(["setfacl", *args, *[f"/proc/self/fd/{f}" for f in fds]], pass_fds=fds).returncode
    finally:
        for f in fds: os.close(f)

class Batch:
    def __init__(self, args): self.args, self.fds, self.rc = args, [], 0
    def add(self, fd):
        self.fds.append(fd)
        if len(self.fds) >= BATCH: self.flush()
    def flush(self): self.rc = max(self.rc, run_setfacl(self.args, self.fds)); self.fds = []

def open_entry(dfd, e, want_dir):
    try:
        if want_dir: return os.open(e.name, F | os.O_DIRECTORY, dir_fd=dfd)
        fd = os.open(e.name, F | os.O_NONBLOCK, dir_fd=dfd)   # FIFO 에서 멈추지 않게 O_NONBLOCK, 일반 파일인지 fstat 로 확인
        if stat.S_ISREG(os.fstat(fd).st_mode): return fd
        os.close(fd)
    except OSError: pass   # 그 사이 사라지거나 링크로 바뀜 → 건너뜀
    return None

def walk(dfd, dirs, files, prune):
    with os.scandir(dfd) as it: ents = list(it)
    for e in ents:
        if e.name in prune: continue
        if e.is_dir(follow_symlinks=False):
            fd = open_entry(dfd, e, True)
            if fd is not None:
                dirs.add(os.dup(fd))   # 일괄 처리에서 닫히므로 복제본을 넣고, 이 fd 는 아래로 내려갈 때 쓴 뒤 닫는다
                walk(fd, dirs, files, prune); os.close(fd)
        elif e.is_file(follow_symlinks=False):
            fd = open_entry(dfd, e, False)
            if fd is not None: files.add(fd)

def main(a):
    if len(a) < 4: print(__doc__, file=sys.stderr); return 2
    anchor, rel, mode, rest = a[0], a[1], a[2], a[3:]
    try: fd = open_below(anchor, rel)
    except (OSError, ValueError): return skip("심볼릭 링크이거나 열 수 없음", f"{anchor}/{rel}".rstrip("/"))
    if mode == "one": return run_setfacl(rest, [fd])
    if mode == "tree":
        dirs, files = Batch(["-m", rest[0]]), Batch(["-m", rest[1]])
        dirs.add(os.dup(fd)); walk(fd, dirs, files, set(rest[2:])); os.close(fd)
        dirs.flush(); files.flush(); return max(dirs.rc, files.rc)
    if mode == "children":
        b = Batch(["-m", rest[0]])
        with os.scandir(fd) as it:
            for e in list(it):
                if e.name == rest[1] or e.is_symlink(): continue
                f = open_entry(fd, e, e.is_dir(follow_symlinks=False)) if (e.is_dir(follow_symlinks=False) or e.is_file(follow_symlinks=False)) else None
                if f is not None: b.add(f)
        os.close(fd); b.flush(); return b.rc
    print("mode: one|tree|children", file=sys.stderr); return 2

if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
