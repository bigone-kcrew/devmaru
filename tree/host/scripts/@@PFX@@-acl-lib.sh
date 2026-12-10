# @@PFX@@-acl-lib.sh — ACL «접근 가능한가» 판정(source 용, 순수 bash + awk + getfacl). @@PFX@@-access 의 verify 가 쓴다.
# 프로세스 신원 시험(setpriv·runuser·sudo -u 로 test -r)은 일부 서버에서 접근 가능한 경로도 항상 거부해 오판했다(2026-12-10 실측, 원인 미상) → 신원을 바꾸지 않고
# getfacl 의 메타데이터(소유자·그룹·이름 항목·other 와 마스크 반영 #effective)로 계산한다. 파일 내용은 읽지 않는다. 접두어·경로 하드코딩 없음.
#   acl_hdr <경로> owner|group          getfacl 헤더의 소유자·소유 그룹 이름
#   acl_eff <경로> <계정|other|group|owner>   그 항목의 유효 권한(rwx 3자, 없으면 ---). group 은 소유 그룹 항목(마스크 반영)
#   reach <경로> <계정>                 «어느 쪽으로든 열릴 수 있나»(이름 항목·소유자·그룹·other 중 하나라도 유효 권한이 있으면 0). 보수적(넓게 잡음) — 닫힘 확인용
#   acl_can <경로> <계정> <r|w|x>       POSIX 접근 판정(소유자 → 이름 사용자 → 그룹들 → other 중 «처음 맞는 부류» 만) + 상위 폴더 통과(x). 0=가능
#     한계: 파일시스템 읽기 전용 마운트·불변 속성·root(uid 0) 우회·SELinux 는 모른다(메타데이터만 본다).
acl_hdr(){ getfacl -p "$1" 2>/dev/null | sed -n "s/^# $2: //p" | head -1; }
acl_eff(){
  getfacl -p "$1" 2>/dev/null | awk -v who="$2" '
    BEGIN{r="---"} /^#/{next}
    { eff=""; if (match($0,/#effective:[rwx-]+/)) eff=substr($0,RSTART+11,RLENGTH-11)
      line=$0; sub(/[ \t]*#.*/,"",line); n=split(line,f,":"); if (f[1]=="default") next
      if (who=="other" && f[1]=="other") r=f[3]
      else if (who=="owner" && f[1]=="user" && f[2]=="") r=f[3]
      else if (who=="group" && f[1]=="group" && f[2]=="") r=(eff!=""?eff:f[3])
      else if (f[1]=="user" && f[2]==who && who!="other" && who!="group" && who!="owner") r=(eff!=""?eff:f[3]) }
    END{print r}'; }
reach(){
  local p="$1" a="$2" o g
  [ "$(acl_eff "$p" "$a")" != "---" ] && return 0
  [ "$(acl_eff "$p" other)" != "---" ] && return 0
  o="$(acl_hdr "$p" owner)"; g="$(acl_hdr "$p" group)"
  [ "$o" = "$a" ] && [ "$(acl_eff "$p" owner)" != "---" ] && return 0
  if [ -n "$g" ] && id -nG "$a" 2>/dev/null | tr ' ' '\n' | grep -qx "$g"; then [ "$(acl_eff "$p" group)" != "---" ] && return 0; fi
  return 1
}
_acl_bit(){  # <경로> <계정> <uid> <그룹들(이름·gid 공백 구분)> <r|w|x> → 0 가능 · 1 불가 · 2 ACL 정보 없음(없는 경로)
  getfacl -p "$1" 2>/dev/null | awk -v who="$2" -v uid="$3" -v gs="$4" -v bit="$5" '
    function has(p){ return index(p, bit) > 0 }
    BEGIN{ n=split(gs,g," "); for(i=1;i<=n;i++) mine[g[i]]=1 }
    /^# owner: /{ own=substr($0,10); next }
    /^# group: /{ grp=substr($0,10); next }
    /^#/||NF==0{ next }
    { eff=""; if (match($0,/#effective:[rwx-]+/)) eff=substr($0,RSTART+11,RLENGTH-11)
      line=$0; sub(/[ \t]*#.*/,"",line); split(line,f,":"); if (f[1]=="default") next; p=(eff!=""?eff:f[3])
      if (f[1]=="user" && f[2]=="") up=f[3]
      else if (f[1]=="user" && (f[2]==who || f[2]==uid)) { nu=1; nup=p }
      else if (f[1]=="group" && f[2]=="") gp=p
      else if (f[1]=="group" && (f[2] in mine)) { ng=1; if (has(p)) gok=1 }
      else if (f[1]=="mask") mk=f[3]
      else if (f[1]=="other") op=f[3] }
    END{ if (own=="") exit 2
      # 커널은 소유자 부류를 먼저 보고, 소유자가 아니면서 group 부류 비트(=mask)가 0(---)이면 이름 사용자·이름 그룹·소유 그룹 항목을 모두 건너뛰고 other 로 간다
      # (커널 generic_permission 의 «group-class 비트 0 → ACL 건너뜀»). 단 소유 그룹 소속이면 건너뛴 뒤 그룹 비트(=mask=0)로 판정돼 거부다(VM c05: bob·eve 는 소유 그룹 g1 소속 → other r-- 라도 거부). ※ 커널 소스를 직접 읽은 것이 아니라 VM 390건 대조 관찰(c15·c24: mask --- + other r-- → 읽기 허용)에서 나온 규칙.
      # mask 항목이 없으면(모드만) 소유 그룹 비트가 곧 group 부류 비트라 아래 기존 순서 그대로.
      if (own==who || own==uid) r=has(up)
      else if (mk=="---") r=((grp in mine) ? 0 : has(op))
      else if (nu) r=has(nup)
      else if ((grp in mine) || ng) r=(((grp in mine) && has(gp)) || gok)
      else r=has(op)
      exit !r }'
}
acl_can(){
  local p a="$2" b="$3" u gs d rc
  u="$(id -u "$a" 2>/dev/null)" || return 1
  a="$(id -nu "$a" 2>/dev/null)" || a="$2"   # 숫자 uid 인자 정규화: getfacl -p 는 이름으로 출력한다(이름 해석 불가면 숫자 그대로 → 이름 매칭 안 됨)
  gs="$(id -nG "$a" 2>/dev/null) $(id -G "$a" 2>/dev/null)"
  p="$(realpath -m "$1")"
  _acl_bit "$p" "$a" "$u" "$gs" "$b" || return 1
  d="$(dirname "$p")"
  while [ "$d" != / ] && [ "$d" != . ]; do
    _acl_bit "$d" "$a" "$u" "$gs" x; [ $? = 1 ] && return 1
    d="$(dirname "$d")"
  done
  _acl_bit / "$a" "$u" "$gs" x; [ $? = 1 ] && return 1
  return 0
}
