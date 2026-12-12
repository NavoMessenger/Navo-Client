//
//  wallpaper_source.dart
//
//  Wallpaper origin for the chat backdrop: built-in gradients, a TDLib
//  background, or a local image from the photo library.
//

enum WallpaperSource {
  builtin,
  tdBackground,
  customLocal;

  static WallpaperSource fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return WallpaperSource.builtin;
  }
}
