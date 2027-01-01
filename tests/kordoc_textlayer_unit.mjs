// textlayerVerdict 단위 시험: 서버 파일에서 해당 함수 블록을 꺼내 환경값과 함께 실행한다.  node verdict-unit.mjs <server.mjs>
import fs from "node:fs";
const src = fs.readFileSync(process.argv[2], "utf8");
const a = src.indexOf("const TEXTLAYER_KEEP"), b = src.indexOf("const BROKEN_NOTICE");
const warn = src.indexOf("function warningCodes");   // hangulWords·collectText 등 도우미는 ocrSignals 아래에 있다
const block = src.slice(a, warn > a ? Math.min(b, src.length) : b);
const code = src.slice(a, src.indexOf("\n", b));
const fn = new Function("process", code + "\nreturn { textlayerVerdict, judgeText, hangulWords };");
const { textlayerVerdict } = fn({ env: {} });
const words = (n, pre = "단어") => Array.from({ length: n }, (_, i) => `${pre}${"가나다라마바사아자차카타파하"[i % 14]}${"가나다라마바사아자차카타파하"[Math.floor(i / 14) % 14]}${"고노도로모보소오조초코토포호"[Math.floor(i / 196) % 14]}`).join(" ");
const good = words(30, "원문"), sym = "■ ▶ ◆ 1) 2) (가) ※ …";
let pass = 0, fail = 0; const T = (n, c, i) => { (c ? pass++ : fail++); console.log(`${c ? "PASS" : "FAIL"}  ${n}  ${i}`); };
let v = textlayerVerdict({ pages: [good, good, good], text: "" }, { pages: [{ markdown: good }, { markdown: good }, { markdown: good }] });
T("U1 쪽마다 같으면 keep", v.mode === "keep" && v.judged === 3, JSON.stringify(v));
v = textlayerVerdict({ pages: [good, good, sym, sym, sym], text: "" }, { pages: [{ markdown: good }, { markdown: good }, { markdown: words(40, "복구") }, { markdown: words(40, "복구") }, { markdown: words(40, "복구") }] });
T("U2 앞 2쪽 멀쩡·나머지는 기호뿐(OCR 에는 글) → broken", v.mode === "broken" && v.pageBroken === 3, JSON.stringify(v));
v = textlayerVerdict({ pages: [good, good], text: "" }, { pages: [{ markdown: good }, { markdown: sym }] });
T("U3 첫 글 ≥10·OCR 글 <10 쪽은 근거로 안 씀(keep, ocrShort 1)", v.mode === "keep" && v.ocrShort === 1, JSON.stringify(v));
v = textlayerVerdict({ pages: [sym, sym], text: sym }, { pages: [{ markdown: sym }, { markdown: sym }] });
T("U4 둘 다 <10 이면 판정 불가(unknown)", v.mode === "unknown", JSON.stringify(v));
v = textlayerVerdict({ pages: null, text: sym }, { markdown: words(50, "복구") });
T("U5 문서 전체: 첫 글 <10·OCR ≥10 → broken", v.mode === "broken", JSON.stringify(v));
v = textlayerVerdict({ pages: null, text: good }, { markdown: sym });
T("U6 문서 전체: 첫 글 ≥10·OCR <10 → keep", v.mode === "keep" && v.ocrShort === 1, JSON.stringify(v));
v = textlayerVerdict({ pages: null, text: good }, { markdown: good + " " + words(5, "덧") });
T("U7 문서 전체: 거의 같음 → keep", v.mode === "keep" && v.ratio >= 0.8, JSON.stringify(v));
v = textlayerVerdict({ pages: null, text: good }, { markdown: words(30, "전혀") });
T("U8 문서 전체: 전혀 다름 → broken", v.mode === "broken" && v.ratio < 0.8, JSON.stringify(v));

// 쪽 경계 문단: 멀쩡한 문서에서 한 쪽의 낱말 일부가 OCR 글에서는 이웃 쪽에 붙는다 → 쪽별 0.8 이 아니라 앞뒤 1쪽 창·0.5 로 본다
const A = words(40, "갑"), B = words(40, "을"), C = words(40, "병");
const half = (t) => t.split(" ").slice(0, 30).join(" "), rest = (t) => t.split(" ").slice(30).join(" ");
v = textlayerVerdict({ pages: [A, B, C], text: "" }, { pages: [{ markdown: A + " " + half(B) }, { markdown: rest(B) + " " + half(C) }, { markdown: rest(C) }] });
T("U9 쪽 경계로 문단이 옮겨간 멀쩡한 문서 → keep(쪽별 0.8 이면 걸렸을 것)", v.mode === "keep" && v.ratio >= 0.8, JSON.stringify(v));
v = textlayerVerdict({ pages: [A, B, C], text: "" }, { pages: [{ markdown: A }, { markdown: words(40, "전혀") }, { markdown: C }] });
T("U10 한 쪽만 통째로 다른 글(낱말 충분) → broken", v.mode === "broken" && v.pageBroken >= 1, JSON.stringify(v));

// 멀쩡한 문서의 마지막 쪽: 첫 글 낱말 8개·OCR 글 12개(경계 문단 4개가 앞 쪽의 첫 글에 들어 있음) → 걸리면 안 된다
const P1 = words(40, "앞쪽"), tail8 = words(8, "끝쪽"), ocrLast = words(8, "끝쪽") + " " + P1.split(" ").slice(36).join(" ");
v = textlayerVerdict({ pages: [P1, tail8], text: "" }, { pages: [{ markdown: P1.split(" ").slice(0, 36).join(" ") }, { markdown: ocrLast }] });
T("U11 멀쩡한 마지막 쪽(첫 글 8·OCR 12, 경계 문단 이웃에 있음) → keep", v.mode === "keep" && v.pageBroken === 0 && v.boundary === 1, JSON.stringify(v));
v = textlayerVerdict({ pages: [P1, tail8], text: "" }, { pages: [{ markdown: P1 }, { markdown: words(12, "복구") }] });
T("U12 마지막 쪽이 첫 글 8·OCR 12 인데 OCR 낱말이 이웃에도 없음 → broken", v.mode === "broken" && v.pageBroken === 1, JSON.stringify(v));

// 공백 차이(«구 분» ↔ «구분») 는 무시한다
const sp = words(40, "서식").split(" ").map((w) => w.length > 4 ? w.slice(0, 2) + " " + w.slice(2) : w).join(" ");
v = textlayerVerdict({ pages: [sp, sp, sp], text: "" }, { pages: [{ markdown: words(40, "서식") }, { markdown: words(40, "서식") }, { markdown: words(40, "서식") }] });
T("U13 첫 글에 낱말 중간 공백이 있어도(서식) OCR 글과 같으면 keep", v.mode === "keep" && v.pageBroken === 0, JSON.stringify(v));
console.log(`\n결과: 통과 ${pass} · 실패 ${fail}`); process.exit(fail ? 1 : 0);
