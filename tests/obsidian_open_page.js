// 안내 페이지(caddy/open.html) 시험: 스크립트를 꺼내 최소 가짜 DOM 에서 실행(브라우저·jsdom 불필요). 사용: node obsidian_open_page.js <kit>
const fs = require('fs'), vm = require('vm'), cr = require('crypto'), path = require('path');
const kit = process.argv[2], html = fs.readFileSync(path.join(kit, 'caddy/open.html'), 'utf8'), vc = fs.readFileSync(path.join(kit, 'caddy/vault.caddy'), 'utf8');
let fails = 0, n = 0; const A = (c, m) => { n++; if (c) console.log('PASS  ' + m); else { console.log('FAIL  ' + m); fails++; } };
const one = t => { const m = [...html.matchAll(new RegExp('<' + t + '>([\\s\\S]*?)</' + t + '>', 'g'))]; return m.length === 1 ? m[0][1] : null; };
const sh = s => 'sha256-' + cr.createHash('sha256').update(s, 'utf8').digest('base64');
const script = one('script'), style = one('style');
A(script && style, '<script>·<style> 각 1개');
A(vc.includes(`script-src '${sh(script)}'`), 'CSP script-src 해시 = 인라인 스크립트 sha256');
A(vc.includes(`style-src '${sh(style)}'`), 'CSP style-src 해시 = 인라인 스타일 sha256');
A(!/unsafe-inline|unsafe-eval|https?:|\*/.test(vc.match(/Content-Security-Policy "([^"]*)"/)[1]), 'CSP 에 unsafe-*·외부 출처·와일드카드 없음');
A(!/<script[^>]*\ssrc=|<link|<img|<iframe|<form|<object|<embed|https?:\/\/|\sstyle=|\son[a-z]+=|innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function|fetch\(|XMLHttpRequest|sendBeacon|WebSocket|localStorage|sessionStorage|document\.cookie|indexedDB|replaceState|pushState/i.test(html.replace(/<meta name="referrer"[^>]*>/, '')),
  '외부 자원·인라인 style·이벤트 속성·innerHTML·네트워크·저장소·history 조작 없음');
A(/passphrase|암호문/.test(html) && !/<input|type="password"/i.test(html), '암호문 입력란 없음(안내문만)');

function el(id) { const L = {}; return { id, hidden: false, className: '', textContent: '', value: '', open: false, attrs: {}, L,
  addEventListener(t, f) { (L[t] = L[t] || []).push(f); }, setAttribute(k, v) { this.attrs[k] = String(v); }, removeAttribute(k) { delete this.attrs[k]; }, getAttribute(k) { return this.attrs[k]; },
  select() { this.selected = true; }, setSelectionRange() {}, fire(t) { (L[t] || []).forEach(f => f.call(this)); } }; }
function run(hash, opt = {}) {
  const ids = {}; for (const i of ['good', 'bad', 'copy', 'next', 'open', 'det', 'sum', 'uri']) ids[i] = el(i);
  ids.good.hidden = true; ids.bad.hidden = true; ids.next.hidden = true; ids.open.hidden = true; ids.copy.textContent = 'URI 복사'; ids.copy.className = 'btn pri'; ids.sum.textContent = 'URI 보기 ▾';
  const clip = []; let timers = [], reqs = 0, created = [];
  const document = { getElementById: i => ids[i], createElement: () => { const e = el('tmp'); created.push(e); return e; }, body: { appendChild() {}, removeChild() {} },
    execCommand: c => { clip.push('exec:' + created[created.length - 1].value); return opt.execOK !== false; } };
  document.execCommand = document.execCommand;
  const nav = opt.noClipboard ? {} : { clipboard: { writeText: t => opt.clipFail ? Promise.reject(new Error('x')) : (clip.push('api:' + t), Promise.resolve()) } };
  const w = { addEventListener(t, f) { (w.L[t] = w.L[t] || []).push(f); }, L: {} };
  const ctx = { document, location: { hash }, navigator: nav, window: w, setTimeout: (f, ms) => { timers.push([f, ms]); return timers.length; }, clearTimeout() {}, Promise, String };
  vm.runInNewContext(script, ctx);
  return { ids, clip, timers, created, w, ctx };
}
const OKURI = "obsidian://setuplivesync?settings=%5BDUMMY%5D%3Aabc.DEF_123-~!*'()%2B";
let r = run('#' + OKURI);
A(!r.ids.good.hidden && r.ids.bad.hidden && r.ids.uri.value === OKURI && r.ids.open.attrs.href === OKURI && !r.ids.open.hidden, '유효: 본문 표시·오류 숨김·URI 상자·«열기» href');
A(r.ids.det.open === false && r.ids.next.hidden, '유효: URI 상자는 접힘·다음 단계 안내는 복사 전 숨김');
const tick = () => new Promise(r => setImmediate(r));
(async () => {
  r.ids.copy.fire('click'); await tick(); await tick();
  A(r.clip[0] === 'api:' + OKURI, '복사: clipboard.writeText 에 URI 그대로');
  A(r.ids.copy.textContent === '복사됨 ✓' && !r.ids.next.hidden && /<div id="next"[^>]*>Obsidian → Self-hosted LiveSync 설정 → Use the Setup URI 에 붙여넣기 → 관리자에게 따로 받은 암호문 입력 → 가져오기\(fetch\)<\/div>/.test(html), '복사 뒤 «복사됨 ✓» + 다음 단계 안내');
  A(r.timers.length === 1 && r.timers[0][1] === 3000, '3초 뒤 되돌림 타이머');
  r.timers[0][0](); A(r.ids.copy.textContent === 'URI 복사', '타이머 후 라벨 복원');
  r.ids.det.open = true; r.ids.det.fire('toggle'); A(/접기/.test(r.ids.sum.textContent), '펼치면 요약 문구 변경');
  r.ids.uri.fire('click'); A(r.ids.uri.selected === true, 'URI 상자 클릭 → 전체 선택');
  let f = run('#' + OKURI, { clipFail: true }); f.ids.copy.fire('click'); await tick(); await tick();
  A(f.clip[0] === 'exec:' + OKURI && f.ids.copy.textContent === '복사됨 ✓', 'clipboard 거부 → execCommand 대체 경로');
  f = run('#' + OKURI, { noClipboard: true }); f.ids.copy.fire('click'); await tick(); await tick();
  A(f.clip[0] === 'exec:' + OKURI, 'clipboard API 없음 → execCommand');
  f = run('#' + OKURI, { clipFail: true, execOK: false }); f.ids.copy.fire('click'); await tick(); await tick();
  A(f.ids.det.open === true && f.ids.uri.selected && f.ids.copy.textContent !== '복사됨 ✓' && f.ids.next.hidden, '복사 모두 실패 → 성공 표시 안 함·URI 상자 펼침+선택');
  const bads = { '빈 해시': '', '# 만': '#', 'javascript:': '#javascript:alert(1)', '스크립트 태그': '#<script>alert(1)</script>', '따옴표 탈출': "#obsidian://setuplivesync?settings=a\"onmouseover=\"x",
    '작은따옴표+꺾쇠': "#obsidian://setuplivesync?settings=a'><img src=x>", '다른 스킴 접두': '#obsidian://other?settings=abc', '접두 앞 공백': '# obsidian://setuplivesync?settings=abc', '값 없음': '#obsidian://setuplivesync?settings=',
    '공백 포함(잘림)': '#obsidian://setuplivesync?settings=abc def', '줄바꿈': '#obsidian://setuplivesync?settings=abc\ndef', '깨진 %': '#obsidian://setuplivesync?settings=abc%2', '깨진 %zz': '#obsidian://setuplivesync?settings=abc%zz',
    '추가 파라미터': '#obsidian://setuplivesync?settings=abc&x=1', '프래그먼트 중첩': '#obsidian://setuplivesync?settings=abc#x', '대문자 스킴': '#OBSIDIAN://setuplivesync?settings=abc', '백틱': '#obsidian://setuplivesync?settings=a`b',
    '세미콜론': '#obsidian://setuplivesync?settings=a;b', '역슬래시': '#obsidian://setuplivesync?settings=a\\b', '비ASCII': '#obsidian://setuplivesync?settings=가나다', '널문자': '#obsidian://setuplivesync?settings=a\u0000b' };
  for (const [k, h] of Object.entries(bads)) { const b = run(h); A(b.ids.good.hidden && !b.ids.bad.hidden && b.ids.uri.value === '' && !b.ids.open.attrs.href && b.ids.open.hidden, '거부: ' + k); }
  const big = '#obsidian://setuplivesync?settings=' + 'A'.repeat(8000 - 'obsidian://setuplivesync?settings='.length);
  A(!run(big).ids.good.hidden, '길이 정확히 8000 허용'); A(run(big + 'A').ids.good.hidden, '길이 8001 거부'); A(run('#obsidian://setuplivesync?settings=' + 'A'.repeat(200000)).ids.good.hidden, '200000자 거부(즉시)');
  const t0 = Date.now(); run('#obsidian://setuplivesync?settings=' + '%41'.repeat(2600) + '%'); A(Date.now() - t0 < 200, '병적 입력에도 정규식 즉시 종료');
  const h = run('#' + OKURI); h.ctx.location.hash = '#javascript:1'; h.w.L.hashchange.forEach(f => f()); A(h.ids.good.hidden && !h.ids.bad.hidden && !h.ids.uri.value, 'hashchange 로 재검증(잘못된 값이면 숨김)');
  // 복사 버튼은 잘못된 해시에서 눌려도 아무것도 복사하지 않음(숨김이지만 방어)
  const z = run('#<b>'); z.ids.copy.fire('click'); await tick(); A(z.clip.length === 0, '잘못된 해시 + 클릭 → 복사 없음');
  console.log(`== open.html 스크립트·CSP: ${n - fails} 통과 ${fails} 실패 ==`); process.exit(fails ? 1 : 0);
})();
