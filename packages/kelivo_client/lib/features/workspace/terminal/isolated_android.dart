import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:terminal_view/terminal_view.dart';
import 'package:uuid/uuid.dart';

import '../../../icons/lucide_adapter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../navo/access.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/section_card.dart';

const _bridge = MethodChannel('navo/linux_terminal');

String _detail(BuildContext context, bool installed) {
  final code = Localizations.localeOf(context).languageCode;
  const labels = {
    'zh': [
      '请安装与 Navo 同一来源的 Navo Linux 组件，然后点此重试。',
      '离线临时终端，退出后清空。无法访问聊天和工作区文件。',
    ],
    'en': [
      'Install the matching Navo Linux component from the same source, then tap to retry.',
      'Temporary offline terminal. Closing clears its files. Chats and workspace files are not mounted.',
    ],
    'ja': [
      '同じ配布元の Navo Linux をインストールし、タップして再試行してください。',
      'オフライン端末。終了時に消去され、チャットや作業ファイルにはアクセスできません。',
    ],
    'ko': [
      '같은 배포처에서 Navo Linux를 설치하고 눌러서 다시 시도하세요.',
      '종료하면 삭제되는 오프라인 터미널입니다. 채팅과 작업 파일은 연결되지 않습니다.',
    ],
    'es': [
      'Instala Navo Linux del mismo distribuidor y pulsa aquí para reintentar.',
      'Terminal temporal sin conexión. Al salir se borra todo. Sin acceso a chats ni archivos de trabajo.',
    ],
    'de': [
      'Installiere Navo Linux aus derselben Quelle und tippe zum erneuten Versuch.',
      'Temporäres Offline-Terminal ohne Zugriff auf Chats oder Arbeitsdateien. Beim Schließen werden die Dateien gelöscht.',
    ],
    'fr': [
      'Installez Navo Linux depuis la même source puis touchez pour réessayer.',
      'Terminal hors ligne sans accès aux discussions ni aux fichiers de travail. Contenu effacé à la fermeture.',
    ],
  };
  if (code == 'zh' && Localizations.localeOf(context).scriptCode == 'Hant') {
    return installed
        ? '離線暫存終端機，離開後清空。無法存取聊天和工作區檔案。'
        : '請安裝與 Navo 同一來源的 Navo Linux 元件，然後點此重試。';
  }
  return (labels[code] ?? labels['en']!)[installed ? 1 : 0];
}

class IsolatedLinuxRow extends StatefulWidget {
  const IsolatedLinuxRow({super.key});
  @override
  State<IsolatedLinuxRow> createState() => _RowState();
}

class _RowState extends State<IsolatedLinuxRow> with WidgetsBindingObserver {
  bool? _available;
  bool _opening = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<bool> _check() async {
    var ok = false;
    try {
      ok = await _bridge.invokeMethod<bool>('available', {}) ?? false;
    } on Exception {
      ok = false;
    }
    if (mounted) setState(() => _available = ok);
    return ok;
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    try {
      final ok = await _check();
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_detail(context, false))));
        return;
      }
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const _Console()));
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return SectionCard(
      children: [
        IosNavRow(
          icon: Lucide.Terminal,
          label: 'Navo Linux · ${l.terminalTitle}',
          labelMaxLines: null,
          subtitle: _available == null ? null : _detail(context, _available!),
          subtitleMaxLines: null,
          onTap: () => unawaited(_open()),
        ),
      ],
    );
  }
}

class _Console extends StatefulWidget {
  const _Console();
  @override
  State<_Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<_Console> {
  final _owner = ClientAccess.current;
  final _id = const Uuid().v4();
  late final Terminal _term;
  final _bytes = StreamController<List<int>>();
  bool _open = false;
  bool _ended = false;
  Future<void> _call(
    String method, [
    Map<String, Object> args = const {},
  ]) async {
    try {
      await _bridge.invokeMethod<Object?>(method, {'session': _id, ...args});
    } on Exception {
      _finish();
    }
  }

  void _finish() {
    if (_ended) return;
    _ended = true;
    if (mounted) setState(() {});
  }

  void _release() {
    unawaited(_call('close'));
    _finish();
  }

  @override
  void initState() {
    super.initState();
    _owner.track(_release);
    _term = Terminal(maxLines: 3000, platform: TerminalTargetPlatform.android);
    _term.onOutput = (input) {
      if (!_ended && _owner.valid)
        unawaited(_call('write', {'data': utf8.encode(input)}));
    };
    _term.onResize = (w, h, _, _) {
      if (!_ended && _owner.valid)
        unawaited(_call('resize', {'cols': w, 'rows': h}));
    };
    _bytes.stream.transform(const Utf8Decoder(allowMalformed: true)).listen((
      s,
    ) {
      if (mounted && _owner.valid) _term.write(s);
    });
    _bridge.setMethodCallHandler((call) async {
      if (call.arguments['session'] != _id || !_owner.valid || !mounted) return;
      if (call.method == 'output')
        _bytes.add(call.arguments['data'] as Uint8List);
      if (call.method == 'exit') _finish();
    });
    unawaited(
      _call('open').then((_) {
        if (mounted && !_ended) setState(() => _open = true);
      }),
    );
  }

  @override
  void dispose() {
    _owner.untrack(_release);
    _bridge.setMethodCallHandler(null);
    _ended = true;
    unawaited(_call('close'));
    unawaited(_bytes.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: const Text('Alpine Linux 3.23.5')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_detail(context, true)),
            ),
            Expanded(
              child: _open
                  ? TerminalView(
                      _term,
                      autofocus: true,
                      deleteDetection: true,
                      readOnly: _ended,
                    )
                  : Center(
                      child: _ended
                          ? Text(l.workspaceTerminalNotAvailable)
                          : const CircularProgressIndicator(),
                    ),
            ),
            if (_ended)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.workspaceEnvTitle),
              )
            else if (_open)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final item in const {
                      'Esc': '\x1b',
                      'Tab': '\t',
                      'Ctrl+C': '\x03',
                      '←': '\x1b[D',
                      '↓': '\x1b[B',
                      '↑': '\x1b[A',
                      '→': '\x1b[C',
                    }.entries)
                      TextButton(
                        onPressed: () => _term.onOutput?.call(item.value),
                        child: Text(item.key),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
