// 공식 generate_setup_uri.ts(고정 커밋) 얇은 래퍼. 공식 모듈은 수정하지 않는다.
// 공식 산출 URI 를 복호→pathNormalizationVersion=1(+ENCRYPT=false 이면 encrypt/passphrase/난독화 끔)→같은 옵션으로 재인코딩.
// 입력은 stdin(KEY=VALUE 줄: 환경변수·argv 에 비밀 없음), 출력은 stdout 의 «uri=…/uri-pass=…/recovery=…» 줄(호출자 @@PFX@@-vault-setup-uri 가 0600 파일로 저장).
// 컨테이너는 네트워크 없음·읽기 전용·쓰기 불가로 돈다. 공식 모듈의 console 출력은 비밀 유출을 막으려고 생성 동안 버린다.
import { generateSetupURI } from "./generate_setup_uri.ts";
import {
  decodeSettingsFromSetupURI,
  encodeTimeBoundSetupURI,
  isTimeBoundSetupURIUsableNow,
} from "./livesync-commonlib.ts";

const env: Record<string, string> = {};
for (const l of new TextDecoder().decode(await new Response(Deno.stdin.readable).arrayBuffer()).split("\n")) {
  const i = l.indexOf("=");
  if (i > 0) env[l.slice(0, i)] = l.slice(i + 1);
}
const real = { ...console };
for (const k of ["log", "info", "warn", "error", "debug"] as const) console[k] = () => {};
const g = await generateSetupURI(env);
let uri = g.setupURI;
let usableUntil: number | null = g.usableUntil;
{
  // 항상 복호→수정→재인코딩: pathNormalizationVersion=1(NFC, 사용자 결정). ENCRYPT=false 이면 (a): encrypt/난독화도 끔.
  const s = await decodeSettingsFromSetupURI(uri, g.setupPassphrase);
  s.pathNormalizationVersion = 1;
  if (env.ENCRYPT === "false") Object.assign(s, { encrypt: false, passphrase: "", usePathObfuscation: false }); // ponytail: 난독화도 같이 끔(암호문 없이는 의미 없음)
  // 재인코딩이 새 시간 창을 만들므로 «최종 URI 의» usableUntil 이 기준이다(공식 코드처럼 지금 쓸 수 있는지 확인).
  const r = await encodeTimeBoundSetupURI(s, g.setupPassphrase, {
    mode: g.mode,
    removeProperties: ["pluginSyncExtendedSetting", "doNotUseFixedRevisionForChunks"],
    skipDefaultValue: true,
  });
  uri = r.uri.trim();
  usableUntil = r.usableUntil;
  if (!isTimeBoundSetupURIUsableNow(usableUntil)) throw new Error("Setup URI time window changed during generation");
}
for (const k of ["log", "info", "warn", "error", "debug"] as const) console[k] = real[k];
console.log(`uri=${uri}\nuri-pass=${g.setupPassphrase}\nusable-until=${usableUntil === null ? "none" : usableUntil}`);   // 시각(ms epoch, 비밀 아님)
if (g.idRecoveryCode) console.log(`recovery=${g.idRecoveryCode}`);
console.error(`generated mode=${g.mode} encrypt=${env.ENCRYPT === "false" ? "false" : "true"}`);
