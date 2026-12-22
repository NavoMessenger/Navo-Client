import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../lib/tdlib/td_read_cache.dart';

const outputPath = 'docs/tdlib-read-audit.json';
const callbacks = {
  '_onUpdate',
  '_handleUpdate',
  '_handleTdUpdate',
  '_onScopedUpdate',
};
const idDetailFallbacks = {
  'lib/chat/gif_store.dart',
  'lib/chat/sticker_store.dart',
};

const timerReasons = <String, String>{
  'lib/app/refresh_rate_scope.dart':
      'Sample local display changes during interaction, stop while idle',
  'lib/call/call_duration_text.dart':
      'Refresh the on-screen call duration in foreground only',
  'lib/chat/live_location_service.dart':
      'Expire authorized shares, check permission and retry outstanding stops only while shares exist',
  'lib/chat/private_note_player.dart':
      'Dismiss private playback when local lock, lifecycle or account changes',
  'lib/settings/web_proxy/web_proxy_transport.dart':
      'Transport heartbeat and outstanding write deadlines for the active web proxy',
  'lib/notifications/push_device_registrar.dart':
      'Protocol device registration renewal; not metadata polling',
  'lib/resource/resource_plaza_view.dart': 'Local carousel playback',
  'lib/plus/plus_runtime.dart':
      'Independent entitlement backend; outside TDLib scope',
  'lib/resource/owner_binding_sheet.dart':
      'Independent resource-binding backend; outside TDLib scope',
  'lib/auth/login_view.dart': 'Local verification-code resend countdown',
  'lib/app/performance_watchdog.dart': 'Local performance metrics sampling',
  'lib/desktop_aux/desktop_aux_window_main.dart':
      'Local story progress / call duration presentation',
  'lib/chat/desktop_camera_capture_view.dart':
      'Local recording duration presentation',
  'lib/tdlib/td_client.dart':
      'Native update receive pump / request deadline expiry; required transport housekeeping',
  'lib/chat/chat_input_bar.dart': 'Local recording duration presentation',
  'lib/chat/inline_emoji_warmup_queue.dart': 'Bounded local emoji warmup queue',
  'lib/chat/chat_view_model.dart':
      'Protocol reporting of viewed channel messages; not a getter',
  'lib/chat/video_player_view.dart': 'Local decoder/playback watchdog',
  'lib/settings/phone_ownership_confirmation_view.dart':
      'Local verification-code countdown',
  'lib/call/call_screen.dart': 'Local call duration presentation',
  'lib/call/group/group_call_screen_picker.dart':
      'Local native screen-preview thumbnails',
  'lib/components/glass_popup_menu.dart': 'Local popup closing animation',
  'lib/ads/owner_ad_carousel.dart': 'Local carousel playback',
};

class ReadAudit extends RecursiveAstVisitor<void> {
  ReadAudit(this.path, this.source);
  final String path;
  final String source;
  final records = <Map<String, Object?>>[];
  final violations = <String>[];
  final timers = <Map<String, Object?>>[];
  final seen = <(int, String)>{};

  String owner(AstNode node) {
    for (AstNode? p = node; p != null; p = p.parent) {
      if (p is MethodDeclaration) return p.name.lexeme;
      if (p is FunctionDeclaration) return p.name.lexeme;
    }
    return '<initializer>';
  }

  int line(AstNode node) =>
      '\n'.allMatches(source.substring(0, node.offset)).length + 1;
  void record(AstNode node, String method, {bool wrapper = false}) {
    final at = line(node);
    if (!seen.add((at, method))) return;
    final location = owner(node);
    final category = wrapper
        ? 'dynamic-wrapper'
        : TdReadCache.methods.contains(method)
        ? 'subscription-cache'
        : TdReadCache.transientMethods.contains(method)
        ? 'id-detail-bootstrap'
        : method.startsWith('search') ||
              method == 'getChatHistory' ||
              method.contains('History') ||
              method.contains('Transactions') ||
              method.startsWith('load')
        ? 'on-demand-search-pagination'
        : 'on-demand-protocol-or-query-only';
    final reason = switch (category) {
      'subscription-cache' =>
        'TdClient client-scoped cache; bootstrap only if unknown; live update merge; explicit refresh/command invalidation permitted',
      'id-detail-bootstrap' =>
        'ID-only update projects cached metadata; getter needed for unknown items; concurrent reads coalesced',
      'dynamic-wrapper' =>
        'Runtime request type is routed through TdClient policy; injected transports/test engines retain their protocol contract',
      'on-demand-search-pagination' =>
        'User query/cursor/media or transaction page; result is not replaceable with entity updates',
      _ =>
        'Page/action/protocol data with no complete retained-update contract; not globally memoized (including auth and security checks)',
    };
    records.add({
      'file': path,
      'line': at,
      'owner': location,
      'method': method,
      'category': category,
      'reason': reason,
    });
    if (method == 'getCurrentState' &&
        !const {
          'refreshUnreadCounts',
          'loadActiveEmojiReactions',
          '_loadActiveEmojiReactionsOnce',
        }.contains(location)) {
      violations.add(
        '$path:$at getCurrentState outside explicit refresh/missing reaction bootstrap',
      );
    }
    for (AstNode? p = node.parent; p != null; p = p.parent) {
      if (p is InstanceCreationExpression &&
          p.constructorName.toSource() == 'Timer.periodic') {
        violations.add(
          '$path:$at read inside periodic timer requires a reviewed protocol exception',
        );
      }
      if (p is MethodInvocation &&
          p.methodName.name == 'periodic' &&
          const {'Timer', 'Stream'}.contains(p.target?.toSource())) {
        violations.add(
          '$path:$at read inside periodic timer requires a reviewed protocol exception',
        );
      }
    }
  }

