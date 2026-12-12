import 'package:flutter/foundation.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';

@immutable
class BotDescription {
  const BotDescription({required this.text, this.photoSizes = const [],
    this.animation, this.poster, this.miniThumb, this.width = 1, this.height = 1});
  final String text;
  final List<Map<String, dynamic>> photoSizes;
  final TdFileRef? animation;
  final TdFileRef? poster;
  final Uint8List? miniThumb;
  final double width;
  final double height;
  bool get isEmpty => text.isEmpty && photoSizes.isEmpty && animation == null;

  factory BotDescription.fromJson(Map<String, dynamic> info) {
    final photo = info.obj('photo');
    final animation = info.obj('animation');
    final sizes = photo?.objects('sizes') ?? const <Map<String, dynamic>>[];
    final size = sizes.isEmpty ? null : sizes.last;
    final thumb = animation?.obj('thumbnail');
    final mini = TDParse.decodeMiniThumb((animation ?? photo)?.obj('minithumbnail'));
    return BotDescription(
      text: info.str('description')?.trim() ?? '',
      photoSizes: List.unmodifiable(sizes.map((s) => Map<String, dynamic>.unmodifiable(s))),
      animation: TDParse.fileRef(animation?.obj('animation')),
      poster: TDParse.fileRef(thumb?.obj('file'), miniThumb: mini),
      miniThumb: mini,
      width: ((animation ?? size)?.integer('width') ?? 1).clamp(1, 100000).toDouble(),
      height: ((animation ?? size)?.integer('height') ?? 1).clamp(1, 100000).toDouble(),
    );
  }

  TdFileRef? imageFor(double physicalWidth) {
    final sorted = [...photoSizes]..sort((a,b) =>
        (a.integer('width') ?? 0).compareTo(b.integer('width') ?? 0));
    if (sorted.isEmpty) return poster;
    final size = sorted.firstWhere((s) => (s.integer('width') ?? 0) >= physicalWidth,
        orElse: () => sorted.last);
    return TDParse.fileRef(size.obj('photo'), miniThumb: miniThumb);
  }
}
