//
//  contact_picker_view.dart
//
//  Shared multi-select contact list used by create-group, invite-members,
//  and create-channel flows. Official-style: search, @username, selected chips.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/chat_picker_search.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/search_field.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';

typedef ContactPickerDone = FutureOr<void> Function(List<Contact> selected);

class ContactPickerView extends StatefulWidget {
  const ContactPickerView({
    super.key,
    required this.title,
    required this.onDone,
    this.query,
    this.minSelection = 1,
    this.singlePerson = false,
    this.excludeUserIds = const <int>{},
    this.initiallySelected = const <int>{},
    this.allowSkip = false,
    this.skipLabel,
    this.onSkip,
    this.doneLabelWhenEmpty,
    this.showBackButton = true,
  });

  final String title;
  final ContactPickerDone onDone;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? query;
  final int minSelection;
  final bool singlePerson;
  final Set<int> excludeUserIds;

  /// Pre-checked contacts when the picker opens.
  final Set<int> initiallySelected;
  final bool allowSkip;
  final String? skipLabel;
  final VoidCallback? onSkip;

  /// Right-side label when nothing is selected (e.g. "Next") — shown disabled.
  final String? doneLabelWhenEmpty;

  /// Hide when opened in desktop split detail (sidebar stays visible).
  final bool showBackButton;

  @override
  State<ContactPickerView> createState() => _ContactPickerViewState();
}

