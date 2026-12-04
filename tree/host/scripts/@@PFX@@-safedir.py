#!/usr/bin/env python3
# @@PFX@@-safedir.py — 회원이 바꿀 수 있는 폴더 안에서 root 가 «링크를 따라가지 않고» 폴더·링크·파일을 만드는 도우미(1.8.3 A7).
# 왜 있나: 회원 홈 안의 install -d / chown / chmod / setfacl 은 회원이 경로를 심볼릭 링크로 바꿔치면 링크 대상(예: /opt/..)에 적용된다.
# 이전 수정(A5·A6)은 setpriv·runuser 로 «회원 uid 로 내려가서» 막았지만, 1.8.3 당시 **웹 관리 도우미(systemd 유닛)에서는** setpriv --reuid / runuser / su 가
# EPERM 으로 실패했다(회원 등록 job 이 깨짐). 원인은 유닛에 `User=root` 를 명시한 것이 NoNewPrivileges·Protect* 와 겹쳐 CAP_SETUID 가 빠진 것이었고, 1.8.4 에서 그 줄을 지워 해결했다.
# 이 도우미는 그와 별개로 링크 추종을 막는 방식이라 그대로 쓴다: uid 를 바꾸지 않고, 신뢰 폴더(root)에서 한 단계씩
# O_NOFOLLOW|O_DIRECTORY 로 열어 내려가며 mkdirat·fchown·fchmod·symlinkat 을 «열린 fd» 로만 한다 — 이름이 다시 풀리지 않으므로 링크가 끼어들 수 없다.
# 도우미가 부르는 도구에서는 uid 를 바꾸는 명령(setpriv --reuid·runuser·su·sudo -u)을 쓰지 말 것(docker exec <컨테이너> setpriv 는 컨테이너 안이라 무관).
# 사용:
#   safedir.py mkdirs  <root> <owner> <mode> <상대경로>…        install -d -o owner -g owner -m mode 와 같다(경로마다; 없는 중간 폴더는 회원 소유·기본 모드로 만든다)
#   safedir.py symlink <root> <owner> <상대경로(링크 이름)> <대상>  링크를 만들고 소유자를 owner 로(chown -h)
#   safedir.py putfile <root> <owner> <group> <mode> <acl|-> <상대경로> <원본파일|->   새 파일(이미 있으면 실패)을 만들고 소유·모드·ACL 을 fd 로 건다
# 성질: 경로 구성요소가 링크이거나 폴더가 아니면 거부, 중간·기존 폴더의 소유자가 owner 가 아니면(root 소유 등) 건드리지 않고 거부, 부모와 st_dev 가 다르면 거부.
# 종료 코드: 0 정상 · 3 거부(링크·소유자·장치) · 그 밖은 오류.
import grp, os, pwd, stat, subprocess, sys

UMASK = os.umask(0); os.umask(UMASK)
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC

class Refuse(Exception): pass

def who(owner, group=None):
    try: pw = pwd.getpwnam(owner)
    except KeyError: pw = pwd.getpwuid(int(owner))
    if group in (None, "-"): return pw.pw_uid, pw.pw_gid   # 회원의 기본 그룹(회원 계정은 같은 이름의 그룹이 기본이라 install -g <회원> 과 같다)
    try: return pw.pw_uid, grp.getgrnam(group).gr_gid
    except KeyError: return pw.pw_uid, int(group)

def comps(rel):
    c = rel.split("/")
    if rel.startswith("/") or any(x in ("", ".", "..") for x in c): raise Refuse(f"잘못된 상대경로: {rel}")
    return c

