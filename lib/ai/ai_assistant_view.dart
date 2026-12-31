import '../app/navo_router.dart';
import 'package:Kelivo/navo/features.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/features/provider/pages/providers_page.dart';
import 'dart:async';

import 'package:Kelivo/core/services/notification_service.dart' as ai;
import 'package:Kelivo/l10n/app_localizations.dart' as kelivo;
import '../components/ui_components.dart' show SettingsCard, NavigationRow;
import '../components/glass_popup_menu.dart';
import '../theme/app_theme.dart' show GlassBlur, AppColorsContext;
import '../theme/glass_surface_style.dart';
import 'package:Kelivo/main.dart' show ClientPage, KelivoPane;
import 'package:Kelivo/navo/session.dart';
import 'package:Kelivo/navo/navigation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/account_store.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart' show showGlassSheet;
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/page_layout.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../summary/summary_controller.dart';
import 'client/client_coordinator.dart';
import 'client/connect_model.dart';
import 'client/notification_inbox.dart';
import 'client/shortcuts.dart';
import 'telegram/settings.dart';
import 'telegram/records.dart';

/// The only information received from a Telegram composer is whether an
/// explicit return action should be offered. No chat objects enter the client.
class AiAssistantView extends StatelessWidget {
  const AiAssistantView({
    super.key,
    this.onBack,
    this.seed,
    this.seedRevision,
    this.returnDraft = false,
    this.configureModels = false,
  });
  final VoidCallback? onBack;
  final String? seed;
  final int? seedRevision;
  final bool returnDraft;
  final bool configureModels;

  @override
  Widget build(BuildContext context) {
    if (!ClientFeatures.enabled || returnDraft && !ClientFeatures.draft) {
      return const SizedBox.shrink();
    }
    final lock = AppLockController.shared;
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) {
        if (lock.locked || lock.decoyMode) return const SizedBox.shrink();
        return _unlocked(context);
      },
    );
  }

  Widget _unlocked(BuildContext context) {
    final slot = context.select<AccountStore, int?>(
      (accounts) =>
          accounts.startupSelectionResolved &&
              !accounts.hasPendingAdd &&
              accounts.activeSummary != null
          ? accounts.activeSlot
          : null,
    );
    final summary = context.watch<SummaryController>();
    if (slot == null ||
        slot != summary.accountScope.slot ||
        summary.busy && !summary.hasConfiguration) {
      return Scaffold(
        appBar: NavoGlassAppBar(title: Text(AppStrings.t('aiAssistantTitle'))),
        body: const Center(child: NavoBusyIndicator()),
      );
    }
    return _AccountPane(
      key: ValueKey((slot, summary.accountScope.revision, summary.generation)),
      onBack: onBack,
      seed: seedRevision == summary.accountScope.revision ? seed : null,
      returnDraft: returnDraft,
      configureModels: configureModels,
      summary: summary,
    );
  }
}

class _AccountPane extends StatefulWidget {
  const _AccountPane({
    super.key,
    this.onBack,
    this.seed,
    required this.returnDraft,
    required this.configureModels,
    required this.summary,
  });
  final VoidCallback? onBack;
  final bool returnDraft;
  final bool configureModels;
  final String? seed;
  final SummaryController summary;

  @override
  State<_AccountPane> createState() => _AccountPaneState();
}

class _AccountPaneState extends State<_AccountPane> {
  final _host = ClientCoordinator.instance;
  Future<ClientSession>? _opening;
  bool _owner = false;
  int _epoch = -1;

  @override
  void initState() {
    super.initState();
    _host.addListener(_refresh);
    AiNotificationInbox.instance.addListener(_onNotification);
    _host.attach(this);
    _refresh();
  }

  void _onNotification() {
    if (mounted &&
        !widget.returnDraft &&
        AiNotificationInbox.instance.pending) {
      setState(() {});
    }
  }

