// Audit call sites, not just renderer-library imports. The earlier audit missed
// stock controls and glassSurface's implicit opaque/card default.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

final _stock = RegExp(
  r'^(?:CupertinoSwitch|Switch(?:\.adaptive)?|SwitchListTile(?:\.adaptive)?|Slider|IconButton(?:\.(?:filled|filledTonal|outlined))?)$',
);

class _Audit extends RecursiveAstVisitor<void> {
  _Audit(this.path);
  final String path;
  final failures = <String>[];
  final controls = <Map<String, Object?>>[];
  bool _plainPlaybackSlider(AstNode node) {
    final method = node.thisOrAncestorOfType<MethodDeclaration>()?.name.lexeme;
    return (path == 'lib/chat/video_player_view.dart' &&
            const {'_scrubber', '_volumeSlider'}.contains(method)) ||
        (path == 'lib/desktop_aux/desktop_aux_window_main.dart' &&
            method == 'build' &&
            node
                    .thisOrAncestorOfType<ClassDeclaration>()
                    ?.namePart
                    .typeName
                    .lexeme ==
                '_DesktopMediaPageState');
  }

  void check(
    String name,
    int offset,
    ArgumentList args, {
    bool playbackSlider = false,
  }) {
    if (name == 'ThemeData' &&
        path != 'lib/main.dart' &&
        path != 'lib/theme/navo_component_theme.dart') {
      failures.add('$path:$offset use navoWindowTheme or the shared app theme');
    }
    if (name == 'InputDecoration') {
      for (final arg in args.arguments.whereType<NamedArgument>()) {
        final key = arg.name.lexeme;
        final value = arg.argumentExpression.toSource();
        if ((key == 'labelText' || key == 'hintText') &&
            RegExp(r'[Ss]earch|搜索').hasMatch(value)) {
          failures.add(
            '$path:$offset use NavoSearchField or NavoSearchSurface',
          );
        }
        if (key == 'border' && value.contains('OutlineInputBorder(')) {
          failures.add('$path:$offset inherit the shared form border');
        }
      }
    }
    if (name.startsWith('NavoGlass')) {
      for (final argument in args.arguments.whereType<NamedArgument>()) {
        if (!{
          'activeColor',
          'selectedColor',
          'tint',
        }.contains(argument.name.lexeme)) {
          continue;
        }
        final color = argument.argumentExpression.toSource();
        if (RegExp(
          r'Color\(0x|Colors\.(?:green|blue|purple|teal|indigo|cyan)|AppTheme.onlineDot',
        ).hasMatch(color)) {
          failures.add(
            '$path:$offset fixed interactive accent bypasses the theme: $color',
          );
        }
      }
    }
    if (name.startsWith('NavoGlassIconButton') ||
        name == 'glassIconButton' ||
        name == 'CallActionControl') {
      final named = {
        for (final a in args.arguments.whereType<NamedArgument>())
          a.name.lexeme: a.argumentExpression.toSource(),
      };
      controls.add({
        'file': path,
        'offset': offset,
        'factory': name,
        'semantic': name.endsWith('.media')
            ? 'mediaControl'
            : named['semantic'] ?? 'shared default',
        'explicitSize': named['size'],
        'tooltip': named.containsKey('tooltip'),
      });
    }
    if (name == 'Material' &&
        args.arguments.whereType<NamedArgument>().any(
          (a) =>
              a.name.lexeme == 'shape' &&
              a.argumentExpression.toSource().contains('CircleBorder('),
        ) &&
        args.arguments.whereType<NamedArgument>().any(
          (a) =>
              a.name.lexeme == 'child' &&
              a.argumentExpression.toSource().contains('InkWell('),
        )) {
      failures.add(
        '$path:$offset hand-painted circle button bypasses shared material',
      );
    }
    // Playback overlays deliberately use thin, non-refractive controls over
    // video. Keep the exception confined to the seek and volume methods.
    if (_stock.hasMatch(name) && !(name == 'Slider' && playbackSlider)) {
      failures.add('$path:$offset stock $name bypasses shared material');
    }
    if ((name == 'glassSurface' || name == 'glassPanel') &&
        !args.arguments.whereType<NamedArgument>().any(
          (a) => a.name.lexeme == 'semantic',
        )) {
      failures.add('$path:$offset $name needs an explicit semantic role');
    }
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    final first = node.thenExpression;
    if (first is PrefixedIdentifier &&
        const {
          'NavoGlyph',
          'HeroAppIcons',
          'Icons',
        }.contains(first.prefix.name) &&
        first.toSource() == node.elseExpression.toSource()) {
      failures.add(
        '$path:${node.offset} identical glyphs hide the state change',
      );
    }
    super.visitConditionalExpression(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (node.prefix.name == 'Colors' &&
        const {
          'red',
          'redAccent',
          'green',
          'greenAccent',
          'orange',
          'orangeAccent',
        }.contains(node.identifier.name)) {
      failures.add('$path:${node.offset} use a semantic status color');
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    check(
      node.target == null
          ? node.methodName.name
          : '${node.target!.toSource()}.${node.methodName.name}',
      node.offset,
      node.argumentList,
      playbackSlider: _plainPlaybackSlider(node),
    );
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    check(
      node.constructorName.toSource(),
      node.offset,
      node.argumentList,
      playbackSlider: _plainPlaybackSlider(node),
    );
    super.visitInstanceCreationExpression(node);
  }
}

void main(List<String> args) {
  final inventory = <Map<String, Object?>>[];
  final failures = <String>[];
  for (final file
      in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
    if (file.path == 'lib/components/navo_glass_components.dart' ||
        file.path == 'lib/theme/glass_surface_style.dart') {
      continue;
    }
    final source = file.readAsStringSync();
    final result = parseString(content: source, path: file.path);
    if (source.contains('class _AuxGlassIconButton') &&
        !RegExp(
          r'class _AuxGlassIconButton[\s\S]*NavoGlassIconButton\.media',
        ).hasMatch(source)) {
      failures.add(
        '${file.path}:1 media action wrapper must use the media factory',
      );
    }
    final audit = _Audit(file.path);
    result.unit.accept(audit);
    inventory.addAll(
      audit.controls.map(
        (entry) => {
          ...entry,
          'line': result.lineInfo
              .getLocation(entry['offset'] as int)
              .lineNumber,
        }..remove('offset'),
      ),
    );
    failures.addAll(
      audit.failures.map((f) {
        final parts = f.split(':');
        final offset = int.parse(parts[1].split(' ').first);
        return '${parts[0]}:${result.lineInfo.getLocation(offset).lineNumber} ${parts[1].substring(parts[1].indexOf(' ') + 1)}';
      }),
    );
  }
  if (args.length == 2 && args[0] == '--inventory') {
    final file = File(args[1]);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'count': inventory.length, 'sites': inventory})}\n',
    );
  }
  if (failures.isNotEmpty) {
    stderr.writeln(failures.join('\n'));
    exitCode = 1;
  } else {
    stdout.writeln('global glass binding audit passed');
  }
}
