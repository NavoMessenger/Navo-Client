//
//  me_profile_cache.dart
//
//  Lightweight per-slot cache of the signed-in user's name / username / avatar
//  path so the sidebar can paint immediately on cold start.
//

import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class MeProfileSeed {
  const MeProfileSeed({
    required this.userId,
    required this.name,
    this.usernames = const [],
    this.avatarPath,
  });

  final int userId;
  final String name;
  final List<String> usernames;
  String? get username => usernames.firstOrNull;
  final String? avatarPath;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'name': name,
    if (usernames.isNotEmpty) 'usernames': usernames,
    if (avatarPath != null && avatarPath!.isNotEmpty) 'avatarPath': avatarPath,
  };

  static MeProfileSeed? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) return null;
    final userId = (json['userId'] as num?)?.toInt() ?? 0;
    final username = (json['username'] as String?)?.trim();
    final avatarPath = (json['avatarPath'] as String?)?.trim();
    return MeProfileSeed(
      userId: userId,
      name: name,
      usernames: json['usernames'] is List
          ? (json['usernames'] as List)
                .whereType<String>()
                .where((s) => s.isNotEmpty)
                .toList()
          : [if (username != null && username.isNotEmpty) username],
      avatarPath: (avatarPath == null || avatarPath.isEmpty)
          ? null
          : avatarPath,
    );
  }
}

abstract final class MeProfileCache {
  static String _key(int slot) => 'me_profile_cache_v1_$slot';

  static MeProfileSeed? load(SharedPreferences prefs, int slot) {
    final raw = prefs.getString(_key(slot));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return MeProfileSeed.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
    SharedPreferences prefs,
    int slot,
    MeProfileSeed seed,
  ) async {
    if (seed.name.trim().isEmpty) return;
    await prefs.setString(_key(slot), jsonEncode(seed.toJson()));
  }

  /// Returns [path] only when the file still exists on disk.
  static String? existingAvatarPath(String? path) {
    if (path == null || path.isEmpty) return null;
    try {
      if (File(path).existsSync()) return path;
    } catch (_) {}
    return null;
  }
}
