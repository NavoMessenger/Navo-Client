//
//  owner_binding_sheet.dart
//
//  Prove the active Telegram account through a one-time bot challenge.
//  Verification stays on this page, with a manual bot link as a fallback.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../chat/link_handler.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'l10n.dart';
import 'owner_session_store.dart';
import 'resource_controller.dart';

Future<bool?> showOwnerBindingSheet(BuildContext context) {
  return showGlassSheet<bool>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => const OwnerBindingSheet(),
  );
}

Future<bool?> showTelegramIdentityBindingSheet(
  BuildContext context, {
  String? title,
  String? subtitle,
}) {
  return showGlassSheet<bool>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => OwnerBindingSheet(
      title: title ?? AppStrings.t(AppStringKeys.telegramIdentityBindingTitle),
      subtitle:
          subtitle ??
          AppStrings.t(AppStringKeys.telegramIdentityBindingSubtitle),
      automaticallyStart: true,
    ),
  );
}

enum _Phase { bound, idle, starting, waiting, success, expired, mismatch }

class OwnerBindingSheet extends StatefulWidget {
  const OwnerBindingSheet({
    super.key,
    this.title,
    this.subtitle,
    this.automaticallyStart = false,
  });

  final String? title;
  final String? subtitle;
  final bool automaticallyStart;

  @override
  State<OwnerBindingSheet> createState() => _OwnerBindingSheetState();
}

class _OwnerBindingSheetState extends State<OwnerBindingSheet> {
  _Phase _phase = _Phase.idle;
  Timer? _timer;
  bool _pollInFlight = false;
  int _pollGeneration = 0;
  int _polls = 0;
  String? _url;
  late final int _slot;
  late final int _clientId;
  bool get _sameAccount =>
      TdClient.shared.isClientActiveForSlot(_slot, _clientId);

  ResourceController get _controller => ResourceController.shared;

