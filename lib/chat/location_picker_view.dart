//
//  location_picker_view.dart
//
//  messenger-style location picker with a fixed centre pin — pan the map to aim
//  the pin; the centre coordinate is what gets sent. Uses the native Apple Maps
//  (MapKit) on iOS and flutter_map + OpenStreetMap tiles elsewhere. A 我的位置
//  button recentres on the GPS fix and the current centre's address is
//  reverse-geocoded (best-effort) into a bottom card. 发送 returns the chosen LatLng.
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apple_maps_flutter/apple_maps_flutter.dart' as amap;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../platform/permission_settings_guide.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'live_location_controls.dart';
import 'live_location_strings.dart';

class LocationPickerView extends StatefulWidget {
  const LocationPickerView({
    super.key,
    required this.initial,
    this.locateOnOpen = false,
    this.recipient = '',
    this.stars = 0,
    this.onShare,
  });
  final LatLng initial;
  final bool locateOnOpen;
  final String recipient;
  final int stars;
  final Future<bool> Function(int seconds, bool Function() visible)? onShare;

  @override
  State<LocationPickerView> createState() => _LocationPickerViewState();
}

class _LocationPickerViewState extends State<LocationPickerView> {
  final MapController _map = MapController(); // flutter_map (Android / OSM)
  amap.AppleMapController? _appleCtrl; // Apple MapKit (iOS)
  late LatLng _center = widget.initial;
  String _address = '';
  bool _geocoding = false;
  bool _locating = false;
  bool _sharing = false;
  String? _locationErrorKey;
  String _languageTag = 'en';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_reverseGeocode(_center));
      if (widget.locateOnOpen) unawaited(_myLocation());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _languageTag = Localizations.localeOf(context).toLanguageTag();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _map.dispose();
    super.dispose();
  }

  void _onMove(MapCamera camera, bool hasGesture) {
    _center = camera.center;
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 650),
      () => _reverseGeocode(_center),
    );
  }

  /// Best-effort OSM Nominatim reverse geocode → a human address line.
  Future<void> _reverseGeocode(LatLng p) async {
    if (mounted) setState(() => _geocoding = true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': p.latitude.toStringAsFixed(6),
        'lon': p.longitude.toStringAsFixed(6),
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
      if (mounted) {
        setState(() {
          _address = name ?? '';
          _geocoding = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _geocoding = false);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _myLocation() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _locationErrorKey = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) {
          setState(() {
            _locationErrorKey = AppStringKeys.locationServicesDisabled;
          });
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      final deniedBeforeRequest = perm == LocationPermission.deniedForever;
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _locationErrorKey = perm == LocationPermission.deniedForever
                ? AppStringKeys.locationPermissionSettings
                : AppStringKeys.locationPermissionDenied;
          });
        }
        if (deniedBeforeRequest &&
            perm == LocationPermission.deniedForever &&
            mounted &&
            _locationErrorKey == AppStringKeys.locationPermissionSettings) {
          // The user explicitly asked for their location again. The guide is
          // optional and never opens Settings on its own.
          await PermissionSettingsGuide.show(
            context,
            DevicePermission.location,
            onReturn: _refreshLocationAfterSettings,
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      final p = LatLng(pos.latitude, pos.longitude);
      if (Platform.isIOS) {
        unawaited(
          _appleCtrl?.animateCamera(
            amap.CameraUpdate.newLatLngZoom(
              amap.LatLng(p.latitude, p.longitude),
              16,
            ),
          ),
        );
      } else {
        _map.move(p, 16);
      }
      _center = p;
      unawaited(_reverseGeocode(p));
    } catch (_) {
      if (mounted) {
        setState(() {
          _locationErrorKey = AppStringKeys.locationUnavailable;
        });
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _refreshLocationAfterSettings() async {
    final permission = await Geolocator.checkPermission();
    if (!mounted) return;
    if (permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse) {
      await _myLocation();
    } else {
      setState(
        () => _locationErrorKey = permission == LocationPermission.deniedForever
            ? AppStringKeys.locationPermissionSettings
            : AppStringKeys.locationPermissionDenied,
      );
    }
  }

  Future<void> _share() async {
    if (_sharing || widget.onShare == null) return;
    final seconds = await chooseLiveDuration(
      context,
      recipient: widget.recipient,
      stars: widget.stars,
    );
    if (!mounted || seconds == null) return;
    setState(() => _sharing = true);
    bool visible() => mounted && (ModalRoute.of(context)?.isCurrent ?? false);
    try {
      if (_locationErrorKey != null) await _myLocation();
      if (!mounted || !visible()) return;
      final ok = await widget.onShare!(seconds, visible);
      if (!mounted || !visible()) return;
      if (ok) {
        Navigator.of(context).pop();
      } else {
        showToast(context, LiveLocationStrings.current.failed);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _send() => Navigator.of(context).pop(_center);

  /// Native Apple Maps (MapKit) on iOS; flutter_map + OSM tiles elsewhere.
  Widget _mapWidget() {
    if (Platform.isIOS) {
      return amap.AppleMap(
        initialCameraPosition: amap.CameraPosition(
          target: amap.LatLng(
            widget.initial.latitude,
            widget.initial.longitude,
          ),
          zoom: 15,
        ),
        myLocationEnabled: true,
        onMapCreated: (c) => _appleCtrl = c,
        onCameraMove: (pos) =>
            _center = LatLng(pos.target.latitude, pos.target.longitude),
        onCameraIdle: () {
          _debounce?.cancel();
          _debounce = Timer(
            const Duration(milliseconds: 350),
            () => _reverseGeocode(_center),
          );
        },
      );
    }
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: widget.initial,
        initialZoom: 16,
        onPositionChanged: _onMove,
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
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.composerLocation),
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _sharing ? null : _send,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: context.colors.action,
                      borderRadius: BorderRadius.circular(AppRadius.small),
                    ),
                    child: Text(
                      AppStrings.t(AppStringKeys.composerSend),
                      style: AppTextStyle.callout(
                        context.colors.onAction,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  _mapWidget(),
                  // Fixed centre pin (its tip marks the chosen point).
                  IgnorePointer(
                    child: Center(
                      child: Transform.translate(
                        offset: const Offset(0, -18),
                        child: AppIcon(
                          HeroAppIcons.locationDot,
                          size: 38,
                          color: context.colors.action,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: NavoGlassIconButton(
                      onPressed: _myLocation,
                      icon: _locating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : AppIcon(
                              HeroAppIcons.locationDot,
                              size: 20,
                              color: context.colors.action,
                            ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.onShare != null)
              TextButton.icon(
                onPressed: _sharing || _locating ? null : _share,
                icon: _sharing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : AppIcon(
                        HeroAppIcons.locationDot,
                        size: 18,
                        color: context.colors.action,
                      ),
                label: Text(LiveLocationStrings.current.share),
              ),
            _addressBar(),
          ],
        ),
      ),
    );
  }

  Widget _addressBar() {
    final c = context.colors;
    final errorKey = _locationErrorKey;
    return glassSurface(
      semantic: GlassSemantic.control,
      width: double.infinity,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        12 + MediaQuery.of(context).padding.bottom,
      ),
      child: Row(
        children: [
          AppIcon(
            HeroAppIcons.locationPin,
            size: 18,
            color: context.colors.action,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              errorKey != null
                  ? AppStrings.t(errorKey)
                  : _geocoding && _address.isEmpty
                  ? AppStrings.t(AppStringKeys.locationDetailFetchingLocation)
                  : (_address.isEmpty
                        ? AppStrings.t(
                            AppStringKeys.locationPickerDragMapToChoose,
                          )
                        : _address),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.callout(c.textPrimary),
            ),
          ),
          if (errorKey == AppStringKeys.locationPermissionSettings ||
              errorKey == AppStringKeys.locationServicesDisabled) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => PermissionSettingsGuide.show(
                context,
                DevicePermission.location,
                openSettings: errorKey == AppStringKeys.locationServicesDisabled
                    ? Geolocator.openLocationSettings
                    : Geolocator.openAppSettings,
                onReturn: _refreshLocationAfterSettings,
              ),
              child: Text(AppStrings.t(AppStringKeys.locationOpenSettings)),
            ),
          ],
        ],
      ),
    );
  }
}
