import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/gallery/gallery_permission.dart';
import 'package:photo_manager/photo_manager.dart';

void main() {
  group('galleryAccessFromPermissionState', () {
    test('maps authorized and limited as usable', () {
      expect(
        galleryAccessFromPermissionState(PermissionState.authorized),
        GalleryAccess.authorized,
      );
      expect(
        galleryAccessFromPermissionState(PermissionState.limited),
        GalleryAccess.limited,
      );
      expect(galleryAccessIsUsable(GalleryAccess.authorized), isTrue);
      expect(galleryAccessIsUsable(GalleryAccess.limited), isTrue);
      expect(galleryAccessIsUsable(GalleryAccess.denied), isFalse);
    });

    test('maps restricted to permanentlyDenied', () {
      expect(
        galleryAccessFromPermissionState(PermissionState.restricted),
        GalleryAccess.permanentlyDenied,
      );
    });

    test('maps denied and notDetermined to denied', () {
      expect(
        galleryAccessFromPermissionState(PermissionState.denied),
        GalleryAccess.denied,
      );
      expect(
        galleryAccessFromPermissionState(PermissionState.notDetermined),
        GalleryAccess.denied,
      );
    });
  });

  group('isGalleryPermanentlyDeniedFromStatuses', () {
    test('iOS uses photos only', () {
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: true,
          videosPermanentOrRestricted: false,
          storagePermanent: false,
          isIOS: true,
          isAndroid: false,
        ),
        isTrue,
      );
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: false,
          videosPermanentOrRestricted: true,
          storagePermanent: true,
          isIOS: true,
          isAndroid: false,
        ),
        isFalse,
      );
    });

    test('Android treats photos or videos permanent as permanent', () {
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: true,
          videosPermanentOrRestricted: false,
          storagePermanent: false,
          isIOS: false,
          isAndroid: true,
        ),
        isTrue,
      );
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: false,
          videosPermanentOrRestricted: true,
          storagePermanent: false,
          isIOS: false,
          isAndroid: true,
        ),
        isTrue,
      );
    });

    test('Android falls back to storage permanent', () {
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: false,
          videosPermanentOrRestricted: false,
          storagePermanent: true,
          isIOS: false,
          isAndroid: true,
        ),
        isTrue,
      );
      expect(
        isGalleryPermanentlyDeniedFromStatuses(
          photosPermanentOrRestricted: false,
          videosPermanentOrRestricted: false,
          storagePermanent: false,
          isIOS: false,
          isAndroid: true,
        ),
        isFalse,
      );
    });
  });
}
