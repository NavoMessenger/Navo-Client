//
//  privacy_rule_editor.dart
//
//  Privacy rule detail screens: base visibility + Always/Never exceptions,
//  plus Phone / Calls / Messages special pages aligned with official Telegram.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/photo_avatar.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../contacts/contact_picker_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'privacy_chat_picker.dart';
import 'privacy_rule_options.dart';
import 'package:navo/app/navo_router.dart';

Future<void> _setPrivacyRules(
  TdClient client,
  String setting,
  PrivacyRulesSnapshot snap,
) {
  return client.query({
    '@type': 'setUserPrivacySettingRules',
    'setting': {'@type': setting},
    'rules': {'@type': 'userPrivacySettingRules', 'rules': snap.encode()},
  });
}

Future<PrivacyRulesSnapshot> _loadPrivacyRules(
  TdClient client,
  String setting,
) async {
  final res = await client.query({
    '@type': 'getUserPrivacySettingRules',
    'setting': {'@type': setting},
  });
  final rules = res.objects('rules') ?? const <Map<String, dynamic>>[];
  return PrivacyRulesSnapshot.parse(rules);
}

class _PeerLabel {
  const _PeerLabel({required this.id, required this.title, this.photo});
  final int id;
  final String title;
  final TdFileRef? photo;
}

// MARK: - Standard privacy rule page

class PrivacyRuleView extends StatefulWidget {
  const PrivacyRuleView({
    super.key,
    required this.title,
    required this.setting,
  });

  final String title;
  final String setting;

  @override
  State<PrivacyRuleView> createState() => _PrivacyRuleViewState();
}

