import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../components/confirm_dialog.dart';
import '../../components/toast.dart';
import '../../summary/summary_controller.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import 'settings.dart';

class RecordBackup {
  static const maxBytes = 32 * 1024 * 1024;
  static final _cipher = AesGcm.with256bits();
  static Future<SecretKey> _key(String password, List<int> salt) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 210000,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  static Future<Uint8List> encode(
    int owner,
    String password,
    List<Map<String, dynamic>> records,
  ) async {
    final rng = Random.secure();
    final salt = List.generate(16, (_) => rng.nextInt(256));
    final data = utf8.encode(
      jsonEncode({'version': 1, 'owner': owner, 'records': records}),
    );
    if (data.length > maxBytes - 44) throw const FormatException();
    final box = await _cipher.encrypt(
      data,
      secretKey: await _key(password, salt),
    );
    return Uint8List.fromList([...salt, ...box.concatenation()]);
  }

  static Future<List<Map<String, dynamic>>> decode(
    int owner,
    String password,
    Uint8List data,
  ) async {
    if (data.length < 45 || data.length > maxBytes)
      throw const FormatException();
    final box = SecretBox.fromConcatenation(
      data.sublist(16),
      nonceLength: 12,
      macLength: 16,
    );
    final decoded = jsonDecode(
      utf8.decode(
        await _cipher.decrypt(
          box,
          secretKey: await _key(password, data.sublist(0, 16)),
        ),
      ),
    );
    if (decoded['owner'] != owner || decoded['version'] != 1)
      throw const FormatException();
    final result = <Map<String, dynamic>>[];
    for (final r in decoded['records'] as List) {
      if (r is! Map ||
          r['title'] is! String ||
          r['text'] is! String ||
          r['chat'] is! int ||
          r['id'] is! int ||
          r['key'] is! String ||
          !['summary', 'briefing'].contains(r['task']) ||
          r['topic'] != null && r['topic'] is! int ||
          r['at'] is! int ||
          r['sources'] is! List)
        throw const FormatException();
      DateTime.fromMillisecondsSinceEpoch(r['at']);
      for (final s in r['sources']) {
        if (s is! List || s.length != 2 || s[0] is! int || s[1] is! String)
          throw const FormatException();
      }
      result.add({
        for (final k in [
          'key',
          'chat',
          'title',
          'task',
          'topic',
          'id',
          'at',
          'text',
          'sources',
        ])
          k: r[k],
      });
    }
    return result;
  }
}

Future<void> recordFile(
  BuildContext context,
  SummaryController s,
  bool restore,
) async {
  final generation = s.generation, rev = s.telegram.deletion;
  final td = TdClient.shared;
  final client = td.requestClientId;
  bool current() =>
      context.mounted &&
      generation == s.generation &&
      s.telegram.deletion == rev &&
      td.requestClientId == client;
  String secret = '';
  final title = restore
      ? tgText('恢复记录', 'Restore records')
      : tgText('加密备份', 'Encrypted backup');
  try {
    final owner = (await td.queryTo({'@type': 'getMe'}, client)).int64('id');
    if (owner == null || owner <= 0 || !current()) throw StateError('account');
    if (!restore && s.telegram.records.isEmpty) {
      showToast(context, tgText('暂无可备份记录', 'No records to export'));
      return;
    }
    final ok = await showGlassDialog<bool>(
      context: context,
      title: title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tgText(
              '仅含本账号的总结与简报。恢复时合并记录，不恢复自动回复规则。',
              'Only summaries and briefings for this account. Restore merges records without reply permissions.',
            ),
          ),
          TextField(
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            onChanged: (v) => secret = v,
            decoration: InputDecoration(
              labelText: tgText('备份密码（至少 10 位）', 'Password (10+ characters)'),
            ),
          ),
        ],
      ),
      actions: (c) => [
        glassDialogAction(
          label: tgText('取消', 'Cancel'),
          onTap: () => Navigator.pop(c),
        ),
        glassDialogAction(label: title, onTap: () => Navigator.pop(c, true)),
      ],
    );
    if (!current() || ok != true) return;
    if (secret.length < 10) {
      showToast(context, tgText('密码至少 10 位', 'Use at least 10 characters'));
      return;
    }
    if (restore) {
      final file = (await FilePicker.platform.pickFiles(
        type: FileType.any,
      ))?.files.single;
      if (file == null || !current()) return;
      if (file.size > RecordBackup.maxBytes || file.path == null)
        throw const FormatException();
      final rows = await RecordBackup.decode(
        owner,
        secret,
        await File(file.path!).readAsBytes(),
      );
      if (!current()) return;
      await s.telegram.mergeRecords(rows);
    } else {
      final bytes = await RecordBackup.encode(
        owner,
        secret,
        s.telegram.records,
      );
      if (!current()) return;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: title,
        fileName: 'navo-telegram-${DateTime.now().millisecondsSinceEpoch}.navo',
        bytes: bytes,
      );
      if (path == null || !current()) return;
      if (Platform.isMacOS || Platform.isWindows || Platform.isLinux)
        await File(path).writeAsBytes(bytes, flush: true);
    }
    if (current()) showToast(context, tgText('已完成', 'Done'));
  } catch (_) {
    if (current())
      showToast(
        context,
        tgText('操作失败，请检查账号、文件和密码。', 'Check account, file and password.'),
      );
  }
}