  void _deliverNotification(ClientSession client) {
    if (widget.returnDraft || !AiNotificationInbox.instance.pending) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final lock = AppLockController.shared;
      if (!mounted ||
          !_owner ||
          !client.access.valid ||
          !client.access.visible ||
          lock.locked ||
          lock.decoyMode) {
        return;
      }
      final target = AiNotificationInbox.instance.take(
        widget.summary.accountScope.slot,
      );
      if (target != null) {
        ai.NotificationService.acceptTap(task: target.task, id: target.id);
      }
    });
  }

  void _refresh() {
    if (!mounted || _epoch == _host.epoch) return;
    _epoch = _host.epoch;
    setState(() {
      _owner = _host.owns(this);
      _opening = _owner
          ? _host.open(this, widget.summary, fresh: widget.returnDraft)
          : null;
    });
  }

  @override
  void dispose() {
    AiNotificationInbox.instance.removeListener(_onNotification);
    _host.removeListener(_refresh);
    _host.detach(this);
    super.dispose();
  }

  Future<void> _back() async {
    if (_owner && KelivoPane.canPop && await KelivoPane.pop()) return;
    if (!mounted) return;
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      await Navigator.maybePop(context);
    }
  }

  Future<void> _budget(ClientSession client) async {
    final summary = widget.summary;
    await showDialog<void>(
      context: context,
      useRootNavigator: false,
      builder: (dialog) => ListenableBuilder(
        listenable: summary,
        builder: (context, _) => AlertDialog(
          scrollable: true,
          title: Text(
            '${AppStrings.t('aiClientBudget')}  ${summary.aiUsageRequests}',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(AppStrings.t('aiClientCost')),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(AppStrings.t('aiClientPause')),
                value: summary.aiRequestsPaused,
                onChanged: (paused) {
                  if (!client.access.valid) return;
                  summary.aiRequestsPaused = paused;
                  if (paused) client.access.cancelRequests();
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(MaterialLocalizations.of(dialog).closeButtonLabel),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _insert(ClientSession client) async {
    final text = client.lastAnswer;
    if (text == null) return;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(AppStrings.t('aiClientInsert')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(text),
              const SizedBox(height: 16),
              Text(
                AppStrings.t('aiClientDraftNote'),
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
          ),
          NavoGlassButton(
            prominent: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(AppStrings.t('aiClientInsert')),
          ),
        ],
      ),
    );
    if (mounted &&
        client.access.valid &&
        agreed == true &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, text);
    }
  }

  Widget _menu(
    ClientSession client,
    BuildContext inner,
    VoidCallback history,
    VoidCallback? map,
    VoidCallback? temporary,
  ) {
    final summary = widget.summary;
    final paused = summary.aiRequestsPaused;
    final labels = kelivo.AppLocalizations.of(inner)!;
    return NavoGlassIconButton(
      key: const ValueKey('navo-ai-menu'),
      tooltip: AppStrings.t('aiAssistantTitle'),
      icon: Icon(
        paused
            ? Icons.pause_circle_outline_rounded
            : HeroAppIcons.ellipsis.data,
        color: paused ? Theme.of(context).colorScheme.error : null,
      ),
      onPressed: () async {
        FocusManager.instance.primaryFocus?.unfocus();
        final choice = await showGlassSheet<ChatShortcut>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (sheet) => AiClientShortcuts(
            history: labels.sideDrawerHistory,
            map: map == null ? null : labels.miniMapTooltip,
            temporary: temporary == null
                ? null
                : labels.temporaryChatToggleTooltip,
            paused: paused,
            count: summary.aiUsageRequests,
          ),
        );
        if (!mounted || !client.access.valid) return;
        if (!inner.mounted || ModalRoute.isCurrentOf(inner) == false) return;
        switch (choice) {
          case ChatShortcut.records:
            await NavoRouter.pushPage<void>(
              context,
              const TelegramRecordsPage(),
            );
          case ChatShortcut.history:
            history();
          case ChatShortcut.map:
            map?.call();
          case ChatShortcut.temporary:
            temporary?.call();
          case ChatShortcut.budget:
            await _budget(client);
          case ChatShortcut.translate:
            await KelivoPane.open(ClientPage.translate);
          case ChatShortcut.settings:
            await KelivoPane.settings();
          case null:
            return;
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_owner) return const SizedBox.shrink();
    final hostTheme = Theme.of(context);
    return FutureBuilder<ClientSession>(
      future: _opening,
      builder: (context, state) {
        final client = state.connectionState == ConnectionState.done
            ? state.data
            : null;
        final ready = client != null && client.access.valid;
        if (ready) {
          client.access.visible =
              TickerMode.valuesOf(context).enabled &&
              ModalRoute.isCurrentOf(context) != false;
          if (!widget.configureModels) _deliverNotification(client);
        }
        final summary = widget.summary;
        final back = widget.onBack != null || Navigator.canPop(context)
            ? NavoGlassIconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: _back,
                icon: Icon(HeroAppIcons.back(context).data),
              )
            : null;
        final header = NavoPageHeader(
          leading: back,
          title: Text(
            AppStrings.t('aiAssistantTitle'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: ready
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip:
                          '${AppStrings.t('aiClientBudget')} ${summary.aiUsageRequests}',
                      icon: Icon(
                        summary.aiRequestsPaused
                            ? Icons.pause_circle_outline_rounded
                            : Icons.speed_rounded,
                        color: summary.aiRequestsPaused
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                      onPressed: () => _budget(client),
                    ),
                    IconButton(
                      tooltip: AppStrings.t('aiClientModels'),
                      icon: Icon(HeroAppIcons.compactDisc.data),
                      onPressed: KelivoPane.providers,
                    ),
                    IconButton(
                      tooltip: AppStrings.t(AppStringKeys.profileSettings),
                      icon: Icon(HeroAppIcons.gear.data),
                      onPressed: KelivoPane.settings,
                    ),
                  ],
                )
              : null,
        );
        return Scaffold(
          body: Column(
            children: [
              if (!ready) header,
              Expanded(
                child: state.hasError
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                AppStrings.t('aiClientUnavailable'),
                                textAlign: TextAlign.center,
                              ),
                              TextButton(
                                onPressed: () => setState(
                                  () => _opening = _host.open(
                                    this,
                                    summary,
                                    fresh: widget.returnDraft,
                                  ),
                                ),
                                child: Text(AppStrings.t('aiClientRetry')),
                              ),
                            ],
                          ),
                        ),
                      )
                    : !ready
                    ? const Center(child: NavoBusyIndicator())
                    : ClientNavigation(
                        back: back,
                        outgoing: (ctx) => ctx.colors.outgoingBubble.fill,
                        messageMenu: (ctx, rect, options) {
                          final overlay =
                              Overlay.of(
                                    ctx,
                                    rootOverlay: true,
                                  ).context.findRenderObject()
                                  as RenderBox;
                          return showGlassPopupMenu<MessageCommand>(
                            context: ctx,
                            position: RelativeRect.fromRect(
                              rect,
                              Offset.zero & overlay.size,
                            ),
                            items: [
                              for (final option in options.entries)
                                NavoMenuItem<MessageCommand>(
                                  title: option.value,
                                  value: option.key,
                                  destructive:
                                      option.key == MessageCommand.delete,
                                  icon: Icon(switch (option.key) {
                                    MessageCommand.copy =>
                                      HeroAppIcons.copy.data,
                                    MessageCommand.edit =>
                                      HeroAppIcons.pen.data,
                                    MessageCommand.select =>
                                      Icons.text_fields_rounded,
                                    MessageCommand.delete =>
                                      HeroAppIcons.trash.data,
                                  }),
                                ),
                            ],
                          );
                        },
                        newChat: (label, create) => NavoGlassIconButton(
                          key: const ValueKey('ai-new-chat'),
                          tooltip: label,
                          onPressed: create,
                          icon: Icon(HeroAppIcons.penToSquare.data),
                        ),
                        composer: (child) => glassSurface(
                          semantic: GlassSemantic.control,
                          blur: GlassBlur.regular,
                          borderRadius: BorderRadius.circular(24),
                          padding: EdgeInsets.zero,
                          child: child,
                        ),
                        buildMenu: (history, map, temporary) => Builder(
                          builder: (inner) =>
                              _menu(client, inner, history, map, temporary),
                        ),
                        content: (child) => NavoPageContent(child: child),
                        header: (title, back, actions) => NavoGlassAppBar(
                          actions: actions,
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          onBack: back,
                        ),
                        card: (items) => SettingsCard.rows(
                          margin: EdgeInsets.zero,
                          children: items,
                        ),
                        pill: (child) => glassSurface(
                          semantic: GlassSemantic.control,
                          blur: GlassBlur.regular,
                          borderRadius: BorderRadius.circular(32),
                          padding: EdgeInsets.zero,
                          child: child,
                        ),
                        row: (icon, title, tap, detail) => NavigationRow(
                          leading: Icon(icon),
                          title: Text(title),
                          trailing: detail,
                          onTap: tap,
                        ),
                        budgetLabel: AppStrings.t('aiClientBudget'),
                        openBudget: () => _budget(client),
                        openTelegram: () => NavoRouter.openPage(
                          context,
                          const TelegramSettingsPage(),
                        ),
                        openRecords: () => NavoRouter.openPage(
                          context,
                          const TelegramRecordsPage(),
                        ),
                        budget: LayoutBuilder(
                          key: const ValueKey('ai-local-budget'),
                          builder: (context, constraints) {
                            final label = AppStrings.t('aiClientBudget');
                            final count = summary.aiUsageRequests.toString();
                            if (constraints.maxWidth < 260) {
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                minLeadingWidth: 18,
                                horizontalTitleGap: 10,
                                leading: const Icon(
                                  Icons.speed_rounded,
                                  size: 18,
                                ),
                                title: Text(label),
                                subtitle: Text(count),
                                onTap: () => _budget(client),
                              );
                            }
                            return NavigationRow(
                              leading: const Icon(Icons.speed_rounded),
                              title: Text(label),
                              trailing: Text(count),
                              onTap: () => _budget(client),
                            );
                          },
                        ),
                        failure: Column(
                          children: [
                            header,
                            Expanded(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        AppStrings.t('aiClientUnavailable'),
                                        textAlign: TextAlign.center,
                                      ),
                                      TextButton(
                                        onPressed: client.access.reload,
                                        child: Text(
                                          AppStrings.t('aiClientRetry'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        starter: (insert) => AiClientStarter(
                          seed: widget.seed,
                          insert: insert,
                          returnDraft: widget.returnDraft,
                          paused: summary.aiRequestsPaused,
                          budget: () => _budget(client),
                        ),
                        child: KelivoPane(
                          key: ObjectKey(client),
                          session: client,
                          onReady: (settings) async {
                            client.access.check();
                            await connectPersonalModel(settings, summary);
                            _host.bind(client, settings);
                          },
                          homeBuilder: (ctx, settings, chat) {
                            if (widget.configureModels) {
                              // The provider list is the root of this nested navigator.
                              return PopScope<void>(
                                canPop: false,
                                onPopInvokedWithResult: (popped, _) {
                                  if (!popped) unawaited(_back());
                                },
                                child: const ProvidersPage(),
                              );
                            }
                            if (!settings.providerConfigs.values.any(
                              (p) =>
                                  p.enabledModels.isNotEmpty &&
                                  ChatApiService.isConfiguredForChat(p),
                            )) {
                              return Theme(
                                data: hostTheme,
                                child: Column(
                                  children: [
                                    header,
                                    Expanded(
                                      child: ConnectModel(
                                        settings: settings,
                                        openProviders: KelivoPane.providers,
                                        openBudget: () => _budget(client),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            return chat;
                          },
                        ),
                      ),
              ),
              if (ready && widget.returnDraft)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 4,
                      horizontal: 12,
                    ),
                    child: ListenableBuilder(
                      listenable: client.chat,
                      builder: (context, _) => SizedBox(
                        width: double.infinity,
                        child: NavoGlassButton(
                          onPressed: client.lastAnswer == null
                              ? null
                              : () => _insert(client),
                          icon: Icon(HeroAppIcons.reply.data),
                          label: AppStrings.t('aiClientInsert'),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
