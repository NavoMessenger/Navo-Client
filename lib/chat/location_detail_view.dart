//
//  location_detail_view.dart
//
//  Location / venue map and live marker for the original message. Uses native
//  Apple Maps on iOS and flutter_map + OpenStreetMap elsewhere, matching the
//  sender-side location picker stack.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apple_maps_flutter/apple_maps_flutter.dart' as amap;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_reports.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'live_location_controls.dart';
import 'live_location_service.dart';
import 'live_location_strings.dart';
import 'live_location_tracker.dart';

class LocationDetailView extends StatefulWidget {
  const LocationDetailView({
    super.key,
    required this.location,
    this.chatId,
    this.messageId,
    this.accountSlot,
  });
  final int? chatId, messageId, accountSlot;

  final MessageLocation location;

  @override
  State<LocationDetailView> createState() => _LocationDetailViewState();
}

class _LocationDetailViewState extends State<LocationDetailView> {
  final MapController _map = MapController();
  late final TdMediaReports _reports;
  LiveLocationTracker? _tracker;
  amap.AppleMapController? _apple;
  bool _mapReady = false;
  bool _extending = false;
  LatLng? _lastPoint;
  MessageLocation get _location => _tracker?.location ?? widget.location;
  String _resolvedAddress = '';
  bool _geocoding = false;
  String _languageTag = 'en';

  LatLng get _point => LatLng(_location.latitude, _location.longitude);

  String get _title {
    if (widget.location.isLive) {
      return AppStrings.t(
        (_tracker?.remaining ?? _location.remainingAt(DateTime.now())) > 0
            ? AppStringKeys.navoLiveLocation
            : AppStringKeys.navoLocationEnded,
      );
    }
    final t = widget.location.title?.trim();
    if (t != null && t.isNotEmpty) return t;
    final resolved = _resolvedAddress.trim();
    if (resolved.isNotEmpty) return resolved.split('，').first;
    return AppStrings.t(AppStringKeys.composerLocation);
  }

  String get _subtitle {
    final tracker = _tracker;
    if (tracker != null && tracker.remaining > 0) {
      return LiveLocationStrings.current.remaining(tracker.remaining);
    }
    final address = widget.location.address?.trim();
    if (address != null && address.isNotEmpty) return address;
    return _resolvedAddress.trim();
  }

