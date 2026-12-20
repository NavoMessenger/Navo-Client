//
//  my_boosts_view.dart
//
//  "My Boosts" overview backed by the local BoostRegistry (TDLib 1.8.65 has
//  no getMyBoostStatus). Lists chats the current account boosted, refreshes
//  their live status, and opens the full boost screen for re-allocation.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/navo_feedback.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'boost_registry.dart';
import 'chat_boost_view.dart';

class MyBoostsView extends StatefulWidget {
  const MyBoostsView({super.key});

  @override
  State<MyBoostsView> createState() => _MyBoostsViewState();
}

class _MyBoostsViewState extends State<MyBoostsView> {
  bool _loading = true;
  List<BoostedChatRecord> _records = const [];
  final Map<int, String> _titles = {};
  final Map<int, TdFileRef?> _photos = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    var records = await BoostRegistry.shared.boostedChats();

    // Refresh each chat's live boost count in parallel.
    await Future.wait(
      records.map((record) async {
        try {
          final status = await TdClient.shared.query({
            '@type': 'getChatBoostStatus',
            'chat_id': record.chatId,
          });
          final count = status.int64Array('applied_slot_ids')?.length ?? 0;
          await BoostRegistry.shared.recordStatus(record.chatId, count);
        } catch (_) {}
      }),
    );
    records = await BoostRegistry.shared.boostedChats();

    final titles = <int, String>{};
    final photos = <int, TdFileRef?>{};
    await Future.wait(
      records.map((record) async {
        try {
          final chat = await TdClient.shared.query({
            '@type': 'getChat',
            'chat_id': record.chatId,
          });
          titles[record.chatId] = chat.str('title') ?? '${record.chatId}';
          photos[record.chatId] = TDParse.smallPhoto(chat.obj('photo'));
        } catch (_) {
          titles[record.chatId] = '${record.chatId}';
        }
      }),
    );

    if (!mounted) return;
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
                onTap: () => unawaited(_load()),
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
        glassCard(
          child: Column(
            children: [
              for (var i = 0; i < _records.length; i++) ...[
                _BoostedChatRow(
                  record: _records[i],
                  title: _titles[_records[i].chatId] ?? '',
                  photo: _photos[_records[i].chatId],
                  onTap: () {
                    ChatBoostView.show(
                      context,
                      chatId: _records[i].chatId,
                      title: _titles[_records[i].chatId],
                    );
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
        ? ' · ${AppStrings.t(AppStringKeys.boostMyExpires, {'value1': DateText.separatorLabel(record.expirationDate)})}'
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
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption(c.textSecondary),
      ),
    );
  }
}
