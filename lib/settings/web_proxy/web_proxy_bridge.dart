import 'dart:convert';

/// Private, document-start shim. Raw MTProxy secrets never enter this script.
String webProxyBridgeScript(String origin, String nonce, String nativeKind) {
  final originJson = jsonEncode(origin);
  final nonceJson = jsonEncode(nonce);
  final kindJson = jsonEncode(nativeKind);
  return '''
(function() {
  'use strict';
  if (window !== window.top || location.origin !== $originJson) return;
  const nonce = $nonceJson, kind = $kindJson;
  const nativePost = kind === 'android'
    ? (v) => window.TelegramWebProxyNative.postMessage(v)
    : kind === 'apple'
      ? (v) => window.webkit.messageHandlers.navoWebProxy.postMessage(v)
      : (v) => window.chrome.webview.postMessage(v);
  const send = (kind, value, seq) => nativePost(JSON.stringify({n: nonce, kind, value, seq}));
  const policy = document.createElement('meta');
  policy.httpEquiv = 'Content-Security-Policy';
  policy.content = "default-src 'none'; base-uri 'none'; child-src 'none'; connect-src $origin wss://" + location.hostname + "; font-src 'none'; form-action 'none'; frame-src 'none'; img-src 'none'; manifest-src 'none'; media-src 'none'; object-src 'none'; script-src 'unsafe-inline'; style-src 'none'; worker-src 'none'";
  const installPolicy = () => {
    if (!document.documentElement) return false;
    document.documentElement.prepend(policy);
    const dns = document.createElement('meta'); dns.httpEquiv = 'x-dns-prefetch-control'; dns.content = 'off'; document.documentElement.prepend(dns);
    return true;
  };
  if (!installPolicy()) {
    const observer = new MutationObserver(() => { if (installPolicy()) observer.disconnect(); });
    observer.observe(document, {childList:true, subtree:true});
  }
  for (const name of ['localStorage','sessionStorage','indexedDB','caches','Worker','SharedWorker','BroadcastChannel','RTCPeerConnection','webkitRTCPeerConnection','WebTransport','WebAssembly','Audio','AudioContext','webkitAudioContext','Notification','PaymentRequest','open']) {
    try { Object.defineProperty(window, name, {value: undefined, configurable:false, writable:false}); } catch (_) {}
  }
  for (const name of ['mediaDevices','clipboard','serviceWorker','geolocation','credentials','storage','permissions','wakeLock','share']) {
    try { Object.defineProperty(navigator, name, {value:undefined, configurable:false, writable:false}); } catch (_) {}
  }
  try { Object.defineProperty(document, 'cookie', {get:()=>'', set:()=>{}, configurable:false}); } catch (_) {}
  for (const name of ['alert','confirm','prompt','print']) { try { Object.defineProperty(window,name,{value:()=>{},configurable:false}); } catch (_) {} }
  const encode = (buffer) => {
    const bytes = new Uint8Array(buffer); if (bytes.length > 1048584) throw Error('WEB frame size');
    let out=''; for(let i=0;i<bytes.length;i+=8192) out+=String.fromCharCode.apply(null,bytes.subarray(i,i+8192)); return btoa(out);
  };
  let callback = null;
  const bridge = {};
  Object.defineProperty(bridge, 'postMessage', {value: (value) => {
    if (typeof value === 'string') { if(value.length > 8192) throw Error('WEB control size'); send('control',value); }
    else if (value instanceof ArrayBuffer) send('frame',encode(value));
    else throw Error('WEB message type');
  }});
  Object.defineProperty(bridge, 'onmessage', {get:()=>callback, set:(value)=>{callback=value;}});
  Object.defineProperty(window, 'TelegramWebProxy', {value:bridge,configurable:false,writable:false});
  Object.defineProperty(window, '__navoWebProxyReceive', {value:(message)=>{
    if(message.n!==nonce) return;
    if(message.kind==='probe') { send('probe',''); return; }
    if(!callback) throw Error('WEB bridge not ready');
    let value=message.value;
    if(message.kind==='frame') { const raw=atob(value); value=Uint8Array.from(raw,c=>c.charCodeAt(0)).buffer; }
    callback({data:value});
    send('ack','',message.seq);
  },configurable:false,writable:false});
})();
''';
}