  @override
  void initState() {
    super.initState();
    _reports = TdMediaReports(accountSlot: widget.accountSlot);
    if (widget.location.isLive &&
        widget.chatId != null &&
        widget.messageId != null) {
      _lastPoint = _point;
      _tracker =
          LiveLocationTracker(
              TdClient.shared,
              widget.location,
              slot: widget.accountSlot ?? TdClient.shared.activeSlot,
              chatId: widget.chatId!,
              messageId: widget.messageId!,
            )
            ..addListener(_onLiveUpdate)
            ..start();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.chatId != null &&
          widget.messageId != null &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        unawaited(_reports.opened(widget.chatId!, widget.messageId!));
      }
      if (widget.location.isLive) return;
      if ((widget.location.title?.trim().isEmpty ?? true) ||
          (widget.location.address?.trim().isEmpty ?? true)) {
        unawaited(_reverseGeocode());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _languageTag = Localizations.localeOf(context).toLanguageTag();
  }

  @override
  void dispose() {
    _tracker?.dispose();
    _map.dispose();
    super.dispose();
  }

  void _onLiveUpdate() {
    if (!mounted) return;
    final moved = _lastPoint != _point;
    _lastPoint = _point;
    setState(() {});
    if (moved && _tracker!.following) _centerMarker();
  }

  void _centerMarker() {
    if (!_mapReady) return;
    _tracker?.following = true;
    if (Platform.isIOS) {
      unawaited(
        _apple?.animateCamera(
          amap.CameraUpdate.newLatLng(
            amap.LatLng(_point.latitude, _point.longitude),
          ),
        ),
      );
    } else {
      _map.move(_point, _map.camera.zoom);
    }
  }

  Future<void> _extend(LiveLocationShare share) async {
    final seconds = await chooseLiveDuration(context);
    if (!mounted || seconds == null || _tracker?.bound != true) return;
    setState(() => _extending = true);
    final ok = await LiveLocationService.shared.extend(share, seconds);
    if (!mounted) return;
    setState(() => _extending = false);
    if (!ok) showToast(context, LiveLocationStrings.current.failed);
  }

  Widget _controls(LiveLocationTracker tracker) {
    final service = LiveLocationService.shared;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final share = tracker.bound
            ? service.find(tracker.slot, tracker.chatId, tracker.messageId)
            : null;
        final labels = LiveLocationStrings.current;
        return Wrap(
          alignment: WrapAlignment.center,
          children: [
            IconButton(
              tooltip: AppStrings.t(AppStringKeys.composerLocation),
              onPressed: _centerMarker,
              icon: AppIcon(
                HeroAppIcons.locationDot,
                size: 20,
                color: context.colors.action,
              ),
            ),
            if (share != null && !share.pendingStop) ...[
              if (!share.infinite && tracker.remaining > 0)
                TextButton(
                  onPressed: _extending ? null : () => _extend(share),
                  child: Text(labels.extend),
                ),
              TextButton(
                onPressed: () => service.stop(share),
                child: Text(labels.stop),
              ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _reverseGeocode() async {
    setState(() => _geocoding = true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': widget.location.latitude.toStringAsFixed(6),
        'lon': widget.location.longitude.toStringAsFixed(6),
        'accept-language': _languageTag,
        'zoom': '18',
      });
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'Navo/1.0');
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        throw const HttpException('Reverse geocoding failed');
      }
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      final name = (json is Map ? json['display_name'] : null) as String?;
      if (!mounted) return;
      setState(() {
        _resolvedAddress = name ?? '';
        _geocoding = false;
      });
    } catch (_) {
      if (mounted) setState(() => _geocoding = false);
    } finally {
      client.close(force: true);
    }
  }

  Widget _mapWidget() {
    if (Platform.isIOS) {
      return amap.AppleMap(
        initialCameraPosition: amap.CameraPosition(
          target: amap.LatLng(_point.latitude, _point.longitude),
          zoom: 16,
        ),
        onMapCreated: (controller) {
          _apple = controller;
          _mapReady = true;
        },
        rotateGesturesEnabled: false,
        pitchGesturesEnabled: false,
        annotations: {
          amap.Annotation(
            annotationId: amap.AnnotationId('location'),
            position: amap.LatLng(_point.latitude, _point.longitude),
            infoWindow: amap.InfoWindow(
              title: _title,
              snippet: _subtitle.isEmpty ? null : _subtitle,
            ),
          ),
        },
      );
    }
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        onMapReady: () => _mapReady = true,
        onPositionChanged: (_, gesture) {
          if (gesture) _tracker?.following = false;
        },
        initialCenter: _point,
        initialZoom: 16,
        interactionOptions: const InteractionOptions(
          flags:
              InteractiveFlag.drag |
              InteractiveFlag.flingAnimation |
              InteractiveFlag.pinchMove |
              InteractiveFlag.pinchZoom |
              InteractiveFlag.doubleTapZoom |
              InteractiveFlag.doubleTapDragZoom |
              InteractiveFlag.scrollWheelZoom,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'im.navo.app',
        ),
        const RichAttributionWidget(
          attributions: [TextSourceAttribution('OpenStreetMap contributors')],
        ),
        MarkerLayer(
          markers: [
            Marker(
              point: _point,
              width: 42,
              height: 42,
              alignment: Alignment.topCenter,
              child: AppIcon(
                HeroAppIcons.locationPin,
                size: 38,
                color: context.colors.action,
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return EscDismissible(
      onEscape: () => Navigator.of(context).maybePop(),
      child: Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Column(
            children: [
              NavHeader(
                title: AppStrings.t(AppStringKeys.composerLocation),
                onBack: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Listener(
                  onPointerMove: (_) => _tracker?.following = false,
                  child: _mapWidget(),
                ),
              ),
              if (_tracker case final tracker?) _controls(tracker),
              glassSurface(
                semantic: GlassSemantic.control,
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(
                  16,
                  14,
                  16,
                  14 + MediaQuery.of(context).padding.bottom,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppIcon(
                      HeroAppIcons.locationPin,
                      size: 20,
                      color: context.colors.action,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _geocoding && _subtitle.isEmpty
                                ? AppStrings.t(
                                    AppStringKeys
                                        .locationDetailFetchingLocation,
                                  )
                                : (_subtitle.isEmpty
                                      ? '${_location.latitude.toStringAsFixed(6)}, ${_location.longitude.toStringAsFixed(6)}'
                                      : _subtitle),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
