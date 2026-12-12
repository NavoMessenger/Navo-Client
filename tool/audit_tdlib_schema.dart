import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crypto/crypto.dart';

const manifestPath = 'tool/tdlib_schema.json';
typedef TdSchema = Map<String, ({Map<String, String> fields, String result})>;

Map<String, String> readProvenance(String path) => {
  for (final line in File(path).readAsLinesSync())
    if (line.startsWith('tdlib_commit ') || line.startsWith('patch '))
      line.startsWith('patch ') ? line.split(' ')[1] : 'tdlib_commit': line
          .split(' ')
          .last,
};

/// Validate the schema against every shipped artifact and its local patches.
TdSchema loadSchema({bool refresh = false, String? schemaPath}) {
  final pinned = readProvenance('macos/tdjson/provenance.txt');
  for (final path in [
    'android/tdjson/provenance-arm64-v8a.txt',
    'ios/tdjson/provenance-device.txt',
    'ios/tdjson/provenance-simulator.txt',
  ]) {
    final other = readProvenance(path);
    if (jsonEncode(other) != jsonEncode(pinned)) {
      throw StateError('TDLib schema/patch divergence: $path');
    }
  }
  for (final entry in pinned.entries) {
    if (entry.key == 'tdlib_commit') continue;
    final file = File('third_party/tdlib-patches/${entry.key}');
    if (sha256.convert(file.readAsBytesSync()).toString() != entry.value) {
      throw StateError('TDLib patch has changed: ${entry.key}');
    }
  }
  if (refresh || schemaPath != null) {
    String text;
    if (schemaPath != null) {
      text = File(schemaPath).readAsStringSync();
    } else {
      final result = Process.runSync('git', [
        '-C',
        '.tdlib-build/td',
        'show',
        '${pinned['tdlib_commit']}:td/generate/scheme/td_api.tl',
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'Pinned TDLib source unavailable; use --schema <td_api.tl> with --refresh.',
        );
      }
      text = result.stdout as String;
    }
    final schema = parseSchema(text);
    for (final patch in pinned.keys.where((key) => key != 'tdlib_commit')) {
      var inSchema = false;
      for (final line in File(
        'third_party/tdlib-patches/$patch',
      ).readAsLinesSync()) {
        if (line.startsWith('diff --git ')) inSchema = false;
        if (line.startsWith('+++ b/td/generate/scheme/td_api.tl')) {
          inSchema = true;
          continue;
        }
        if (!inSchema) continue;
        if (line.startsWith('-') && !line.startsWith('---')) {
          for (final name in parseSchema(line.substring(1)).keys) {
            schema.remove(name);
          }
        }
        if (line.startsWith('+')) schema.addAll(parseSchema(line.substring(1)));
      }
    }
    File(manifestPath).writeAsStringSync(
      jsonEncode({
        'provenance': pinned,
        'upstream_schema_sha256': sha256.convert(utf8.encode(text)).toString(),
        'constructors': {
          for (final entry in schema.entries)
            entry.key: {
              'fields': entry.value.fields,
              'result': entry.value.result,
            },
        },
      }),
    );
  }
  final manifest = jsonDecode(File(manifestPath).readAsStringSync()) as Map;
  if (jsonEncode(manifest['provenance']) != jsonEncode(pinned)) {
    throw StateError(
      'Schema manifest is stale. Run with --refresh against the pinned source.',
    );
  }
  return {
    for (final entry in (manifest['constructors'] as Map).entries)
      entry.key as String: (
        fields: Map<String, String>.from(entry.value['fields'] as Map),
        result: entry.value['result'] as String,
      ),
  };
}

Map<String, ({Map<String, String> fields, String result})> parseSchema(
  String text,
) {
  final types = <String, ({Map<String, String> fields, String result})>{};
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('//') || !line.endsWith(';')) continue;
    final match = RegExp(r'^(\w+)\s*(.*?)\s*=\s*(\w+);$').firstMatch(line);
    if (match == null) continue;
    final fields = <String, String>{};
    for (final field in RegExp(r'(\w+):([^\s]+)').allMatches(match.group(2)!)) {
      fields[field.group(1)!] = field.group(2)!;
    }
    types[match.group(1)!] = (fields: fields, result: match.group(3)!);
  }
  return types;
}

class SchemaAudit extends RecursiveAstVisitor<void> {
  SchemaAudit(this.path, this.source, this.schema);
  final String path, source;
  final Map<String, ({Map<String, String> fields, String result})> schema;
  final findings = <Map<String, Object?>>[];
  int checked = 0;

  String? string(Expression expression) =>
      expression is StringLiteral ? expression.stringValue : null;

  Map<String, Expression> entries(SetOrMapLiteral node) {
    final result = <String, Expression>{};
    void collect(CollectionElement element) {
      if (element is MapLiteralEntry) {
        if (string(element.key) case final key?) result[key] = element.value;
      } else if (element is IfElement) {
        collect(element.thenElement);
        if (element.elseElement case final other?) collect(other);
      } else if (element is ForElement) {
        collect(element.body);
      }
    }

    for (final element in node.elements) {
      collect(element);
    }
    return result;
  }

  void issue(AstNode node, String type, String field, String problem) {
    findings.add({
      'file': path,
      'line': '\n'.allMatches(source.substring(0, node.offset)).length + 1,
      'type': type,
      'field': field,
      'problem': problem,
    });
  }