def descend(root, cs, uid, gid, mode, create, fix_last):
    """root 아래로 cs 를 한 단계씩 열어 마지막 폴더의 fd 를 돌려준다. create: 없으면 만든다. fix_last: 마지막 폴더의 소유·모드를 mode 로 교정."""
    fd = os.open(os.path.realpath(root), DIR)   # root 는 신뢰 경로(관리자가 링크로 둔 설치도 허용)
    try:
        for i, c in enumerate(cs):
            made = False
            try: nfd = os.open(c, DIR, dir_fd=fd)
            except FileNotFoundError:
                if not create: raise Refuse(f"없음: {c}")
                os.mkdir(c, 0o700, dir_fd=fd); made = True
                try: nfd = os.open(c, DIR, dir_fd=fd)   # 만든 직후 바꿔치면 여기서 거부
                except OSError as e: raise Refuse(f"만든 직후 바뀜({e.strerror}): {c}")
            except OSError as e: raise Refuse(f"링크이거나 폴더가 아님({e.strerror}): {c}")
            try:
                st, pst = os.fstat(nfd), os.fstat(fd)
                # 만든 폴더는 우리(euid) 소유여야 한다 — 그 사이 회원이 바꿔치면 거부. 기존 폴더는 회원 소유여야 한다(root 소유 등은 건드리지 않는다)
                if st.st_uid != (os.geteuid() if made else uid): raise Refuse(f"소유자가 회원이 아님: {c}")
                if st.st_dev != pst.st_dev: raise Refuse(f"다른 장치(마운트): {c}")
                if made or (fix_last and i == len(cs) - 1):
                    os.fchown(nfd, uid, gid)
                    os.fchmod(nfd, mode if i == len(cs) - 1 and fix_last else 0o777 & ~UMASK)   # install -d 와 같다: 마지막만 -m, 중간(만든 것)은 기본 모드
            except BaseException: os.close(nfd); raise
            os.close(fd); fd = nfd
        return fd
    except BaseException: os.close(fd); raise

def setfacl_bin():
    return next((p for p in ("/usr/bin/setfacl", "/bin/setfacl") if os.access(p, os.X_OK)), "setfacl")

def main(a):
    cmd = a[0] if a else ""
    if cmd == "mkdirs" and len(a) >= 5:
        uid, gid = who(a[2]); mode = int(a[3], 8)
        for rel in a[4:]: os.close(descend(a[1], comps(rel), uid, gid, mode, True, True))
    elif cmd == "symlink" and len(a) == 5:
        uid, gid = who(a[2]); cs = comps(a[3])
        pfd = descend(a[1], cs[:-1], uid, gid, 0, False, False)
        try:
            os.symlink(a[4], cs[-1], dir_fd=pfd)
            st = os.stat(cs[-1], dir_fd=pfd, follow_symlinks=False)   # 방금 만든 링크(우리 소유)인지 확인 후 링크 «자체» 의 소유자만 바꾼다
            if not stat.S_ISLNK(st.st_mode) or st.st_uid != os.geteuid(): raise Refuse(f"만든 직후 바뀜: {a[3]}")
            os.chown(cs[-1], uid, gid, dir_fd=pfd, follow_symlinks=False)
        finally: os.close(pfd)
    elif cmd == "putfile" and len(a) == 8:
        uid, gid = who(a[2], a[3]); cs = comps(a[6])
        data = (sys.stdin.buffer if a[7] == "-" else open(a[7], "rb")).read()
        pfd = descend(a[1], cs[:-1], uid, gid, 0, False, False)
        try:
            fd = os.open(cs[-1], os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600, dir_fd=pfd)   # O_EXCL: 이미 있으면(링크 포함) 실패
            try:
                with os.fdopen(os.dup(fd), "wb") as f: f.write(data)
                os.fchown(fd, uid, gid); os.fchmod(fd, int(a[4], 8))
                if a[5] != "-":
                    r = subprocess.run([setfacl_bin(), "-m", a[5], f"/proc/self/fd/{fd}"], pass_fds=(fd,))
                    if r.returncode: return r.returncode
            finally: os.close(fd)
        finally: os.close(pfd)
    else:
        print("usage: mkdirs|symlink|putfile (헤더 주석 참고)", file=sys.stderr); return 2
    return 0

if __name__ == "__main__":
    try: sys.exit(main(sys.argv[1:]))
    except Refuse as e: print(f"ERROR: 거부(보안): {e}", file=sys.stderr); sys.exit(3)
    except OSError as e: print(f"ERROR: {e}", file=sys.stderr); sys.exit(1)
