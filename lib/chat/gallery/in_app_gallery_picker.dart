//
//  in_app_gallery_picker.dart
//
//  Entry point for the mobile in-app gallery. Handles photo-library permission,
//  shows a denial guide with settings / system-picker fallback, then opens
//  [InAppGalleryPage]. Desktop callers should keep using image_picker.
//

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../../components/app_icons.dart';
import '../../components/confirm_dialog.dart';
import '../../components/modern_ui.dart';
import '../../theme/app_theme.dart';
import 'gallery_permission.dart';
import 'in_app_gallery_page.dart';

export 'in_app_gallery_page.dart'
    show
        InAppGalleryResult,
        InAppGalleryCancelled,
        InAppGalleryCamera,
        InAppGalleryPicked;

/// Opens the in-app gallery after ensuring photo access.
///
/// Returns:
/// - [InAppGalleryPicked] with local file paths
/// - [InAppGalleryCamera] when the camera cell was tapped
/// - [InAppGalleryCancelled] when dismissed / denied without picking
Future<InAppGalleryResult> showInAppGalleryPicker({
  required BuildContext context,
  int maxSelect = 100,
  bool showCameraCell = true,
}) async {
  final current = await checkGalleryAccess();
  var access =
      galleryAccessIsUsable(current) ||
          current == GalleryAccess.permanentlyDenied
      ? current
      : await requestGalleryAccess();
  if (!context.mounted) return const InAppGalleryCancelled();

  // Leave the first refusal alone. On a later attempt, the existing guide
  // offers Settings, the system picker, and Cancel without forcing a route.
  if (!galleryAccessIsUsable(access) &&
      current != GalleryAccess.permanentlyDenied) {
    return const InAppGalleryCancelled();
  }

  if (!galleryAccessIsUsable(access)) {
    if (!context.mounted) return const InAppGalleryCancelled();
    final guided = await _showPermissionGuide(context: context, access: access);
    if (!context.mounted) return const InAppGalleryCancelled();
    if (guided == null) return const InAppGalleryCancelled();

    switch (guided) {
      case _GuideAction.systemPicker:
        return _pickViaSystemPicker(context, maxSelect);
      case _GuideAction.allow:
        access = await requestGalleryAccess();
        if (!context.mounted) return const InAppGalleryCancelled();
        break;
      case _GuideAction.openSettings:
        if (!await openGalleryAppSettings()) {
          return const InAppGalleryCancelled();
        }
        await waitForAppResume();
        if (!context.mounted) return const InAppGalleryCancelled();
        access = await checkGalleryAccess();
        break;
    }
  }

  if (!galleryAccessIsUsable(access)) return const InAppGalleryCancelled();

  if (!context.mounted) return const InAppGalleryCancelled();
  return _pushGalleryPage(
    context: context,
    access: access,
    maxSelect: maxSelect,
    showCameraCell: showCameraCell,
  );
}

Future<InAppGalleryResult> _pushGalleryPage({
  required BuildContext context,
  required GalleryAccess access,
  required int maxSelect,
  required bool showCameraCell,
}) async {
  final result = await NavoRouter.pushPage<InAppGalleryResult>(
    context,
    InAppGalleryPage(
      access: access,
      maxSelect: maxSelect,
      showCameraCell: showCameraCell,
    ),
  );
  return result ?? const InAppGalleryCancelled();
}

Future<InAppGalleryResult> _pickViaSystemPicker(
  BuildContext context,
  int maxSelect,
) async {
  try {
    final media = await ImagePicker().pickMultipleMedia();
    if (media.isEmpty) return const InAppGalleryCancelled();
    if (!context.mounted) return const InAppGalleryCancelled();
    final result = await NavoRouter.pushPage<InAppGalleryResult>(
      context,
      InAppGalleryPage(
        access: GalleryAccess.limited,
        localOnly: true,
        showCameraCell: false,
        maxSelect: maxSelect,
        initialPaths: media.take(maxSelect).map((x) => x.path).toList(),
      ),
    );
    return result ?? const InAppGalleryCancelled();
  } catch (_) {
    return const InAppGalleryCancelled();
  }
}

enum _GuideAction { allow, openSettings, systemPicker }

Future<_GuideAction?> _showPermissionGuide({
  required BuildContext context,
  required GalleryAccess access,
}) {
  final preferSettings = access == GalleryAccess.permanentlyDenied;
  return showGlassSheet<_GuideAction>(
    context: context,
    builder: (context) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                HeroAppIcons.images,
                size: 40,
                color: context.colors.action,
              ),
              const SizedBox(height: 16),
              Text(
                AppStrings.t(AppStringKeys.galleryPermissionTitle),
                textAlign: TextAlign.center,
                style: AppTextStyle.title(
                  context.colors.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                AppStrings.t(AppStringKeys.galleryPermissionBody),
                textAlign: TextAlign.center,
                style: AppTextStyle.body(context.colors.textSecondary),
              ),
              const SizedBox(height: 20),
              if (preferSettings)
                PrimaryButton(
                  label: AppStringKeys.galleryPermissionOpenSettings,
                  expanded: true,
                  onPressed: () =>
                      Navigator.of(context).pop(_GuideAction.openSettings),
                )
              else ...[
                PrimaryButton(
                  label: AppStringKeys.galleryPermissionAllow,
                  expanded: true,
                  onPressed: () =>
                      Navigator.of(context).pop(_GuideAction.allow),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).pop(_GuideAction.openSettings),
                  child: Text(
                    AppStrings.t(AppStringKeys.galleryPermissionOpenSettings),
                    style: AppTextStyle.callout(context.colors.action),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextButton(
                onPressed: () =>
                    Navigator.of(context).pop(_GuideAction.systemPicker),
                child: Text(
                  AppStrings.t(AppStringKeys.galleryPermissionUseSystemPicker),
                  style: AppTextStyle.callout(context.colors.action),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  AppStrings.t(AppStringKeys.countryPickerCancel),
                  style: AppTextStyle.callout(context.colors.textSecondary),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
