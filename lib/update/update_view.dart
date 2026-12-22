import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app/independent_window_coordinator.dart';
import '../call/call_session_coordinator.dart';
import '../components/modern_ui.dart';
import '../components/navo_glass_dialog.dart';
import '../components/page_layout.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../media/media_session_coordinator.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'distribution.dart';
import 'platform_updates.dart';
import 'release.dart';
import 'update_service.dart';

final _service = UpdateService.shared;

class UpdateHost extends StatefulWidget {
  const UpdateHost({super.key, required this.child, required this.blocked});
  final Widget child;
  final bool Function() blocked;

  @override
  State<UpdateHost> createState() => _UpdateHostState();
}

class _UpdateHostState extends State<UpdateHost> with WidgetsBindingObserver {
  Timer? _timer;
  bool _dialog = false;
  bool _running = false;
  bool _refreshPlay = false;

  @override
  void initState() {
    super.initState();
    if (!kReleaseMode) return;
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      bridge.setMethodCallHandler((call) async {
        if (call.method == 'changed') {
          if (_dialog && _foreground && !_service.busy) {
            await _service.check(manual: true, refreshStore: true);
          } else {
            _refreshPlay = true;
            _schedule(1);
          }
        }
      });
    }
    _schedule(12);
  }

  void _schedule(int seconds) {
    _timer?.cancel();
    if (mounted) _timer = Timer(Duration(seconds: seconds), _tick);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_service.channel == 'play' && _service.release != null) {
        if (_dialog && !_service.busy) {
          unawaited(_service.check(manual: true, refreshStore: true));
          return;
        }
        _refreshPlay = true;
      }
      _schedule(5);
    } else {
      _timer?.cancel();
    }
  }

  bool get _foreground =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get _blocked =>
      widget.blocked() ||
      _service.isRecording ||
      CallSessionCoordinator.shared.occupied ||
      IndependentWindowCoordinator.instance.systemPictureInPictureActive ||
      MediaSessionCoordinator.shared.hasForegroundPlayback ||
      ModalRoute.of(context)?.isCurrent == false ||
      MediaQuery.viewInsetsOf(context).bottom > 0 ||
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorStateOfType<EditableTextState>() !=
          null;

  Future<void> _tick() async {
    if (!_foreground || _running) return;
    if (_dialog || _service.busy) {
      _schedule(30);
      return;
    }
    _running = true;
    try {
      final refresh = _refreshPlay;
      _refreshPlay = false;
      await _service.check(refreshStore: refresh);
      if (!mounted || !_foreground || _blocked) return;
      final update = _service.release;
      if (update != null && _service.pending) {
        _service.presented();
        if (update.resume) {
          await _service.action();
          return;
        }
        _dialog = true;
        unawaited(_service.autoDownload());
        await showNavoGlassDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) => ListenableBuilder(
            listenable: _service,
            builder: (context, _) => PopScope(
              canPop: _service.release?.required != true,
              child: NavoGlassDialog(
                content: const _UpdatePanel(dialog: true),
                actions: [
                  if (_service.release?.skippable == true)
                    TextButton(
                      onPressed: () {
                        unawaited(_service.defer(skip: true));
                        Navigator.pop(context);
                      },
                      child: Text(AppStrings.t(AppStringKeys.updateSkip)),
                    ),
                  if (_service.release?.required != true)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                      },
                      child: Text(AppStrings.t(AppStringKeys.updateLater)),
                    ),
                ],
              ),
            ),
          ),
        );
        if (identical(update, _service.release) &&
            _service.badge.value != null) {
          await _service.defer();
        }
      } else {
        unawaited(_service.autoDownload());
      }
    } finally {
      _running = false;
      _dialog = false;
      if (_foreground) {
        final due = _service.lastCheck
            ?.add(daily)
            .difference(DateTime.now())
            .inSeconds;
        _schedule(
          _refreshPlay
              ? 1
              : _service.pending
              ? 30
              : due == null || due <= 0
              ? 3600
              : due + 1,
        );
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (kReleaseMode && Platform.isAndroid) bridge.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class UpdateView extends StatefulWidget {
  const UpdateView({super.key});
  @override
  State<UpdateView> createState() => _UpdateViewState();
}

class _UpdateViewState extends State<UpdateView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _service.presented();
      if (_service.state == UpdateState.idle) {
        unawaited(_service.check(manual: true));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.updateSoftware)),
            Expanded(
              child: NavoPageContent(
                child: ListenableBuilder(
                  listenable: _service,
                  builder: (context, _) => ListView(
                    padding: const EdgeInsets.all(AppSpacing.xxl),
                    children: [
                      const Center(child: NavoLogo()),
                      const SizedBox(height: AppSpacing.lg),
                      Center(
                        child: Text(
                          'Navo',
                          style: AppTextStyle.title(c.textPrimary),
                        ),
                      ),
                      if (_service.installed case final version?)
                        Text(
                          '${AppStrings.t(AppStringKeys.updateInstalled)} ${version.version} (${version.buildNumber})',
                          textAlign: TextAlign.center,
                          style: AppTextStyle.footnote(c.textSecondary),
                        ),
                      const SizedBox(height: AppSpacing.xxl),
                      if (_service.source case final source?) ...[
                        _DistributionCard(source),
                        const SizedBox(height: AppSpacing.lg),
                      ],
                      const SettingsCard(children: [_UpdatePanel()]),
                      if (_service.canDownload) ...[
                        const SizedBox(height: AppSpacing.lg),
                        SettingsCard.rows(
                          children: [
                            SettingsSwitchRow(
                              leading: Icon(
                                Icons.wifi_rounded,
                                color: c.action,
                              ),
                              title: AppStrings.t(AppStringKeys.updateWifi),
                              value: _service.wifi,
                              onChanged: _service.setWifi,
                            ),
                          ],
                        ),
                      ],
                      if (_service.lastCheck case final time?)
                        Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Text(
                            '${AppStrings.t(AppStringKeys.updateLastCheck)} · ${DateFormat.yMd().add_Hm().format(time)}',
                            textAlign: TextAlign.center,
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

extension _SourceLabels on Distribution {
  String get title => switch (this) {
    Distribution.play || Distribution.playListing => 'Google Play',
    Distribution.playCopy => AppStrings.t(AppStringKeys.updatePlayCopy),
    Distribution.otherStore => AppStrings.t(AppStringKeys.updateOtherStore),
    Distribution.ios => 'App Store',
    Distribution.macStore => 'Mac App Store',
    Distribution.testFlight => 'TestFlight',
    Distribution.signedIos => AppStrings.t(AppStringKeys.updateSigned),
    Distribution.microsoft => 'Microsoft Store',
    Distribution.msix || Distribution.msixUnverified => 'MSIX',
    Distribution.unknown => AppStrings.t(AppStringKeys.updateUnknown),
    Distribution.arm32 ||
    Distribution.arm64 ||
    Distribution.mac ||
    Distribution.windows => AppStrings.t(AppStringKeys.updateDirect),
  };

  String get method => switch (this) {
    Distribution.mac => AppStrings.t(AppStringKeys.updateSparkle),
    Distribution.arm32 ||
    Distribution.arm64 ||
    Distribution.windows => AppStrings.t(AppStringKeys.updateInApp),
    Distribution.otherStore => AppStrings.t(AppStringKeys.updateOriginalStore),
    Distribution.playCopy || Distribution.playListing => 'Google Play',
    Distribution.msix ||
    Distribution.signedIos => AppStrings.t(AppStringKeys.updateManual),
    Distribution.msixUnverified ||
    Distribution.unknown => AppStrings.t(AppStringKeys.updateUnknown),
    Distribution.ios ||
    Distribution.macStore ||
    Distribution.microsoft => AppStrings.t(AppStringKeys.updateViaStore),
    Distribution.play => AppStrings.t(AppStringKeys.updateInApp),
    Distribution.testFlight => AppStrings.t(AppStringKeys.updateBetaMethod),
  };
}

class _DistributionCard extends StatelessWidget {
  const _DistributionCard(this.source);
  final Distribution source;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget field(IconData icon, String key, String value) {
      final label = Text(
        AppStrings.t(key),
        style: AppTextStyle.footnote(colors.textSecondary),
      );
      final text = Text(
        value,
        style: AppTextStyle.bodyLarge(colors.textPrimary),
      );
      return Semantics(
        container: true,
        child: Row(
          children: [
            Icon(icon, size: 21, color: colors.action),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  if (bounds.maxWidth < 300 ||
                      MediaQuery.textScalerOf(context).scale(16) > 20) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label,
                        const SizedBox(height: AppSpacing.xs),
                        text,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Flexible(child: label),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: text,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    return SettingsCard(
      children: [
        field(
          Icons.inventory_2_outlined,
          AppStringKeys.updateChannel,
          source.title,
        ),
        Divider(indent: 33, height: 28, color: colors.divider),
        field(
          Icons.system_update_alt_rounded,
          AppStringKeys.updateMethod,
          source.method,
        ),
      ],
    );
  }
}

class _ManagedUpdate extends StatelessWidget {
  const _ManagedUpdate(this.source);
  final Distribution source;

  @override
  Widget build(BuildContext context) {
    final hint = switch (source) {
      Distribution.testFlight => AppStringKeys.updateBetaHint,
      Distribution.signedIos => AppStringKeys.updateSignedHint,
      Distribution.msix => AppStringKeys.updatePackageHint,
      Distribution.msixUnverified => AppStringKeys.updateLicenseHint,
      Distribution.otherStore => AppStringKeys.updateOtherHint,
      Distribution.playCopy ||
      Distribution.playListing => AppStringKeys.updatePlayHint,
      _ => AppStringKeys.updateUnknownHint,
    };
    final link = switch (source) {
      Distribution.testFlight => AppStringKeys.updateOpenBeta,
      Distribution.playCopy ||
      Distribution.playListing ||
      Distribution.msixUnverified ||
      Distribution.otherStore => AppStringKeys.updateStore,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppStrings.t(hint),
          style: AppTextStyle.bodyLarge(context.colors.textSecondary),
        ),
        if (link != null) ...[
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: AppStrings.t(link),
            expanded: true,
            onPressed: () async {
              try {
                await openManagedSource(source);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        AppStrings.t(
                          source == Distribution.otherStore
                              ? AppStringKeys.updateOtherHint
                              : AppStringKeys.updateFailed,
                        ),
                      ),
                    ),
                  );
                }
              }
            },
          ),
        ],
        if (source == Distribution.unknown ||
            source == Distribution.msixUnverified ||
            source == Distribution.playListing)
          TextButton(
            onPressed: _service.busy
                ? null
                : () => _service.check(manual: true),
            child: Text(AppStrings.t(AppStringKeys.updateDetect)),
          ),
      ],
    );
  }
}

class _UpdatePanel extends StatelessWidget {
  const _UpdatePanel({this.dialog = false});
  final bool dialog;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final source = _service.source;
    if (source != null && !source.canCheck) return _ManagedUpdate(source);
    final release = _service.release;
    final description = release?.description(AppStrings.currentLocaleKey) ?? '';
    final state = _service.state;
    final downloading = state == UpdateState.downloading;
    final checking = state == UpdateState.checking || state == UpdateState.idle;
    final heading = switch (state) {
      UpdateState.idle || UpdateState.checking => AppStringKeys.updateChecking,
      UpdateState.latest => AppStringKeys.updateLatest,
      UpdateState.failed => AppStringKeys.updateFailed,
      UpdateState.ready => AppStringKeys.updateReady,
      _ => switch (release?.priority) {
        Priority.important => AppStringKeys.updateImportant,
        Priority.required => AppStringKeys.updateRequired,
        _ => AppStringKeys.updateNewVersionFound,
      },
    };
    final action = state == UpdateState.failed
        ? AppStringKeys.startupRetry
        : release == null
        ? AppStringKeys.updateCheck
        : state == UpdateState.ready
        ? release.channel == 'windows'
              ? AppStringKeys.updateQuitInstall
              : AppStringKeys.updateInstall
        : release.downloadable
        ? AppStringKeys.updateDownload
        : AppStringKeys.updateAction;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dialog)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Center(child: NavoLogo(size: 52)),
          ),
        Text(
          AppStrings.t(heading),
          textAlign: TextAlign.center,
          style: AppTextStyle.title(
            state == UpdateState.failed ? c.danger : c.textPrimary,
          ),
        ),
        if (release != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            [
              'Navo ${release.label}',
              if (release.build > 0) '${release.build}',
              if (release.size > 0)
                '${(release.size / 1048576).toStringAsFixed(1)} MB',
            ].join('  ·  '),
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote(c.textSecondary),
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(description, style: AppTextStyle.bodyLarge(c.textPrimary)),
          ],
        ],
        const SizedBox(height: AppSpacing.lg),
        if (checking || downloading || state == UpdateState.opening)
          LinearProgressIndicator(
            value: downloading ? _service.progress : null,
            color: c.action,
          ),
        if (downloading)
          TextButton(
            onPressed: _service.cancel,
            child: Text(
              '${AppStrings.t(AppStringKeys.downloadManagerCancel)} · ${(_service.progress * 100).floor()}%',
            ),
          )
        else if (!checking && state != UpdateState.opening)
          PrimaryButton(
            label: AppStrings.t(action),
            expanded: true,
            enabled: !_service.busy,
            onPressed: _service.action,
          ),
        if (release != null && !_service.busy && (!dialog || release.required))
          TextButton(
            onPressed: () => _service.check(manual: true),
            child: Text(AppStrings.t(AppStringKeys.updateCheck)),
          ),
        if (_service.channel case final channel?)
          if (state == UpdateState.failed ||
              !dialog && !suffixes.containsKey(channel))
            TextButton(
              onPressed: () async {
                try {
                  await external(release?.store ?? storeLink(channel));
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(
                        content: Text(AppStrings.t(AppStringKeys.updateFailed)),
                      ),
                    );
                  }
                }
              },
              child: Text(
                AppStrings.t(
                  suffixes.containsKey(channel)
                      ? AppStringKeys.updateReleases
                      : AppStringKeys.updateStore,
                ),
              ),
            ),
      ],
    );
  }
}