class _ContactPickerViewState extends State<ContactPickerView> {
  final TdClient _client = TdClient.shared;
  final _searchController = TextEditingController();
  final Map<int, Contact> _byId = {};
  List<Contact> _contacts = [];
  List<Contact> _visible = [];
  late final Set<int> _selected;
  bool _loading = true;
  bool _busy = false;
  Timer? _searchDebounce;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<int>.from(widget.initiallySelected);
    _loadContacts();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<Contact?> _fetchContact(int id) async {
    if (widget.excludeUserIds.contains(id)) return null;
    final cached = _byId[id];
    if (cached != null) return cached;
    try {
      final user = await (widget.query ?? _client.query)({
        '@type': 'getUser',
        'user_id': id,
      });
      if (widget.singlePerson &&
          (user.int64('id') != id ||
              user.obj('type')?.type != 'userTypeRegular' ||
              user['is_contact'] != true)) {
        return null;
      }
      final c = Contact(
        id: id,
        name: TDParse.userName(user),
        usernames: TDParse.allActiveUsernames(user),
        statusText: TDParse.userStatus(user),
        photo: widget.query != null
            ? null
            : TDParse.smallPhoto(user.obj('profile_photo')),
      );
      _byId[id] = c;
      return c;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadContacts() async {
    try {
      final res = await (widget.query ?? _client.query)({
        '@type': 'getContacts',
      });
      final ids = res.int64Array('user_ids') ?? const <int>[];
      final loaded = <Contact>[];
      final all = {...widget.initiallySelected, ...ids}.toList();
      for (var i = 0; i < all.length; i += 16) {
        if (!mounted) return;
        loaded.addAll(
          (await Future.wait(
            all.skip(i).take(16).map(_fetchContact),
          )).whereType<Contact>(),
        );
      }
      loaded.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      if (!mounted) return;
      setState(() {
        _contacts = loaded;
        _loading = false;
        _applyFilter();
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onSearchChanged(String raw) {
    _query = pickerQuery(raw);
    _searchDebounce?.cancel();
    setState(_applyFilter);
    if (_query.isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      unawaited(_searchRemote(_query));
    });
  }

  void _applyFilter() {
    final q = _query.toLowerCase();
    if (q.isEmpty) {
      _visible = List<Contact>.from(_contacts);
      return;
    }
    _visible = _contacts.where((c) {
      final name = c.name.toLowerCase();
      return name.contains(q) || c.matchesUsername(q);
    }).toList();
  }

  Future<void> _searchRemote(String q) async {
    if (q.isEmpty) return;
    try {
      final res = await (widget.query ?? _client.query)({
        '@type': 'searchContacts',
        'query': q,
        'limit': 50,
      });
      final extra = <Contact>[];
      for (final id in res.int64Array('user_ids') ?? const <int>[]) {
        final c = await _fetchContact(id);
        if (c == null) continue;
        if (!_contacts.any((e) => e.id == id)) {
          _contacts.add(c);
        }
        extra.add(c);
      }
      if (!mounted || _query != q) return;
      setState(() {
        _contacts.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        _applyFilter();
        // Prefer remote hits that match even if local filter missed edge cases.
        for (final c in extra) {
          if (!_visible.any((e) => e.id == c.id)) _visible.add(c);
        }
      });
    } catch (_) {}
  }

  List<Contact> get _selectedContacts {
    final list = <Contact>[];
    for (final id in _selected) {
      final c = _byId[id];
      if (c != null) list.add(c);
    }
    return list;
  }

  void _toggle(int id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        if (widget.singlePerson) _selected.clear();
        _selected.add(id);
      }
    });
  }

  Future<void> _submit() async {
    if (_selected.length < widget.minSelection || _busy) return;
    final selected = _selectedContacts;
    setState(() => _busy = true);
    try {
      await widget.onDone(selected);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            Material(type: MaterialType.transparency, child: _searchBar()),
            if (_selected.isNotEmpty) _selectedChips(),
            Expanded(child: _list()),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    final canSubmit = _selected.length >= widget.minSelection && !_busy;
    final rightLabel = _selected.isEmpty
        ? (widget.doneLabelWhenEmpty ??
              AppStrings.t(AppStringKeys.addMembersDone))
        : AppStrings.t(AppStringKeys.addMembersDoneWithCount, {
            'value1': _selected.length,
          });

    return NavHeader(
      title: widget.title,
      automaticallyImplyBack: widget.showBackButton,
      leading: widget.allowSkip
          ? DesktopClickable(
              onTap: _busy ? null : widget.onSkip,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Text(
                  widget.skipLabel ??
                      AppStrings.t(AppStringKeys.createWizardSkip),
                  style: AppTextStyle.body(
                    _busy ? c.textTertiary : context.colors.action,
                  ),
                ),
              ),
            )
          : null,
      trailing: DesktopClickable(
        onTap: canSubmit ? _submit : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: _busy
              ? const NavoBusyIndicator(size: 20)
              : Text(
                  rightLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(
                    canSubmit ? context.colors.action : c.textTertiary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: NavoSearchField(
        controller: _searchController,
        onChanged: _onSearchChanged,
        placeholder: AppStrings.t(AppStringKeys.contactPickerSearchHint),
      ),
    );
  }

  Widget _selectedChips() {
    final c = context.colors;
    final selected = _selectedContacts;
    return SizedBox(
      height: 68,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        itemCount: selected.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final m = selected[i];
          return DesktopClickable(
            onTap: _busy ? null : () => _toggle(m.id),
            child: SizedBox(
              width: 52,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      PhotoAvatar(title: m.name, photo: m.photo, size: 36),
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: c.groupedBackground,
                            shape: BoxShape.circle,
                            border: Border.all(color: c.background, width: 1.5),
                          ),
                          child: Icon(
                            HeroAppIcons.xmark.data,
                            size: 10,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.tiny(
                      c.textSecondary,
                    ).copyWith(height: 1.1),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _list() {
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_visible.isEmpty) {
      return const EmptyState(
        title: AppStringKeys.contactsNoContacts,
        icon: HeroAppIcons.users,
        compact: true,
      );
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _visible.length,
      itemBuilder: (context, i) => _row(_visible[i]),
    );
  }

  Widget _row(Contact u) {
    final c = context.colors;
    final selected = _selected.contains(u.id);
    final username = u.usernameLabel;
    return DesktopClickable(
      onTap: _busy ? null : () => _toggle(u.id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            Icon(
              selected
                  ? HeroAppIcons.circleCheck.data
                  : HeroAppIcons.circle.data,
              size: 22,
              color: selected ? context.colors.action : c.textTertiary,
            ),
            const SizedBox(width: 12),
            PhotoAvatar(title: u.name, photo: u.photo, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    u.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                  if (username.isNotEmpty)
                    Text(
                      username,
                      style: AppTextStyle.footnote(c.textSecondary),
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