  @override
  void initState() {
    super.initState();
    _slot = TdClient.shared.activeSlot;
    _clientId = TdClient.shared.requestClientId;
    if (widget.automaticallyStart) {
      _phase = _Phase.starting;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_start());
      });
    } else {
      _phase = _Phase.starting;
      unawaited(_initializeBindingState());
    }
  }

  Future<void> _initializeBindingState() async {
    await _controller.ensureIdentityLoaded();
    if (!mounted || !_sameAccount) return;
    if (_controller.isOwnerBound) {
      await _resolveBoundSession();
    } else if ((_controller.pendingBindingUrl ?? '').isNotEmpty) {
      setState(() {
        _url = _controller.pendingBindingUrl;
        _phase = _Phase.waiting;
      });
      _startPolling();
    } else {
      setState(() => _phase = _Phase.idle);
    }
  }

  Future<void> _resolveBoundSession() async {
    final tgUserId = _controller.boundTgUserId;
    final token = tgUserId == null
        ? null
        : await OwnerSessionStore.token(tgUserId);
    if (!mounted || !_sameAccount) return;
    setState(() => _phase = token == null ? _Phase.idle : _Phase.bound);
  }

  @override
  void dispose() {
    _pollGeneration++;
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted || !_sameAccount) return;
    _timer?.cancel();
    _pollGeneration++;
    setState(() => _phase = _Phase.starting);
    if (!widget.automaticallyStart) {
      final started = await _controller.startOwnerBinding();
      if (!mounted || !_sameAccount) return;
      if (!started) {
        showToast(context, ResourceL10n.bindingFailed);
        setState(() => _phase = _Phase.idle);
        return;
      }
      _url = _controller.pendingBindingUrl;
      setState(() => _phase = _Phase.waiting);
      _startPolling();
      await _openLink();
      return;
    }
    var ok = false;
    try {
      ok = await _controller.bindOwnerAutomatically();
    } catch (_) {
      // The manual path can reuse a challenge if one was already created.
    }
    if (!mounted || !_sameAccount) return;
    if (ok) {
      if (widget.automaticallyStart) {
        Navigator.of(context).pop(true);
      } else {
        setState(() => _phase = _Phase.success);
      }
      return;
    }
    _url = _controller.pendingBindingUrl;
    if (_url == null || _url!.isEmpty) {
      showToast(context, ResourceL10n.bindingFailed);
      setState(() => _phase = _Phase.idle);
      return;
    }
    setState(() => _phase = _Phase.waiting);
    _startPolling();
  }

  Future<void> _openLink() async {
    final url = _url;
    if (url == null || url.isEmpty) return;
    // 应用内解析 t.me 链接：打开 Bot 聊天并自动发送 start 消息，
    // 不再落到系统浏览器。复制链接仍作为外部手动打开的兜底。
    try {
      await openLink(context, url);
    } catch (_) {
      if (mounted) {
        showToast(context, ResourceL10n.bindingOpenFailed);
      }
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _polls = 0;
    final generation = ++_pollGeneration;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!_sameAccount) {
        _timer?.cancel();
        return;
      }
      if (_pollInFlight || !mounted || generation != _pollGeneration) return;
      _pollInFlight = true;
      _polls++;
      late final OwnerBindingStatus status;
      try {
        status = await _controller.pollOwnerBinding();
      } catch (_) {
        status = OwnerBindingStatus.failed;
      } finally {
        _pollInFlight = false;
      }
      if (!mounted || !_sameAccount || generation != _pollGeneration) return;
      switch (status) {
        case OwnerBindingStatus.confirmed:
          _timer?.cancel();
          if (widget.automaticallyStart) {
            Navigator.of(context).pop(true);
          } else {
            setState(() => _phase = _Phase.success);
          }
        case OwnerBindingStatus.expired:
          _timer?.cancel();
          setState(() => _phase = _Phase.expired);
        case OwnerBindingStatus.failed:
          _timer?.cancel();
          showToast(context, ResourceL10n.bindingFailed);
          setState(() => _phase = _Phase.idle);
        case OwnerBindingStatus.mismatch:
          _timer?.cancel();
          setState(() => _phase = _Phase.mismatch);
        case OwnerBindingStatus.pending:
          if (_polls >= 60) {
            _timer?.cancel();
          }
      }
    });
  }

  Future<void> _unbind() async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      title: ResourceL10n.bindingUnbind,
      message: ResourceL10n.bindingUnbindConfirm,
      actions: (ctx) => [
        glassDialogAction(
          label: ResourceL10n.bindingCancel,
          onTap: () => Navigator.of(ctx).pop(false),
        ),
        glassDialogAction(
          label: ResourceL10n.bindingUnbind,
          destructive: true,
          emphasized: true,
          onTap: () => Navigator.of(ctx).pop(true),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.unbindOwner();
    } on StateError {
      if (!mounted) return;
      showToast(context, ResourceL10n.bindingReverify);
      setState(() => _phase = _Phase.idle);
      return;
    } catch (_) {
      if (mounted) showToast(context, ResourceL10n.bindingFailed);
      return;
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.idle);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.textTertiary.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                widget.title ?? ResourceL10n.bindingTitle,
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.subtitle ?? ResourceL10n.bindingSubtitle,
                style: AppTextStyle.footnote(c.textSecondary),
              ),
              const SizedBox(height: 16),
              ..._body(context),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    final c = context.colors;
    switch (_phase) {
      case _Phase.bound:
        return [
          glassSurface(
            semantic: GlassSemantic.overlay,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: context.colors.action.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(NavoGlyph.check, color: context.colors.action),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '@${_controller.boundUsername ?? ''}',
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: AppTextWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ResourceL10n.bindingBoundAs,
                          style: AppTextStyle.caption(
                            c.textSecondary,
                          ).copyWith(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: NavoGlassButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(ResourceL10n.bindingDone),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: NavoGlassButton(
                  onPressed: () => unawaited(_unbind()),
                  child: Text(ResourceL10n.bindingUnbind),
                ),
              ),
            ],
          ),
        ];
      case _Phase.success:
        return [
          _stateCard(
            icon: Icons.verified_rounded,
            color: context.colors.success,
            title: ResourceL10n.bindingSuccess,
            subtitle: '@${_controller.boundUsername ?? ''}',
          ),
          const SizedBox(height: 12),
          _actionButton(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(NavoGlyph.check, size: 18),
            label: ResourceL10n.bindingDone,
            prominent: true,
          ),
        ];
      case _Phase.expired:
        return [
          _stateCard(
            icon: Icons.timer_off_rounded,
            color: context.colors.warning,
            title: ResourceL10n.bindingExpired,
            subtitle: ResourceL10n.bindingExpiredHint,
          ),
          const SizedBox(height: 12),
          _actionButton(
            onPressed: () => unawaited(_start()),
            icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
            label: ResourceL10n.bindingRetry,
            prominent: true,
          ),
        ];
      case _Phase.mismatch:
        return [
          _stateCard(
            icon: Icons.person_off_rounded,
            color: context.colors.danger,
            title: ResourceL10n.bindingMismatch,
            subtitle: ResourceL10n.bindingMismatchHint,
          ),
          const SizedBox(height: 12),
          _actionButton(
            onPressed: () => unawaited(_start()),
            icon: const Icon(NavoGlyph.arrowsRotate, size: 18),
            label: ResourceL10n.bindingRetry,
            prominent: true,
          ),
        ];
      case _Phase.starting:
        return [
          _stateCard(
            icon: Icons.verified_user_outlined,
            color: context.colors.action,
            title: ResourceL10n.bindingWaiting,
            subtitle: ResourceL10n.bindingWaitingHint,
            loading: true,
          ),
        ];
      case _Phase.waiting:
        return [
          _stateCard(
            icon: NavoGlyph.clock,
            color: context.colors.action,
            title: ResourceL10n.bindingWaiting,
            subtitle: _polls >= 60
                ? ResourceL10n.bindingWaitingHint
                : ResourceL10n.bindingSteps,
            loading: true,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _actionButton(
                  onPressed: () => unawaited(_openLink()),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: ResourceL10n.bindingOpen,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _actionButton(
                  onPressed: () async {
                    final url = _url;
                    if (url == null || url.isEmpty) return;
                    await Clipboard.setData(ClipboardData(text: url));
                    if (context.mounted) {
                      showToast(context, ResourceL10n.bindingCopied);
                    }
                  },
                  icon: const Icon(NavoGlyph.copy, size: 18),
                  label: ResourceL10n.bindingCopyLink,
                ),
              ),
            ],
          ),
        ];
      case _Phase.idle:
        return [
          glassSurface(
            semantic: GlassSemantic.overlay,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _stepRow(1, ResourceL10n.bindingStep1),
                  _stepRow(2, ResourceL10n.bindingStep2),
                  _stepRow(3, ResourceL10n.bindingStep3),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _actionButton(
            onPressed: () => unawaited(_start()),
            icon: const Icon(Icons.telegram_rounded, size: 18),
            label: ResourceL10n.bindingStart,
            prominent: true,
          ),
        ];
    }
  }

  Widget _actionButton({
    required VoidCallback? onPressed,
    required Widget icon,
    required String label,
    bool prominent = false,
  }) {
    return NavoGlassButton(
      onPressed: onPressed,
      prominent: prominent,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(width: 8),
          Flexible(child: Text(label)),
        ],
      ),
    );
  }

  Widget _stepRow(int index, String text) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.colors.action.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Text(
              '$index',
              style: AppTextStyle.caption(
                context.colors.action,
                weight: AppTextWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppTextStyle.footnote(
                c.textSecondary,
              ).copyWith(fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stateCard({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    bool loading = false,
  }) {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.overlay,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: loading
                  ? Padding(
                      padding: const EdgeInsets.all(11),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: color,
                      ),
                    )
                  : Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.body(
                      c.textPrimary,
                      weight: AppTextWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: AppTextStyle.caption(
                      c.textSecondary,
                    ).copyWith(fontSize: 12.5, height: 1.4),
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
