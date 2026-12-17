# obsidian 시험 공용 틀(단독 시험 아님) — 렌더한 도구를 «원본 키트와 같은 폴더 모양»(bin/ lib/ sidecar/ compose/ skill/ setup-uri/ couchdb/)으로 다시 배치한다.
# 원본 시험(vault 키트 tests/)이 그 모양을 전제로 쓰였기 때문이다. obsidian_layout <출력 폴더> → <출력>/bin/<접두어 tst 이름 그대로> …
obsidian_layout(){
  local out=$1 H r; H="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; r=$(mktemp -d)
  python3 -I "$H/kit/tests/render.py" "$H/kit/tree" "$r" --pfx tst --domain example.org >/dev/null || { echo "렌더 실패" >&2; return 1; }
  local L=$r/host/libexec/tst-vault
  mkdir -p "$out"/{caddy,bin,lib,sidecar,compose,skill/obsidian-vault,setup-uri,couchdb,systemd}
  cp -a "$r"/host/sbin/tst-vault-* "$r/host/sbin/tst-member-vault-setup" "$r/host/sbin/tst-member-recreate-one" "$out/bin/"
  cp "$L/vault-common.sh" "$out/lib/"; cp "$L/vault-entry.sh" "$L/vault-status.sh" "$out/sidecar/"; cp "$L/vault.compose.tmpl" "$out/compose/"
  cp "$L/ai-vault" "$out/skill/ai-vault"; cp -a "$L/skill/." "$out/skill/obsidian-vault/"
  cp "$L/gen.ts" "$L/dec.ts" "$L/deno.lock" "$out/setup-uri/"; cp "$L/couchdb.compose.yml" "$out/couchdb/compose.yml"; cp "$r"/host/systemd/tst-vault-compact.* "$out/systemd/"
  cp "$r/caddy/modules/vault.caddy" "$out/caddy/vault.caddy"; cp "$L/open.html" "$out/caddy/open.html"; mkdir -p "$out/tests/fixtures"; cp "$r/host/scripts/tst-maint-lib.sh" "$out/tests/fixtures/tst-maint-lib.sh"
  cp "$r/host/scripts/tst-maint-lib.sh" "$out/maint-lib.sh"; cp "$r/host/scripts/tst-reserved-ids" "$out/reserved-ids"
  rm -rf "$r"
}