class _PrivacyRuleViewState extends State<PrivacyRuleView> {
  final TdClient _client = TdClient.shared;
  PrivacyRulesSnapshot _snap = const PrivacyRulesSnapshot(
    base: PrivacyVisibilityOption.nobody,
  );
  final Map<int, _PeerLabel> _users = {};
  final Map<int, _PeerLabel> _chats = {};
  bool _loading = true;
  bool _saving = false;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _client.subscribe().listen(_onUpdate);
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (_saving) return;
    if (update.type != 'updateUserPrivacySettingRules') return;
    if (update.obj('setting')?.type != widget.setting) return;
    final rules =
        update.obj('rules')?.objects('rules') ?? const <Map<String, dynamic>>[];
    final snap = PrivacyRulesSnapshot.parse(rules);
    unawaited(_applyRemote(snap));
  }

  Future<void> _applyRemote(PrivacyRulesSnapshot snap) async {
    await _resolvePeers(snap);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  Future<void> _load() async {
    try {
      final snap = await _loadPrivacyRules(_client, widget.setting);
      await _resolvePeers(snap);
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resolvePeers(PrivacyRulesSnapshot snap) async {
    final userIds = {...snap.alwaysUserIds, ...snap.neverUserIds};
    final chatIds = {...snap.alwaysChatIds, ...snap.neverChatIds};
    for (final id in userIds) {
      if (_users.containsKey(id)) continue;
      try {
        final user = await _client.query({'@type': 'getUser', 'user_id': id});
        _users[id] = _PeerLabel(
          id: id,
          title: TDParse.userName(user),
          photo: TDParse.smallPhoto(user.obj('profile_photo')),
        );
      } catch (_) {
        _users[id] = _PeerLabel(id: id, title: '$id');
      }
    }
    for (final id in chatIds) {
      if (_chats.containsKey(id)) continue;
      try {
        final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
        final parsed = TDParse.chat(chat);
        _chats[id] = _PeerLabel(
          id: id,
          title: parsed?.title ?? '$id',
          photo: parsed?.photo,
        );
      } catch (_) {
        _chats[id] = _PeerLabel(id: id, title: '$id');
      }
    }
  }

  Future<void> _apply(PrivacyRulesSnapshot next) async {
    if (_saving) return;
    setState(() {
      _snap = next;
      _saving = true;
    });
    try {
      await _setPrivacyRules(_client, widget.setting, next);
      await _resolvePeers(next);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickUsers({required bool always}) async {
    final current = always ? _snap.alwaysUserIds : _snap.neverUserIds;
    final exclude = always ? _snap.neverUserIds : _snap.alwaysUserIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      ContactPickerView(
        title: AppStrings.t(AppStringKeys.privacyAddUsers),
        initiallySelected: current,
        excludeUserIds: exclude,
        minSelection: 0,
        doneLabelWhenEmpty: AppStrings.t(AppStringKeys.addMembersDone),
        onDone: (contacts) async {
          Navigator.of(context).pop({for (final c in contacts) c.id});
        },
      ),
    );
    if (selected == null || !mounted) return;
    final next = always
        ? _snap.copyWith(alwaysUserIds: selected)
        : _snap.copyWith(neverUserIds: selected);
    await _apply(next);
  }

  Future<void> _pickChats({required bool always}) async {
    final current = always ? _snap.alwaysChatIds : _snap.neverChatIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      PrivacyChatPickerPage(
        title: AppStrings.t(AppStringKeys.privacyAddChats),
        initiallySelected: current,
      ),
    );
    if (selected == null || !mounted) return;
    // Keep chats out of the opposite list.
    final opposite = always ? _snap.neverChatIds : _snap.alwaysChatIds;
    final cleaned = selected.difference(opposite);
    final next = always
        ? _snap.copyWith(alwaysChatIds: cleaned)
        : _snap.copyWith(neverChatIds: cleaned);
    await _apply(next);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: widget.title),
            if (_loading)
              const Expanded(
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  ),
                ),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xxl,
                      14,
                      AppSpacing.xxl,
                      24,
                    ),
                    children: [
                      _VisibilityChooser(
                        value: _snap.base,
                        options: PrivacyVisibilityOption.values,
                        onSelect: (v) => unawaited(_apply(_snap.withBase(v))),
                      ),
                      if (_snap.showAlwaysSection) ...[
                        const SizedBox(height: 14),
                        _ExceptionSection(
                          title: AppStringKeys.privacyAlwaysAllow,
                          userIds: _snap.alwaysUserIds,
                          chatIds: _snap.alwaysChatIds,
                          users: _users,
                          chats: _chats,
                          onAddUsers: () => unawaited(_pickUsers(always: true)),
                          onAddChats: () => unawaited(_pickChats(always: true)),
                          onRemoveUser: (id) => unawaited(
                            _apply(
                              _snap.copyWith(
                                alwaysUserIds: {..._snap.alwaysUserIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                          onRemoveChat: (id) => unawaited(
                            _apply(
                              _snap.copyWith(
                                alwaysChatIds: {..._snap.alwaysChatIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (_snap.showNeverSection) ...[
                        const SizedBox(height: 14),
                        _ExceptionSection(
                          title: AppStringKeys.privacyNeverAllow,
                          userIds: _snap.neverUserIds,
                          chatIds: _snap.neverChatIds,
                          users: _users,
                          chats: _chats,
                          onAddUsers: () =>
                              unawaited(_pickUsers(always: false)),
                          onAddChats: () =>
                              unawaited(_pickChats(always: false)),
                          onRemoveUser: (id) => unawaited(
                            _apply(
                              _snap.copyWith(
                                neverUserIds: {..._snap.neverUserIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                          onRemoveChat: (id) => unawaited(
                            _apply(
                              _snap.copyWith(
                                neverChatIds: {..._snap.neverChatIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// MARK: - Phone privacy

class PhonePrivacyView extends StatefulWidget {
  const PhonePrivacyView({super.key});

  @override
  State<PhonePrivacyView> createState() => _PhonePrivacyViewState();
}

class _PhonePrivacyViewState extends State<PhonePrivacyView> {
  final TdClient _client = TdClient.shared;
  PrivacyRulesSnapshot _snap = const PrivacyRulesSnapshot(
    base: PrivacyVisibilityOption.nobody,
  );
  PrivacyVisibilityOption _findBy = PrivacyVisibilityOption.everyone;
  final Map<int, _PeerLabel> _users = {};
  final Map<int, _PeerLabel> _chats = {};
  bool _loading = true;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _client.subscribe().listen(_onUpdate);
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateUserPrivacySettingRules') return;
    final setting = update.obj('setting')?.type;
    if (setting == 'userPrivacySettingShowPhoneNumber' ||
        setting == 'userPrivacySettingAllowFindingByPhoneNumber') {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final snap = await _loadPrivacyRules(
        _client,
        'userPrivacySettingShowPhoneNumber',
      );
      final find = await _loadPrivacyRules(
        _client,
        'userPrivacySettingAllowFindingByPhoneNumber',
      );
      for (final id in {...snap.alwaysUserIds, ...snap.neverUserIds}) {
        try {
          final user = await _client.query({'@type': 'getUser', 'user_id': id});
          _users[id] = _PeerLabel(
            id: id,
            title: TDParse.userName(user),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
          );
        } catch (_) {
          _users[id] = _PeerLabel(id: id, title: '$id');
        }
      }
      for (final id in {...snap.alwaysChatIds, ...snap.neverChatIds}) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final parsed = TDParse.chat(chat);
          _chats[id] = _PeerLabel(
            id: id,
            title: parsed?.title ?? '$id',
            photo: parsed?.photo,
          );
        } catch (_) {
          _chats[id] = _PeerLabel(id: id, title: '$id');
        }
      }
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _findBy = find.base == PrivacyVisibilityOption.nobody
            ? PrivacyVisibilityOption.contacts
            : find.base;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _applyShow(PrivacyRulesSnapshot next) async {
    setState(() => _snap = next);
    try {
      await _setPrivacyRules(
        _client,
        'userPrivacySettingShowPhoneNumber',
        next,
      );
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    }
  }

  Future<void> _applyFind(PrivacyVisibilityOption next) async {
    setState(() => _findBy = next);
    try {
      await _setPrivacyRules(
        _client,
        'userPrivacySettingAllowFindingByPhoneNumber',
        PrivacyRulesSnapshot(base: next),
      );
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    }
  }

  Future<void> _pickUsers({required bool always}) async {
    final current = always ? _snap.alwaysUserIds : _snap.neverUserIds;
    final exclude = always ? _snap.neverUserIds : _snap.alwaysUserIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      ContactPickerView(
        title: AppStrings.t(AppStringKeys.privacyAddUsers),
        initiallySelected: current,
        excludeUserIds: exclude,
        minSelection: 0,
        doneLabelWhenEmpty: AppStrings.t(AppStringKeys.addMembersDone),
        onDone: (contacts) async {
          Navigator.of(context).pop({for (final c in contacts) c.id});
        },
      ),
    );
    if (selected == null || !mounted) return;
    await _applyShow(
      always
          ? _snap.copyWith(alwaysUserIds: selected)
          : _snap.copyWith(neverUserIds: selected),
    );
    await _load();
  }

  Future<void> _pickChats({required bool always}) async {
    final current = always ? _snap.alwaysChatIds : _snap.neverChatIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      PrivacyChatPickerPage(
        title: AppStrings.t(AppStringKeys.privacyAddChats),
        initiallySelected: current,
      ),
    );
    if (selected == null || !mounted) return;
    final opposite = always ? _snap.neverChatIds : _snap.alwaysChatIds;
    final cleaned = selected.difference(opposite);
    await _applyShow(
      always
          ? _snap.copyWith(alwaysChatIds: cleaned)
          : _snap.copyWith(neverChatIds: cleaned),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStringKeys.privacyPhoneNumber),
            if (_loading)
              const Expanded(
                child: Center(child: CircularProgressIndicator.adaptive()),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xxl,
                      14,
                      AppSpacing.xxl,
                      24,
                    ),
                    children: [
                      _VisibilityChooser(
                        value: _snap.base,
                        options: PrivacyVisibilityOption.values,
                        onSelect: (v) =>
                            unawaited(_applyShow(_snap.withBase(v))),
                      ),
                      if (_snap.showAlwaysSection) ...[
                        const SizedBox(height: 14),
                        _ExceptionSection(
                          title: AppStringKeys.privacyAlwaysAllow,
                          userIds: _snap.alwaysUserIds,
                          chatIds: _snap.alwaysChatIds,
                          users: _users,
                          chats: _chats,
                          onAddUsers: () => unawaited(_pickUsers(always: true)),
                          onAddChats: () => unawaited(_pickChats(always: true)),
                          onRemoveUser: (id) => unawaited(
                            _applyShow(
                              _snap.copyWith(
                                alwaysUserIds: {..._snap.alwaysUserIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                          onRemoveChat: (id) => unawaited(
                            _applyShow(
                              _snap.copyWith(
                                alwaysChatIds: {..._snap.alwaysChatIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (_snap.showNeverSection) ...[
                        const SizedBox(height: 14),
                        _ExceptionSection(
                          title: AppStringKeys.privacyNeverAllow,
                          userIds: _snap.neverUserIds,
                          chatIds: _snap.neverChatIds,
                          users: _users,
                          chats: _chats,
                          onAddUsers: () =>
                              unawaited(_pickUsers(always: false)),
                          onAddChats: () =>
                              unawaited(_pickChats(always: false)),
                          onRemoveUser: (id) => unawaited(
                            _applyShow(
                              _snap.copyWith(
                                neverUserIds: {..._snap.neverUserIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                          onRemoveChat: (id) => unawaited(
                            _applyShow(
                              _snap.copyWith(
                                neverChatIds: {..._snap.neverChatIds}
                                  ..remove(id),
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _sectionTitle(
                        context,
                        AppStrings.t(AppStringKeys.privacyWhoCanFindByNumber),
                      ),
                      _VisibilityChooser(
                        value: _findBy,
                        options: const [
                          PrivacyVisibilityOption.everyone,
                          PrivacyVisibilityOption.contacts,
                        ],
                        onSelect: (v) => unawaited(_applyFind(v)),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// MARK: - Calls privacy

class CallsPrivacyView extends StatefulWidget {
  const CallsPrivacyView({super.key});

  @override
  State<CallsPrivacyView> createState() => _CallsPrivacyViewState();
}

class _CallsPrivacyViewState extends State<CallsPrivacyView> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStringKeys.privacyCalls),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    14,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: const [
                    _EmbeddedRuleEditor(
                      setting: 'userPrivacySettingAllowCalls',
                    ),
                    SizedBox(height: 14),
                    _PeerToPeerSection(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeerToPeerSection extends StatefulWidget {
  const _PeerToPeerSection();

  @override
  State<_PeerToPeerSection> createState() => _PeerToPeerSectionState();
}

class _PeerToPeerSectionState extends State<_PeerToPeerSection> {
  final TdClient _client = TdClient.shared;
  PrivacyVisibilityOption _value = PrivacyVisibilityOption.nobody;
  bool _loading = true;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _client.subscribe().listen((update) {
      if (update.type != 'updateUserPrivacySettingRules') return;
      if (update.obj('setting')?.type !=
          'userPrivacySettingAllowPeerToPeerCalls') {
        return;
      }
      unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final snap = await _loadPrivacyRules(
        _client,
        'userPrivacySettingAllowPeerToPeerCalls',
      );
      if (!mounted) return;
      setState(() {
        _value = snap.base;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(PrivacyVisibilityOption v) async {
    setState(() => _value = v);
    try {
      await _setPrivacyRules(
        _client,
        'userPrivacySettingAllowPeerToPeerCalls',
        PrivacyRulesSnapshot(base: v),
      );
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(
        height: 80,
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStrings.t(AppStringKeys.privacyPeerToPeer)),
        _VisibilityChooser(
          value: _value,
          options: PrivacyVisibilityOption.values,
          onSelect: (v) => unawaited(_select(v)),
        ),
      ],
    );
  }
}

/// Embeds a full rule editor (visibility + exceptions) without its own scaffold.
class _EmbeddedRuleEditor extends StatefulWidget {
  const _EmbeddedRuleEditor({required this.setting});
  final String setting;

  @override
  State<_EmbeddedRuleEditor> createState() => _EmbeddedRuleEditorState();
}

class _EmbeddedRuleEditorState extends State<_EmbeddedRuleEditor> {
  final TdClient _client = TdClient.shared;
  PrivacyRulesSnapshot _snap = const PrivacyRulesSnapshot(
    base: PrivacyVisibilityOption.nobody,
  );
  final Map<int, _PeerLabel> _users = {};
  final Map<int, _PeerLabel> _chats = {};
  bool _loading = true;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _client.subscribe().listen(_onUpdate);
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateUserPrivacySettingRules') return;
    if (update.obj('setting')?.type != widget.setting) return;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final snap = await _loadPrivacyRules(_client, widget.setting);
      for (final id in {...snap.alwaysUserIds, ...snap.neverUserIds}) {
        try {
          final user = await _client.query({'@type': 'getUser', 'user_id': id});
          _users[id] = _PeerLabel(
            id: id,
            title: TDParse.userName(user),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
          );
        } catch (_) {
          _users[id] = _PeerLabel(id: id, title: '$id');
        }
      }
      for (final id in {...snap.alwaysChatIds, ...snap.neverChatIds}) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final parsed = TDParse.chat(chat);
          _chats[id] = _PeerLabel(
            id: id,
            title: parsed?.title ?? '$id',
            photo: parsed?.photo,
          );
        } catch (_) {
          _chats[id] = _PeerLabel(id: id, title: '$id');
        }
      }
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _apply(PrivacyRulesSnapshot next) async {
    setState(() => _snap = next);
    try {
      await _setPrivacyRules(_client, widget.setting, next);
      await _load();
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    }
  }

  Future<void> _pickUsers({required bool always}) async {
    final current = always ? _snap.alwaysUserIds : _snap.neverUserIds;
    final exclude = always ? _snap.neverUserIds : _snap.alwaysUserIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      ContactPickerView(
        title: AppStrings.t(AppStringKeys.privacyAddUsers),
        initiallySelected: current,
        excludeUserIds: exclude,
        minSelection: 0,
        doneLabelWhenEmpty: AppStrings.t(AppStringKeys.addMembersDone),
        onDone: (contacts) async {
          Navigator.of(context).pop({for (final c in contacts) c.id});
        },
      ),
    );
    if (selected == null || !mounted) return;
    await _apply(
      always
          ? _snap.copyWith(alwaysUserIds: selected)
          : _snap.copyWith(neverUserIds: selected),
    );
  }

  Future<void> _pickChats({required bool always}) async {
    final current = always ? _snap.alwaysChatIds : _snap.neverChatIds;
    final selected = await NavoRouter.pushPage<Set<int>>(
      context,
      PrivacyChatPickerPage(
        title: AppStrings.t(AppStringKeys.privacyAddChats),
        initiallySelected: current,
      ),
    );
    if (selected == null || !mounted) return;
    final opposite = always ? _snap.neverChatIds : _snap.alwaysChatIds;
    final cleaned = selected.difference(opposite);
    await _apply(
      always
          ? _snap.copyWith(alwaysChatIds: cleaned)
          : _snap.copyWith(neverChatIds: cleaned),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(
        height: 80,
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
    }
    return Column(
      children: [
        _VisibilityChooser(
          value: _snap.base,
          options: PrivacyVisibilityOption.values,
          onSelect: (v) => unawaited(_apply(_snap.withBase(v))),
        ),
        if (_snap.showAlwaysSection) ...[
          const SizedBox(height: 14),
          _ExceptionSection(
            title: AppStringKeys.privacyAlwaysAllow,
            userIds: _snap.alwaysUserIds,
            chatIds: _snap.alwaysChatIds,
            users: _users,
            chats: _chats,
            onAddUsers: () => unawaited(_pickUsers(always: true)),
            onAddChats: () => unawaited(_pickChats(always: true)),
            onRemoveUser: (id) => unawaited(
              _apply(
                _snap.copyWith(
                  alwaysUserIds: {..._snap.alwaysUserIds}..remove(id),
                ),
              ),
            ),
            onRemoveChat: (id) => unawaited(
              _apply(
                _snap.copyWith(
                  alwaysChatIds: {..._snap.alwaysChatIds}..remove(id),
                ),
              ),
            ),
          ),
        ],
        if (_snap.showNeverSection) ...[
          const SizedBox(height: 14),
          _ExceptionSection(
            title: AppStringKeys.privacyNeverAllow,
            userIds: _snap.neverUserIds,
            chatIds: _snap.neverChatIds,
            users: _users,
            chats: _chats,
            onAddUsers: () => unawaited(_pickUsers(always: false)),
            onAddChats: () => unawaited(_pickChats(always: false)),
            onRemoveUser: (id) => unawaited(
              _apply(
                _snap.copyWith(
                  neverUserIds: {..._snap.neverUserIds}..remove(id),
                ),
              ),
            ),
            onRemoveChat: (id) => unawaited(
              _apply(
                _snap.copyWith(
                  neverChatIds: {..._snap.neverChatIds}..remove(id),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// MARK: - Messages privacy (new chat)

class MessagesPrivacyView extends StatefulWidget {
  const MessagesPrivacyView({super.key, this.changeTracker});

  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<MessagesPrivacyView> createState() => _MessagesPrivacyViewState();
}

class _MessagesPrivacyViewState extends State<MessagesPrivacyView> {
  final TdClient _client = TdClient.shared;
  bool _allowUnknown = true;
  int _paidStars = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await _client.query({'@type': 'getNewChatPrivacySettings'});
      if (!mounted) return;
      setState(() {
        _allowUnknown =
            res.boolean('allow_new_chats_from_unknown_users') ?? true;
        _paidStars = res.int64('incoming_paid_message_star_count') ?? 0;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(bool allowUnknown) async {
    setState(() => _allowUnknown = allowUnknown);
    try {
      await _client.query({
        '@type': 'setNewChatPrivacySettings',
        'settings': {
          '@type': 'newChatPrivacySettings',
          'allow_new_chats_from_unknown_users': allowUnknown,
          'incoming_paid_message_star_count': allowUnknown ? _paidStars : 0,
        },
      });
      widget.changeTracker?.markAffected('new-chat-privacy');
    } catch (e) {
      if (mounted) {
        showToast(context, e.toString());
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _allowUnknown
        ? PrivacyVisibilityOption.everyone
        : PrivacyVisibilityOption.contacts;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStringKeys.privacyMessages),
            if (_loading)
              const Expanded(
                child: Center(child: CircularProgressIndicator.adaptive()),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xxl,
                      14,
                      AppSpacing.xxl,
                      24,
                    ),
                    children: [
                      _VisibilityChooser(
                        value: value,
                        options: const [
                          PrivacyVisibilityOption.everyone,
                          PrivacyVisibilityOption.contacts,
                        ],
                        onSelect: (v) => unawaited(
                          _select(v == PrivacyVisibilityOption.everyone),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// MARK: - Shared widgets

Widget _sectionTitle(BuildContext context, String title) {
  final c = context.colors;
  return Padding(
    padding: const EdgeInsets.only(left: 16, bottom: 6),
    child: Text(title, style: AppTextStyle.footnote(c.textTertiary)),
  );
}

class _VisibilityChooser extends StatelessWidget {
  const _VisibilityChooser({
    required this.value,
    required this.options,
    required this.onSelect,
  });

  final PrivacyVisibilityOption value;
  final List<PrivacyVisibilityOption> options;
  final ValueChanged<PrivacyVisibilityOption> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SettingsCard(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelect(options[i]),
            child: SizedBox(
              height: 50,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      AppStrings.t(options[i].labelKey),
                      style: AppTextStyle.bodyLarge(c.textPrimary),
                    ),
                    const Spacer(),
                    if (value == options[i])
                      AppIcon(
                        HeroAppIcons.check,
                        size: 18,
                        color: context.colors.action,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (i < options.length - 1) const InsetDivider(leadingInset: 16),
        ],
      ],
    );
  }
}

class _ExceptionSection extends StatelessWidget {
  const _ExceptionSection({
    required this.title,
    required this.userIds,
    required this.chatIds,
    required this.users,
    required this.chats,
    required this.onAddUsers,
    required this.onAddChats,
    required this.onRemoveUser,
    required this.onRemoveChat,
  });

  final String title;
  final Set<int> userIds;
  final Set<int> chatIds;
  final Map<int, _PeerLabel> users;
  final Map<int, _PeerLabel> chats;
  final VoidCallback onAddUsers;
  final VoidCallback onAddChats;
  final ValueChanged<int> onRemoveUser;
  final ValueChanged<int> onRemoveChat;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final peers = <({bool isUser, _PeerLabel peer})>[
      for (final id in userIds)
        (isUser: true, peer: users[id] ?? _PeerLabel(id: id, title: '$id')),
      for (final id in chatIds)
        (isUser: false, peer: chats[id] ?? _PeerLabel(id: id, title: '$id')),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, AppStrings.t(title)),
        SettingsCard(
          children: [
            _actionRow(
              context,
              AppStrings.t(AppStringKeys.privacyAddUsers),
              onAddUsers,
            ),
            const InsetDivider(leadingInset: 16),
            _actionRow(
              context,
              AppStrings.t(AppStringKeys.privacyAddChats),
              onAddChats,
            ),
            for (final item in peers) ...[
              const InsetDivider(leadingInset: 16),
              Dismissible(
                key: ValueKey('${item.isUser ? 'u' : 'c'}_${item.peer.id}'),
                direction: DismissDirection.endToStart,
                onDismissed: (_) {
                  if (item.isUser) {
                    onRemoveUser(item.peer.id);
                  } else {
                    onRemoveChat(item.peer.id);
                  }
                },
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 16),
                  color: Colors.redAccent,
                  child: const Icon(NavoGlyph.trash, color: Colors.white),
                ),
                child: SizedBox(
                  height: 52,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        PhotoAvatar(
                          title: item.peer.title,
                          photo: item.peer.photo,
                          size: 32,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            item.peer.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(c.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _actionRow(BuildContext context, String label, VoidCallback onTap) {
    return NavigationRow(
      onTap: onTap,
      minHeight: 50,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      gap: 10,
      leading: Icon(
        HeroAppIcons.plus.data,
        size: 18,
        color: context.colors.action,
      ),
      title: Text(label, style: AppTextStyle.bodyLarge(context.colors.action)),
    );
  }
}