  void check(AstNode node, String? name, Map<String, Expression> values) {
    final definition = schema[name];
    if (name != null &&
        definition == null &&
        !const {'navoChatHistoryCleared', 'navoChatLeft'}.contains(name)) {
      issue(node, name, '@type', 'unknown constructor');
    }
    if (name != null && definition != null) {
      checked++;
      for (final entry in values.entries) {
        if (entry.key.startsWith('@')) continue;
        final expected = definition.fields[entry.key];
        if (expected == null) {
          issue(entry.value, name, entry.key, 'unknown field');
          continue;
        }
        final value = entry.value;
        if (value is SetOrMapLiteral) {
          final child = entries(value)['@type'];
          final childName = child == null ? null : string(child);
          if (childName != null &&
              schema.containsKey(childName) &&
              expected != childName &&
              expected != schema[childName]!.result) {
            issue(value, name, entry.key, 'expects $expected, got $childName');
          }
        }
        if (value is StringLiteral &&
            expected != 'string' &&
            expected != 'bytes' &&
            !(expected == 'int64' &&
                (value.stringValue == null ||
                    int.tryParse(value.stringValue!) != null))) {
          issue(value, name, entry.key, 'expects $expected, got string');
        }
        if (value is BooleanLiteral && expected != 'Bool') {
          issue(value, name, entry.key, 'expects $expected, got Bool');
        }
        if (value is IntegerLiteral &&
            !const {'int32', 'int53', 'int64', 'double'}.contains(expected)) {
          issue(value, name, entry.key, 'expects $expected, got integer');
        }
      }
    }
  }

  @override
  void visitSetOrMapLiteral(SetOrMapLiteral node) {
    final values = entries(node);
    final type = values['@type'];
    check(node, type == null ? null : string(type), values);
    super.visitSetOrMapLiteral(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!const {'query', 'request', 'action'}.contains(node.methodName.name)) {
      super.visitMethodInvocation(node);
      return;
    }
    final args = node.argumentList.arguments;
    for (var i = 0; i + 1 < args.length; i++) {
      final name = string(args[i].argumentExpression);
      final next = args[i + 1].argumentExpression;
      if (name != null &&
          next is SetOrMapLiteral &&
          (schema.containsKey(name) ||
              (path.startsWith('lib/call/group/') &&
                  const {
                    'query',
                    'request',
                    'action',
                  }.contains(node.methodName.name)))) {
        check(next, name, entries(next));
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// Validate constructed JSON too, including values hidden behind helpers,
/// spreads and runtime type names that the literal audit cannot resolve.
List<String> validateTdObject(
  Object? value,
  TdSchema schema, {
  String? expected,
  String path = r'$',
}) {
  final errors = <String>[];
  if (value == null) return errors;
  if (expected != null && expected.startsWith('vector<')) {
    if (value is! List) return ['$path: expected $expected'];
    final elementType = expected.substring(7, expected.length - 1);
    for (var i = 0; i < value.length; i++) {
      errors.addAll(
        validateTdObject(
          value[i],
          schema,
          expected: elementType,
          path: '$path[$i]',
        ),
      );
    }
    return errors;
  }
  if (value is Map) {
    final type = value['@type'];
    final name = type is String ? type : expected;
    final definition = schema[name];
    if (definition == null) return ['$path: unknown constructor $name'];
    if (expected != null && expected != name && expected != definition.result) {
      errors.add('$path: expected $expected, got $name');
    }
    for (final entry in value.entries) {
      final key = entry.key.toString();
      if (key.startsWith('@')) continue;
      final field = definition.fields[key];
      if (field == null) {
        errors.add('$path.$key: unknown field on $name');
      } else {
        errors.addAll(
          validateTdObject(
            entry.value,
            schema,
            expected: field,
            path: '$path.$key',
          ),
        );
      }
    }
    return errors;
  }
  final valid = switch (expected) {
    null => true,
    'string' || 'bytes' => value is String,
    'Bool' => value is bool,
    'int32' || 'int53' => value is int,
    'int64' => value is int || (value is String && int.tryParse(value) != null),
    'double' => value is num,
    _ => false,
  };
  if (!valid) errors.add('$path: expected $expected, got ${value.runtimeType}');
  return errors;
}

void main(List<String> args) {
  final schemaIndex = args.indexOf('--schema');
  final schema = loadSchema(
    refresh: args.contains('--refresh'),
    schemaPath: schemaIndex < 0 ? null : args[schemaIndex + 1],
  );
  final revision = readProvenance(
    'macos/tdjson/provenance.txt',
  )['tdlib_commit'];
  final findings = <Map<String, Object?>>[];
  var checked = 0;
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final source = file.readAsStringSync();
    if (!source.contains('@type')) continue;
    final unit = parseString(
      content: source,
      path: file.path,
      throwIfDiagnostics: false,
    ).unit;
    final audit = SchemaAudit(file.path, source, schema);
    unit.accept(audit);
    checked += audit.checked;
    findings.addAll(audit.findings);
  }
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'tdlib_commit': revision,
      'schema_constructors': schema.length,
      'checked_literals': checked,
      'findings': findings,
      'limitations':
          'Dynamic request names, spread-derived fields, assignments, values and omitted fields require constructed-request tests or runtime review.',
    }),
  );
  if (findings.isNotEmpty) exitCode = 1;
}
