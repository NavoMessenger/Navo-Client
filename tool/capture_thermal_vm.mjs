// Capture only the app's fixed-schema thermal records, without dumping chat logs
// or requesting the VM's very large CPU function table. Requires Node 22+.
// node tool/capture_thermal_vm.mjs URL_FILE OUTPUT_FILE DURATION_SECONDS
// URL_FILE contains the discovered local Dart VM service HTTP URL (keep private).
import fs from 'node:fs';

const [urlFile, outputFile, durationText] = process.argv.slice(2);
const duration = Number(durationText);
if (!urlFile || !outputFile || !Number.isFinite(duration) || duration <= 0) {
  throw new Error('Usage: capture_thermal_vm.mjs URL_FILE OUTPUT_FILE DURATION_SECONDS');
}
const url = new URL(fs.readFileSync(urlFile, 'utf8').trim());
if (!['http:', 'https:'].includes(url.protocol)) throw new Error('Expected HTTP VM service URL');
url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
url.pathname = url.pathname.replace(/\/?$/, '/') + 'ws';
const socket = new WebSocket(url);
let buffer = '';
let records = 0;
let timer;
const pending = new Map();
let nextId = 0;
function rpc(method, params) {
  return new Promise((resolve, reject) => {
    const id = String(++nextId);
    const timeout = setTimeout(() => { pending.delete(id); reject(new Error('VM subscription timeout')); }, 10000);
    pending.set(id, { resolve, reject, timeout });
    socket.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
  });
}
function consume(line) {
  const marker = '[thermal] ';
  const start = line.indexOf(marker);
  if (start < 0) return;
  try {
    const record = JSON.parse(line.slice(start + marker.length));
    if (record.work_schema !== 1 || record.work_build_mode !== 'profile') return;
    record.capture_utc = new Date().toISOString();
    fs.appendFileSync(outputFile, marker + JSON.stringify(record) + '\n', { mode: 0o600 });
    records++;
  } catch { /* Never persist unrelated or incomplete application output. */ }
}
socket.addEventListener('message', ({ data }) => {
  const message = JSON.parse(data);
  if (message.id) {
    const request = pending.get(message.id);
    if (!request) return;
    pending.delete(message.id);
    clearTimeout(request.timeout);
    if (message.error) request.reject(new Error('VM subscription rejected'));
    else request.resolve(message.result);
    return;
  }
  const event = message.params?.event;
  if (event?.kind !== 'WriteEvent' || !event.bytes) return;
  buffer += Buffer.from(event.bytes, 'base64').toString('utf8');
  let end;
  while ((end = buffer.indexOf('\n')) >= 0) {
    consume(buffer.slice(0, end));
    buffer = buffer.slice(end + 1);
  }
  if (buffer.length > 65536) buffer = ''; // Bound malformed/unrelated output.
});
await new Promise((resolve, reject) => {
  socket.addEventListener('open', resolve, { once: true });
  socket.addEventListener('error', () => reject(new Error('VM connection failed')), { once: true });
});
await rpc('streamListen', { streamId: 'Stdout' });
await rpc('streamListen', { streamId: 'Stderr' });
console.log('Thermal capture started');
await new Promise(resolve => {
  timer = setTimeout(resolve, duration * 1000);
  socket.addEventListener('close', resolve, { once: true });
});
clearTimeout(timer);
consume(buffer);
socket.close();
console.log(`Thermal capture finished: ${records} records`);
if (!records) process.exitCode = 1;

// A suspended iOS process may never acknowledge the WebSocket close handshake.
// All records are synchronously saved; bound shutdown without keeping it alive.
setTimeout(() => process.exit(process.exitCode ?? 0), 2000).unref();
