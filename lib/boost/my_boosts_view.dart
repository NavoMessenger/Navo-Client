//
//  my_boosts_view.dart
//
//  List the current account's server-side slot assignments, including
//  boosts made on other devices. Fall back to the local registry offline.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'boost_models.dart';
import 'boost_registry.dart';
import 'chat_boost_view.dart';

class MyBoostsView extends StatefulWidget {
  const MyBoostsView({super.key});

  @override
  State<MyBoostsView> createState() => _MyBoostsViewState();
}

class _MyBoostsViewState extends State<MyBoostsView> {
  late final int _slot = TdClient.shared.activeSlot;
  late final int _clientId = TdClient.shared.requestClientId;
  bool get _active =>
      mounted && TdClient.shared.isClientActiveForSlot(_slot, _clientId);
  bool _loading = true;
  bool _offline = false;
  List<BoostedChatRecord> _records = const [];
  final Map<int, String> _titles = {};
  final Map<int, TdFileRef?> _photos = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!_active) return;
    setState(() => _loading = true);
    List<BoostedChatRecord> records;
    try {
      final result = await TdClient.shared.queryTo({
        '@type': 'getAvailableChatBoostSlots',
      }, _clientId);
      if (!_active) return;
      final slots = result.objects('slots');
      if (result.type != 'chatBoostSlots' || slots == null) {
        throw const FormatException();
      }
      records = recordsFromBoostSlots(
        slots.map(BoostSlot.fromJson),
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      _offline = false;
    } catch (e) {
      if (!_active) return;
      _offline =
          !(e is TdError && e.message.contains('PREMIUM_ACCOUNT_REQUIRED'));
      records = _offline ? await BoostRegistry.shared.boostedChats() : [];
    }
    if (!_active) return;
    final titles = <int, String>{};
    final photos = <int, TdFileRef?>{};
    await Future.wait(
      records.map((record) async {
        try {
          final chat = await TdClient.shared.queryTo({
            '@type': 'getChat',
            'chat_id': record.chatId,
          }, _clientId);
          titles[record.chatId] = chat.str('title') ?? '${record.chatId}';
          photos[record.chatId] = TDParse.smallPhoto(chat.obj('photo'));
        } catch (_) {
          titles[record.chatId] = '${record.chatId}';
        }
      }),
    );

    if (!_active) return;
    setState(() {
      _records = records;
      _titles
        ..clear()
        ..addAll(titles);
      _photos
        ..clear()
        ..addAll(photos);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.boostMyTitle),
              trailing: DesktopClickable(
                onTap: () {
                  if (!_loading) unawaited(_load());
                },
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.lg),
                  child: AppIcon(
                    HeroAppIcons.arrowsRotate,
                    size: 18,
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
            ),
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = context.colors;
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_records.isEmpty && _offline) {
      return Center(
        child: TextButton(
          onPressed: _load,
          child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
        ),
      );
    }
    if (_records.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(HeroAppIcons.flash, size: 44, color: c.textTertiary),
              const SizedBox(height: 14),
              Text(
                AppStrings.t(AppStringKeys.boostMyEmpty),
                textAlign: TextAlign.center,
                style: AppTextStyle.body(c.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        if (_offline)
          TextButton(
            onPressed: _load,
            child: Text(AppStrings.t(AppStringKeys.giveawayRetry)),
          ),
        glassCard(
          child: Column(
            children: [
              for (var i = 0; i < _records.length; i++) ...[
                _BoostedChatRow(
                  record: _records[i],
                  title: _titles[_records[i].chatId] ?? '',
                  photo: _photos[_records[i].chatId],
                  onTap: () async {
                    if (!_active) return;
                    await ChatBoostView.show(
                      context,
                      chatId: _records[i].chatId,
                      title: _titles[_records[i].chatId],
                      openSlots: true,
                    );
                    if (_active) await _load();
                  },
                ),
                if (i != _records.length - 1)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 72,
                    color: c.divider.withValues(alpha: 0.7),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          AppStrings.t(AppStringKeys.boostMyManageHint),
          textAlign: TextAlign.center,
          style: AppTextStyle.caption(c.textSecondary),
        ),
      ],
    );
  }
}

class _BoostedChatRow extends StatelessWidget {
  const _BoostedChatRow({
    required this.record,
    required this.title,
    required this.photo,
    required this.onTap,
  });

  final BoostedChatRecord record;
  final String title;
  final TdFileRef? photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final expiry = record.expirationDate > 0
        ? ' · ${AppStrings.t(AppStringKeys.boostMyExpires, {'value1': DateText.fullDateTime(record.expirationDate)})}'
        : '';
    return NavigationRow(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      leading: PhotoAvatar(title: title, photo: photo, size: 46),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body(c.textPrimary, weight: AppTextWeight.medium),
      ),
      subtitle: Text(
        AppStrings.t(AppStringKeys.boostMyBoostCount, {
              'value1': '${record.boostCount}',
            }) +
            expiry,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption(c.textSecondary),
      ),
    );
  }
}
