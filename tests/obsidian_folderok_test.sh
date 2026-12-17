#!/usr/bin/env bash
# 오프라인 시험(docker 불필요): tst-member-vault-setup 의 folder_ok() 를 떼어내 모드·심링크·비어있음·소유자 판정을 확인한다.
set -uo pipefail
source "$(dirname "$0")/obsidian_layout.sh"; KIT=$(mktemp -d)/k; obsidian_layout "$KIT" || exit 1
T=$(mktemp -d); trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
FAIL=0
eval "$(grep -E '^folder_ok\(\)' "$KIT/bin/tst-member-vault-setup")"
[ "$(type -t folder_ok)" = function ] || { echo "FAIL  folder_ok 추출 실패"; exit 1; }
MUID=$(id -u)
t() { local want=$1 name=$2; FOLDER=$T/$name; if folder_ok; then r=yes; else r=no; fi
  if [ "$r" = "$want" ]; then echo "PASS  $name -> $r"; else echo "FAIL  $name -> $r (기대 $want)"; FAIL=$((FAIL+1)); fi; }
mk() { mkdir "$T/$1"; chmod "$2" "$T/$1"; }
mk m700 700; t yes m700
mk m2700 2700; t yes m2700          # 부모 setgid 상속
mk m2755 2755; t no m2755
mk m0770 770; t no m0770
mk m1700 1700; t no m1700
mk m4700 4700; t no m4700
mk m2770 2770; t no m2770
mk full 700; touch "$T/full/x"; t no full
mk full2 2700; touch "$T/full2/.hidden"; t no full2
ln -s "$T/m700" "$T/link"; t no link
mk wrong 700; MUID=$((MUID+1)); t no wrong; MUID=$((MUID-1))
t no missing
exit $((FAIL>0))
