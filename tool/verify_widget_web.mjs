// Browser acceptance of the packaged sandbox and native-host message contract.
// Does not claim WebView2/Windows device acceptance.
import { chromium } from '../.dart_tool/telegram-widget-sdk/node_modules/@playwright/test/index.mjs';
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { resolve, extname } from 'node:path';
import assert from 'node:assert/strict';
const root = resolve('assets/telegram_widget');
const server = createServer(async (req, res) => {
  const path = new URL(req.url, 'http://localhost').pathname;
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
  if (!/^\/test\/(index.html|assets\/[\w.-]+)$/.test(path)) { res.writeHead(404).end(); return; }
  try {
    const file = path.slice('/test/'.length);
    res.setHeader('Content-Type', ({'.js':'text/javascript','.wasm':'application/wasm','.html':'text/html'})[extname(file)]);
    res.end(await readFile(resolve(root, file)));
  } catch { res.writeHead(404).end(); }
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
let browser;
try {
  browser = await chromium.launch({ channel: 'chrome', headless: true });
  const page = await browser.newPage();
  const messages = [];
  const network = [];
  page.on('request', req => { if (/^https?:/.test(req.url()) && !req.url().startsWith('http://127.0.0.1:')) network.push(req.url()); });
  page.on('pageerror', error => console.error('PAGE:',error.message));
  await page.exposeFunction('__receive', event => messages.push(event));
  await page.addInitScript(() => {
    if (window !== window.top) return;
    window.chrome.webview = {
      postMessage: event => { window.__receive(event); if (event.method === 'ready') window.__ready = true; },
      addEventListener: (_, handler) => { window.__deliver = data => handler({data}); },
    };
  });
  await page.goto(`http://127.0.0.1:${server.address().port}/test/index.html`);
  await page.waitForFunction(() => window.__ready);
  const html = `<button id="play">Play</button><p id="result"></p><script>
    document.getElementById('play').onclick = async () => {
      const n = Number(localStorage.getItem('score') || '0') + 1;
      localStorage.setItem('score', String(n));
      document.getElementById('play').textContent = 'Score ' + n;
      const response = await TelegramWidget.request('score:' + n);
      document.getElementById('result').textContent = response.result;
    };
    try { fetch('https://example.com/widget-must-not-fetch'); } catch (_) {}
  </script>`;
  const params = { html, width: 360, locale: 'en-US', colorScheme: 'light', theme: {}, fontSize: 16, canQuery:true,
    chatType:'private', viewer:{id:42,firstName:'Test'}, storage:{local:{score:'7'},session:{}}, chatData:'', publicData:'' };
  await page.evaluate(params => window.__deliver({method:'init',args:params}), params);
  const frame = page.frameLocator('iframe');
  await frame.getByRole('button', {name:'Play', exact:true}).click();
  await frame.getByRole('button', {name:'Score 8', exact:true}).waitFor();
  await page.waitForTimeout(100);
  const request = messages.find(x => x.method === 'request');
  assert.equal(request?.args.data, 'score:8');
  assert(messages.some(x => x.method === 'storage' && x.args.area === 'local' && x.args.values.score === '8'));
  await page.evaluate(id => window.__deliver({method:'response',args:{id,result:{result:'Accepted'}}}), request.request);
  await frame.getByText('Accepted', {exact:true}).waitFor();
  assert(messages.some(x => x.method === 'change' && x.args.height >= 50));
  await page.evaluate(() => {
    window.__deliver({method:'visible',args:false});
    window.__deliver({method:'theme',args:{colorScheme:'dark',theme:{text_color:'#ffffff'},fontSize:20}});
    window.__deliver({method:'data',args:{chatData:'updated',publicData:'shared'}});
    window.__deliver({method:'visible',args:true});
  });
  await frame.getByRole('button', {name:'Score 8', exact:true}).waitFor();
  assert.equal(network.length, 0, 'Widget must never make network requests');
  await page.evaluate(() => window.__deliver({method:'destroy'}));
  assert.equal(await page.locator('iframe').count(), 0);
  console.log('PASS: packaged QuickJS WASM, rendering, trusted click, storage, bot request/answer, sizing, theme/data/visibility preserve game state, network isolation, destroy');
} finally { await browser?.close(); await new Promise(r => server.close(r)); }
