import { WidgetHost } from '../../../.dart_tool/telegram-widget-sdk/packages/core/src/host/widget-host';

// This page is the trusted client host, not a page containing the bot HTML.
// The official host sends bot code to a bounded QuickJS worker; only validated
// operations reach the opaque sandboxed renderer iframe.
const bridge = (window as any).chrome.webview;
let host: WidgetHost | undefined;
let serial = 0;
const requests = new Map<number, { resolve: (v: any) => void; reject: (e: any) => void }>();
function event(method: string, args: unknown, request?: number) {
  bridge.postMessage({ method, args, request });
}
function theme(p: any) {
  return { colorScheme: p.colorScheme, params: p.theme, text: { fontSize: p.fontSize } };
}
bridge.addEventListener('message', ({ data: message }: any) => {
  const { method, args } = message;
  switch (method) {
    case 'init': {
      if (host) return;
      const p = args;
      host = new WidgetHost(document.getElementById('widget')!, p.html, {
        theme: theme(p), locale: p.locale, features: ['webAnimations'],
        storage: p.storage, data: { chatData: p.chatData, publicData: p.publicData },
        context: { isCopy: p.isCopy, canQuery: p.canQuery, backgroundQuery: p.backgroundQuery,
          chatType: p.chatType, viewer: p.viewer, wallet: false },
        stoppedLabel: p.failedLabel,
        onResize: (height, anchor) => event('change', { height, anchor }),
        onWatchPublicData: watch => event('watch', watch),
        onCopyText: text => event('copyText', text),
        onAction: action => {
          if (action.kind === 'openLink' || action.kind === 'openTelegramLink') event(action.kind, action.url);
          else if (action.kind === 'haptic') event('haptic', null);
        },
        onStorageCommit: (area, values) => event('storage', { area, values }),
        onRequest: request => new Promise((resolve, reject) => {
          const id = ++serial;
          requests.set(id, { resolve, reject });
          event('request', request, id);
        }),
      });
      break;
    }
    case 'response': {
      const pending = requests.get(args.id);
      if (!pending) break;
      requests.delete(args.id);
      if (args.error) pending.reject('FAILED'); else pending.resolve(args.result);
      break;
    }
    case 'data': host?.setData(args); break;
    case 'theme': host?.setTheme(theme(args)); break;
    case 'visible': host?.setVisible(args); break;
    case 'destroy': host?.destroy(); host = undefined; requests.clear(); break;
  }
});
event('ready', null);
