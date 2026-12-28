import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:provider/provider.dart';
import '../../../navo/navigation.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/storage/storage_usage_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../home/services/local_tools_service.dart';
import '../../provider/pages/oauth_provider_detail_page.dart';
import '../../model/widgets/model_select_sheet.dart' show activeModelController;
import '../../chat/widgets/tool_permission_widgets.dart' show ToolPermissionRow;
import '../../../navo/features.dart';
import '../search/settings_search_index.dart';
import '../search/settings_search_navigation.dart';
import '../widgets/settings_search_entry.dart';
import 'phone_control_settings_page.dart';
import 'settings_search_page.dart';

typedef _Dest = SettingsSearchDestination;

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.section});
  final AiSection? section;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final host = ClientNavigation.of(context);
    final cs = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsProvider>();
    final current = section;
    final title = current?.title(l10n) ?? l10n.settingsPageTitle;
    void back() => Navigator.of(context).maybePop();
    Widget row(
      String id,
      IconData icon,
      String text,
      VoidCallback tap, {
      Widget? detail,
    }) => KeyedSubtree(
      key: ValueKey('ai-setting-$id'),
      child:
          host?.row(icon, text, tap, detail) ??
          ListTile(
            leading: Icon(icon),
            title: Text(text),
            onTap: tap,
            trailing: detail ?? const Icon(Icons.chevron_right_rounded),
          ),
    );
    Widget sectionCard(List<Widget> items) =>
        host?.card(items) ?? Card(child: Column(children: items));
    void open(_Dest dest) {
      if (dest == _Dest.phoneControl) {
        PhoneControlSettingsPage.open(context);
        return;
      }
      openSetting(context, dest);
    }

    void group(AiSection group) {
      if (group == AiSection.assistants) {
        open(_Dest.assistant);
        return;
      }
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => SettingsPage(section: group)),
      );
    }

    final destinations = [
      _Dest.providers,
      _Dest.defaultModel,
      _Dest.stats,
      _Dest.display,
      _Dest.tts,
      _Dest.quickPhrases,
      _Dest.memory,
      _Dest.worldBook,
      _Dest.search,
      _Dest.mcp,
      _Dest.skills,
      _Dest.workspace,
      if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)
        _Dest.scheduledTasks,
      if (DeviceLocalTools.phoneControlSupported) _Dest.phoneControl,
      _Dest.backup,
      _Dest.archive,
      _Dest.storage,
      _Dest.instructionInjection,
      _Dest.toolSchemas,
      if (settings.requestLogEnabled ||
          settings.flutterLogEnabled ||
          settings.contextLogEnabled)
        _Dest.logs,
    ];
    final chat = activeModelController[settings];
    final conversation = chat?.currentConversation;
    final items = <Widget>[
      if (current == null) ...[
        if (!settings.hasAnyActiveModel) ...[
          Material(
            color: cs.errorContainer.withValues(alpha: .3),
            borderRadius: BorderRadius.circular(16),
            child: row(
              'setup',
              _Dest.providers.icon,
              l10n.settingsPageWarningMessage,
              () => open(_Dest.providers),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (host?.openTelegram != null) ...[
          sectionCard([
            row(
              'telegram',
              Icons.chat_outlined,
              'Telegram',
              host!.openTelegram!,
            ),
          ]),
          const SizedBox(height: 12),
        ],
        for (final groups in [
          AiSection.values.take(3),
          AiSection.values.skip(3),
        ]) ...[
          sectionCard([
            for (final g in groups)
              row('group-${g.name}', g.icon, g.title(l10n), () => group(g)),
          ]),
          const SizedBox(height: 12),
        ],
      ] else
        sectionCard([
          if (current == AiSection.data &&
              ClientFeatures.tools &&
              conversation != null &&
              chat != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 2),
                  child: Text(
                    '${l10n.toolPermissionScopeThisChat} · ${conversation.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                ToolPermissionRow(
                  conversationId: conversation.id,
                  ensureConversationId: () async => null,
                  stillCurrent: () =>
                      identical(activeModelController[settings], chat) &&
                      chat.currentConversation?.id == conversation.id,
                ),
              ],
            ),
          if (current == AiSection.accounts) ...[
            row(
              'login',
              Icons.login_rounded,
              l10n.oauthAccountsTab,
              () => showAccountLogin(context),
            ),
            for (final account in settings.providerConfigs.values)
              if (account.isOAuth && account.oauthCredentials != null)
                row(
                  'account-${account.id}',
                  Icons.account_circle_outlined,
                  account.name,
                  () => showOAuthProviderDetails(context, account.id),
                  detail: Text(
                    account.oauthCredentials!.requiresLogin
                        ? l10n.oauthRelogin
                        : l10n.oauthConnected,
                  ),
                ),
          ],
          for (final d in destinations)
            if (d.section == current && d.availableInNavo)
              row(
                d.name,
                d.icon,
                d.title(l10n),
                () => open(d),
                detail: switch (d) {
                  _Dest.storage => const _ChatStorageSummary(),
                  _ => null,
                },
              ),
          if (current == AiSection.accounts && host != null) host.budget,
          if (current == AiSection.chat)
            row(
              'translate',
              Icons.translate_rounded,
              l10n.statsPagePurposeTranslate,
              () => showTranslation(context),
            ),
        ]),
    ];
    final body = current == null
        ? SettingsSearchList(
            onSearch: (origin) =>
                showMobileSettingsSearch(context, origin: origin),
            children: items,
          )
        : SafeArea(
            top: false,
            child: ListView(padding: const EdgeInsets.all(16), children: items),
          );
    return Scaffold(
      appBar: host?.header(title, back, const []) ?? AppBar(title: Text(title)),
      body: host?.content(body) ?? body,
    );
  }
}

class _ChatStorageSummary extends StatefulWidget {
  const _ChatStorageSummary();

  @override
  State<_ChatStorageSummary> createState() => _ChatStorageSummaryState();
}

class _ChatStorageSummaryState extends State<_ChatStorageSummary> {
  late Future<StorageUsageReport> _future;

  @override
  void initState() {
    super.initState();
    _future = StorageUsageService.computeReport();
  }

  String _fmtBytes(int bytes) {
    const kb = 1024;
    const mb = kb * 1024;
    const gb = mb * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(2)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(
      color: cs.onSurface.withValues(alpha: 0.6),
      fontSize: 13,
    );

    return FutureBuilder<StorageUsageReport>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return Text(l10n.settingsPageCalculating, style: style);
        }
        return Text(_fmtBytes(data?.totalBytes ?? 0), style: style);
      },
    );
  }
}
