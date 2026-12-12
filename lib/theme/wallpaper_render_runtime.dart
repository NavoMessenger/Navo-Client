import 'pattern_tile_repository.dart';
import 'wallpaper_gradient_codec.dart';
import 'wallpaper_motion_clock.dart';

/// Content-free diagnostics for the shared renderer, independent of TDLib UI.
abstract final class WallpaperRenderRuntime {
  static Map<String, int> get debugSnapshot => {
    ...FreeformGradientCodec.debugSnapshot,
    ...WallpaperMotionClock.shared.debugSnapshot,
    'wallpaper_pattern_tiles': PatternTileRepository.shared.entryCount,
    'wallpaper_pattern_bytes': PatternTileRepository.shared.decodedBytes,
  };
}
