import 'dart:convert';
import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import '../lib/tdlib/td_read_cache.dart';

const outputPath = 'docs/client-report-audit.json';
const reportMethods = {
  'viewMessages',
  'openMessageContent',
  'openStory',
  'closeStory',
  'openChat',
  'closeChat',
  'sendChatAction',
  'setChatDraftMessage',
  'readAllChatMentions',
  'readAllChatReactions',
  'readAllForumTopicMentions',
  'readAllForumTopicReactions',
  'readAllDirectMessagesChatTopicReactions',
  'registerDevice',
  'processPushNotification',
  'removeNotification',
  'removeNotificationGroup',
  'setNetworkType',
  'setOption',
  'sendCallSignalingData',
  'setGroupCallParticipantIsSpeaking',
  'clickAnimatedEmojiMessage',
  'viewPremiumFeature',
};
const backendMethods = {
  'reportEvent',
  'recordRecentView',
  'claimInstallByTg',
  'reportEntryVerification',
  'reportCreative',
  'logEvent',
  'logAppOpen',
  'setAnalyticsCollectionEnabled',
};

class ReportAudit extends RecursiveAstVisitor<void> {
  ReportAudit(this.path, this.source);
  final String path, source;
  final rows = <Map<String, Object?>>[];
  final violations = <String>[];
  int line(AstNode node) =>
      '\n'.allMatches(source.substring(0, node.offset)).length + 1;
  String owner(AstNode node) {
    for (AstNode? p = node; p != null; p = p.parent) {
      if (p is MethodDeclaration) return p.name.lexeme;
      if (p is FunctionDeclaration) return p.name.lexeme;
    }
    return '<initializer>';
  }

  void record(AstNode node, String method, String kind) {
    rows.add({
      'file': path,
      'line': line(node),
      'owner': owner(node),
      'method': method,
      'kind': kind,
    });
    for (AstNode? p = node.parent; p != null; p = p.parent) {
      if (p is MethodInvocation &&
          p.methodName.name == 'read' &&
          p.target?.toSource().contains('Cache') == true) {
        violations.add(
          '$path:${line(node)} report command must bypass read cache',
        );
      }
    }
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    if (node.key is SimpleStringLiteral &&
        node.value is SimpleStringLiteral &&
        (node.key as SimpleStringLiteral).value == '@type') {
      final method = (node.value as SimpleStringLiteral).value;
      if (reportMethods.contains(method)) record(node, method, 'tdlib-command');
    }
    super.visitMapLiteralEntry(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name;
    if (method == 'post' ||
        method == 'postUrl' ||
        method == 'put' ||
        method == 'patch') {
      record(node, method, 'backend-http-boundary-review');
    }
    if (method == 'callFunction' ||
        method == 'callRpc' ||
        method == 'requestForTelegram') {
      record(node, method, 'backend-protocol-wrapper-review');
    }
    if (backendMethods.contains(method))
      record(node, method, 'backend-or-sdk-report');
    if (method == 'report' ||
        method == 'send' ||
        method == 'sendTo' ||
        method == 'queryTo') {
      final first = node.argumentList.arguments.firstOrNull;
      if (first != null && first is! SetOrMapLiteral)
        record(node, method, 'dynamic-transport-review');
    }
    super.visitMethodInvocation(node);
  }
}

void main(List<String> args) {
  final violations = <String>[
    for (final method in reportMethods)
      if (TdReadCache.methods.contains(method) ||
          TdReadCache.transientMethods.contains(method))
        'Report command $method must not enter read cache',
  ];
  final rows = <Map<String, Object?>>[];
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final source = file.readAsStringSync();
    final audit = ReportAudit(file.path, source);
    parseString(content: source, throwIfDiagnostics: false).unit.accept(audit);
    rows.addAll(audit.rows);
    violations.addAll(audit.violations);
  }
  final result =
      '${const JsonEncoder.withIndent('  ').convert({'version': 1, 'note': 'Static reporting and dynamic transport call sites; not traffic or server acceptance. Native and SDK lifecycle review is documented in client-reporting-2026-10-21.md.', 'reports': rows})}\n';
  if (args.contains('--write')) File(outputPath).writeAsStringSync(result);
  String semantic(String value) => jsonEncode([
    for (final row in (jsonDecode(value) as Map)['reports'] as List)
      {...row as Map<String, dynamic>}..remove('line'),
  ]);
  if (!args.contains('--write') &&
      (!File(outputPath).existsSync() ||
          semantic(File(outputPath).readAsStringSync()) != semantic(result))) {
    violations.add(
      'Report inventory changed; review and regenerate with --write',
    );
  }
  for (final violation in violations) {
    stderr.writeln(violation);
  }
  stdout.writeln(
    '${rows.length} reporting/wrapper sites; ${violations.length} violations',
  );
  if (violations.isNotEmpty) exitCode = 1;
}
