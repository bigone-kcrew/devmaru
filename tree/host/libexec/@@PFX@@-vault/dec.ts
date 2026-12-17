// 시험 보조: <dir>/{uri,uri-pass,recovery} 를 공식 모듈로 복호해 비밀 없이 속성만 출력.
import { decodeSettingsFromSetupURI } from "./livesync-commonlib.ts";
const d = Deno.args[0], r = (n: string) => Deno.readTextFileSync(`${d}/${n}`).trim();
// deno-lint-ignore no-explicit-any
const s: any = await decodeSettingsFromSetupURI(r("uri"), r("uri-pass"));
const key: string = s.idDerivationKey ?? "";
const fp = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key))), (b) => b.toString(16).padStart(2, "0")).join("").slice(0, 12);
console.log(`key_len=${key.length} key_matches_recovery=${"sls-id-v1:" + key === r("recovery")} key_fp=${fp} idv=${s.idDerivationVersion} pnv=${s.pathNormalizationVersion} encrypt=${s.encrypt} pathObf=${s.usePathObfuscation} liveSync=${s.liveSync}`);
