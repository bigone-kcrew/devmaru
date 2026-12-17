#!/bin/sh
# ai-vault 상태 사이드카(데몬 컨테이너 안, sh). 주기(기본 60초)마다 회원 자격으로 CouchDB 를 읽어 /vault/.ai-vault/status.json 을 원자 기록한다.
# 기록 항목(비밀·파일명·내용 없음): last_check last_sync_ok couch_ok conflicts_count conflict_ids(sha256 앞 12자) db_docs daemon_pid_alive
# last_sync_ok = CouchDB 가 응답하고 데몬(PID 1)이 살아 있던 마지막 점검 시각. 데몬은 단절·재연결을 로그에 남기지 않으므로 이 값의 지연이 유일한 신호다.
# E2EE 켬: 충돌 문서 id 는 해시(f:<해시>)뿐이라 경로는 모른다 → 경로는 @@PFX@@-vault-admin conflicts 가 별도 DB 폴더에서 구한다.
# disk_bytes: vault 폴더 크기(du, DISK_EVERY 초마다만 — 기본 600). 경고 판정(quota_warn)은 @@PFX@@-vault-admin status 가 레지스트리 값과 비교.
# ponytail: 소규모 vault 전제(_all_docs?include_docs=true 전체 조회). 큰 vault 는 뷰/페이지 나누기로 바꿀 것.
INT=${VAULT_STATUS_INTERVAL:-60}
mkdir -p /vault/.ai-vault
while :; do
  node -e '
const fs=require("fs"),cr=require("crypto");
const D="/vault/.ai-vault/", F=D+"status.json", T=D+"status.json.tmp";
const base=process.env.VAULT_COUCH_URL+"/"+process.env.VAULT_DB;
const auth="Basic "+Buffer.from(process.env.VAULT_COUCH_USER+":"+fs.readFileSync("/run/secrets/couch-password","utf8").trim()).toString("base64");
const now=()=>new Date().toISOString().replace(/\.\d+Z$/,"Z");
let old={}; try{old=JSON.parse(fs.readFileSync(F,"utf8"))}catch(e){}
const get=async p=>{const r=await fetch(base+p,{headers:{Authorization:auth},signal:AbortSignal.timeout(10000)}); if(!r.ok) throw new Error("http "+r.status); return r.json()};
let alive=false; try{alive=fs.readFileSync("/proc/1/cmdline","utf8").includes("daemon")}catch(e){}
(async()=>{
  const s={disk_bytes:old.disk_bytes??null,disk_at:old.disk_at??null,last_check:now(),last_sync_ok:old.last_sync_ok??null,couch_ok:false,conflicts_count:old.conflicts_count??null,conflict_ids:old.conflict_ids??[],db_docs:old.db_docs??null,daemon_pid_alive:alive};
  const t=Date.now()/1000, ev=+(process.env.VAULT_DISK_EVERY||600);
  if(old.disk_at==null||t-Date.parse(old.disk_at)/1000>=ev-1){ try{ s.disk_bytes=1024*parseInt(require("child_process").execFileSync("du",["-sk","/vault"],{timeout:30000}).toString(),10); s.disk_at=s.last_check; }catch(e){} }
  try{
    const info=await get(""); const all=await get("/_all_docs?conflicts=true&include_docs=true");
    const ids=all.rows.filter(r=>r.doc&&r.doc._conflicts&&r.doc._conflicts.length).map(r=>cr.createHash("sha256").update(r.id).digest("hex").slice(0,12));
    Object.assign(s,{couch_ok:true,db_docs:info.doc_count,conflicts_count:ids.length,conflict_ids:ids});
    if(alive) s.last_sync_ok=s.last_check;
  }catch(e){}
  fs.writeFileSync(T,JSON.stringify(s,null,1)+"\n",{mode:0o600}); fs.renameSync(T,F);
})();
' 2>/dev/null
  sleep "$INT"
done
