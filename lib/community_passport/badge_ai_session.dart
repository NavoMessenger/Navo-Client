import 'dart:convert';

import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/media/media_models.dart';
import 'package:Kelivo/features/provider/pages/providers_page.dart';
import 'package:Kelivo/main.dart' show KelivoPane;
import 'package:Kelivo/navo/badge.dart';
import 'package:Kelivo/navo/features.dart';
import 'package:Kelivo/navo/session.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../ai/ai_gateway.dart';
import '../ai/client/client_coordinator.dart';
import '../ai/telegram/preferences.dart';
import '../ai/telegram/runtime.dart';
import '../ai/telegram/settings.dart';
import '../settings/app_lock_controller.dart';
import '../summary/summary_controller.dart';
import 'badge_account.dart';
import 'badge_creation.dart';
import 'community_badge_reference.dart';

String badgeImageIdentity(MediaModelChoice choice) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          choice.key,
          choice.provider.baseUrl,
          choice.provider.oauthCredentials?.sessionId,
        ]),
      ),
    )
    .toString();

/// A display snapshot contains no provider secrets. Resolve credentials only
/// inside a checked lease and verify that the model shown is still selected.
class BadgeModels {
  const BadgeModels(
    this.text,
    this.image,
    this.imageId,
    this.minRefs,
    this.maxRefs,
  );
  final TaskModel? text;
  final String? image, imageId;
  final int minRefs, maxRefs;
  bool supports(int count) => count >= minRefs && count <= maxRefs;
  bool sameAs(BadgeModels other) =>
      imageId == other.imageId &&
      (text == null
          ? other.text == null
          : other.text != null && text!.matches(other.text!));
}

class BadgeAiSession {
  BadgeAiSession(this.account, this.global)
    : _revision = global.accountScope.revision;
  final int _revision;
  final BadgeAccount account;
  final SummaryController global;
  bool _closed = false;
  final _host = ClientCoordinator.instance;

  void _check() {
    final lock = AppLockController.shared;
    if (_closed ||
        lock.locked ||
        lock.decoyMode ||
        !ClientFeatures.enabled ||
        global.accountScope.slot != account.slot ||
        global.accountScope.revision != _revision) {
      throw StateError('stale_ai_session');
    }
    account.check();
  }

  Future<SummaryController> owner() async {
    _check();
    if (global.busy) throw StateError('ai_in_use');
    return global;
  }

  Future<T> use<T>(
    Future<T> Function(ClientSession, SettingsProvider, SummaryController) run,
  ) async {
    final s = await owner();
    _check();
    return _host.withModel(s, (session, settings) async {
      _check();
      if (session.access.namespace != 'navo.ai.v1.${account.slot}') {
        throw StateError('stale_ai_session');
      }
      final result = await run(session, settings, s);
      _check();
      return result;
    });
  }

  static List<MediaModelChoice> images(SettingsProvider settings) => [
    for (final provider in settings.providerConfigs.values)
      for (final id in provider.enabledModels)
        ?resolveMediaModel(provider, id, MediaMode.image),
  ];

  Future<BadgeModels> models() => use((_, settings, s) async {
    if (s.aiRequestsPaused) throw StateError('ai_paused');
    final selected = s.telegram.model(TelegramTask.badge);
    final text =
        s.isConfigured &&
            selected != null &&
            TelegramRuntime.choices(settings).any(selected.matches)
        ? selected
        : null;
    final image = resolveDefaultImageModel(settings);
    final refs = image?.capabilities.referenceLimits(const {});
    return BadgeModels(
      text,
      image == null ? null : '${image.provider.name} · ${image.spec.id}',
      image == null ? null : badgeImageIdentity(image),
      refs?.min ?? 0,
      refs?.max ?? 0,
    );
  });

  Future<BadgeProposal> propose({
    required TaskModel model,
    required String request,
    required bool create,
    required Map<String, Object> context,
  }) async {
    final s = await owner();
    _check();
    final selected = s.telegram.model(TelegramTask.badge);
    if (selected == null ||
        !selected.matches(model) ||
        !s.integrated ||
        !s.isConfigured) {
      throw StateError('model_changed');
    }
    final reply = await AiGateway.complete(
      controller: s,
      task: TelegramTask.badge,
      system: BadgeProposal.system(create: create),
      user: jsonEncode({...context, 'request': request}),
      maxTokens: 1200,
    );
    _check();
    return BadgeProposal.parse(reply, create: create, request: request);
  }

  Future<CommunityBadgeReference> draw(
    String id,
    String prompt,
    CommunityBadgeReference? reference,
  ) => use((_, settings, s) async {
    final image = resolveDefaultImageModel(settings);
    if (s.aiRequestsPaused ||
        image == null ||
        badgeImageIdentity(image) != id) {
      throw StateError('model_changed');
    }
    final bytes = await createBadgeImage(image, prompt, reference?.bytes);
    _check();
    final now = resolveDefaultImageModel(settings);
    if (now == null || badgeImageIdentity(now) != id) {
      throw StateError('model_changed');
    }
    return CommunityBadgeReference.prepare(bytes);
  });

  void dispose() {
    _closed = true;
  }
}

/// Only expose the provider editor in this account. The main assistant's
/// chat navigator, Telegram automations and inbox remain tied to the app.
class BadgeProviderPage extends StatefulWidget {
  const BadgeProviderPage({
    super.key,
    required this.owner,
    required this.account,
  });
  final SummaryController owner;
  final BadgeAccount account;
  @override
  State<BadgeProviderPage> createState() => _BadgeProviderPageState();
}

class _BadgeProviderPageState extends State<BadgeProviderPage> {
  final host = ClientCoordinator.instance;
  late final Future<ClientSession> opening;
  @override
  void initState() {
    super.initState();
    host.attach(this);
    opening = host.open(this, widget.owner, fresh: false);
  }

  @override
  void dispose() {
    host.detach(this);
    super.dispose();
  }

  Future<void> _back() async {
    if (host.owns(this) && KelivoPane.canPop && await KelivoPane.pop()) return;
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _back();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _back),
        title: Text(widget.account.name),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          host,
          AppLockController.shared,
          widget.owner.accountScope,
        ]),
        builder: (_, child) => FutureBuilder<ClientSession>(
          future: opening,
          builder: (_, snapshot) {
            final session = snapshot.data;
            if (snapshot.hasError ||
                !widget.account.valid ||
                widget.owner.accountScope.slot != widget.account.slot ||
                session != null && !session.access.valid) {
              return Center(
                child: Text(
                  tgText('会话已结束，请返回重试。', 'Session ended. Go back and retry.'),
                ),
              );
            }
            if (session == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return KelivoPane(
              key: ObjectKey(session),
              session: session,
              onReady: (settings) async {
                session.access.check();
                await connectPersonalModel(settings, widget.owner);
                host.bind(session, settings);
              },
              homeBuilder: (_, settings, chat) => const ProvidersPage(),
            );
          },
        ),
      ),
    ),
  );
}
