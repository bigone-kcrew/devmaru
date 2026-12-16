#!/usr/bin/env python3
"""render: 템플릿 트리 → 설치용 트리(시험용). 사용: render.py TREE OUT --pfx devmaru --brand "My Club" --domain example.org [--admin-user u --tz Z --gid N ...]
설치기가 쓰는 kit/lib/devmaru_render.py 와 같은 코드를 쓴다."""
import argparse, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))
import devmaru_render as R
ap = argparse.ArgumentParser(); ap.add_argument("tree"); ap.add_argument("out")
ap.add_argument("--pfx", default="devmaru"); ap.add_argument("--brand", default="Devmaru"); ap.add_argument("--domain", required=True)
ap.add_argument("--portal-label", default="portal"); ap.add_argument("--admin-cidrs", default="127.0.0.1/32")
ap.add_argument("--gid", default="1001"); ap.add_argument("--admin-user", default="admin"); ap.add_argument("--tz", default="UTC")
ap.add_argument("--server-ip", default="0.0.0.0"); ap.add_argument("--sftp-bind", default="0.0.0.0")
a = ap.parse_args()
err = R.check_prefix(a.pfx)
if err: sys.exit(err)
v = R.values(dict(PFX=a.pfx, BRAND=a.brand, DOMAIN=a.domain, PORTAL_LABEL=a.portal_label, ADMIN_CIDRS=a.admin_cidrs, GID=a.gid,
                  ADMIN_USER=a.admin_user, TZ=a.tz, SERVER_IP=a.server_ip, SFTP_BIND=a.sftp_bind))
left, bad = R.render_tree(a.tree, a.out, v)
print("미해결 토큰:", left if left else "없음"); print("문법 오류:", len(bad), bad[:3] if bad else "")
sys.exit(1 if (left or bad) else 0)