  void timer(AstNode node, ArgumentList arguments) {
    final at = line(node);
    if (!seen.add((at, 'Timer.periodic'))) return;
    final reason = timerReasons[path];
    timers.add({
      'file': path,
      'line': at,
      'owner': owner(node),
      'interval': arguments.arguments.isEmpty
          ? ''
          : arguments.arguments.first.toSource(),
      'reason': reason ?? 'UNREVIEWED',
    });
    if (reason == null)
      violations.add('$path:$at periodic timer needs a documented purpose');
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.toSource() == 'Timer.periodic')
      timer(node, node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    if (node.key is SimpleStringLiteral &&
        (node.key as SimpleStringLiteral).value == '@type' &&
        node.value is SimpleStringLiteral) {
      final method = (node.value as SimpleStringLiteral).value;
      if (RegExp(r'^(get|search|load)[A-Z]').hasMatch(method))
        record(node, method);
    }
    super.visitMapLiteralEntry(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name;
    if (method == 'periodic' && node.target?.toSource() == 'Timer')
      timer(node, node.argumentList);
    if (const {
      'query',
      'queryTo',
      '_query',
      '_queryTo',
      '_queryHeader',
      'action',
      'send',
      'sendTo',
      'broadcast',
    }.contains(method)) {
      final args = node.argumentList.arguments;
      if (args.isNotEmpty && args.first is SimpleStringLiteral) {
        final type = (args.first as SimpleStringLiteral).value;
        if (RegExp(r'^(get|search|load)[A-Z]').hasMatch(type))
          record(node, type);
      } else if (args.isNotEmpty && args.first is! SetOrMapLiteral) {
        record(node, method, wrapper: true);
      }
    }
    if (const {
      'getUserFullInfo',
      'getSupergroupFullInfo',
      'getBasicGroupFullInfo',
    }.contains(method)) {
      for (final arg
          in node.argumentList.arguments.whereType<NamedArgument>()) {
        if (arg.name.lexeme == 'force' &&
            arg.argumentExpression.toSource() == 'true' &&
            !owner(node).toLowerCase().contains('refresh') &&
            !owner(node).toLowerCase().contains('retry')) {
          violations.add(
            '$path:${line(node)} unconditional full-info force outside explicit refresh/retry',
          );
        }
      }
    }
    // ID-only collection fallbacks are the only update-driven full-list getters.
    if (const {
          '_reloadFavorites',
          '_reloadRecent',
          '_reloadInstalled',
          '_loadSaved',
        }.contains(method) &&
        callbacks.contains(owner(node)) &&
        !idDetailFallbacks.contains(path)) {
      violations.add(
        '$path:${line(node)} update callback re-queries a whole collection',
      );
    }
    super.visitMethodInvocation(node);
  }
}

void main(List<String> args) {
  final records = <Map<String, Object?>>[];
  final violations = <String>[];
  final timers = <Map<String, Object?>>[];
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final source = file.readAsStringSync();
    final audit = ReadAudit(file.path, source);
    parseString(content: source, throwIfDiagnostics: false).unit.accept(audit);
    records.addAll(audit.records);
    timers.addAll(audit.timers);
    violations.addAll(audit.violations);
  }
  final result =
      '${const JsonEncoder.withIndent('  ').convert({'version': 2, 'note': 'Static call sites, not network traffic. Native auxiliary engines delegate TDLib commands to the main host; native td_send/receive and media protocols are retained.', 'reads': records, 'timers': timers})}\n';
  if (args.contains('--write')) File(outputPath).writeAsStringSync(result);
  String semantic(String value) {
    final object = jsonDecode(value) as Map<String, dynamic>;
    final reads = [...object['reads'] as List, ...?object['timers'] as List?];
    return jsonEncode([
      for (final row in reads) {...row as Map<String, dynamic>}..remove('line'),
    ]);
  }

  if (!args.contains('--write') &&
      (!File(outputPath).existsSync() ||
          semantic(File(outputPath).readAsStringSync()) != semantic(result))) {
    violations.add(
      'TDLib audit inventory changed; review each new call and run dart run tool/audit_tdlib_reads.dart --write',
    );
  }
  for (final violation in violations) {
    stderr.writeln(violation);
  }
  stdout.writeln(
    'TDLib audit: ${records.length} read/wrapper sites, ${timers.length} reviewed timers, ${violations.length} violations.',
  );
  if (violations.isNotEmpty) exitCode = 1;
}
