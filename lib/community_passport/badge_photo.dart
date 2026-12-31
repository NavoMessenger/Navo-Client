import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../components/confirm_dialog.dart';
import 'badge_photo_ort.dart';
import 'community_badge_reference.dart';

/// An edit lives in the local studio only. Neither strokes nor source bytes
/// are part of a network DTO. The cover and HD image use the same output.
class PhotoEdit {
  PhotoEdit(this.source);
  final Uint8List source;
  Uint8List? mask;
  bool keep = true, transparent = false, pending = false;
  double scale = 1, angle = 0;
  Offset offset = Offset.zero;
  final strokes = <_Stroke>[];
  PhotoEdit copy() => PhotoEdit(source)
    ..pending = pending
    ..mask = mask
    ..keep = keep
    ..transparent = transparent
    ..scale = scale
    ..angle = angle
    ..offset = offset
    ..strokes.addAll(strokes);
}

class _Stroke {
  _Stroke(this.restore, this.width, this.points);
  final bool restore;
  final double width;
  final List<Offset> points;
}

Future<ui.Image> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> _bytes(
  ui.Image image, [
  ui.ImageByteFormat format = ui.ImageByteFormat.rawRgba,
]) async {
  final b = (await image.toByteData(format: format))!;
  return b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes);
}

Future<ui.Image> _render(int side, void Function(Canvas, Size) draw) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec), Size.square(side.toDouble()));
  final pic = rec.endRecording();
  try {
    return await pic.toImage(side, side);
  } finally {
    pic.dispose();
  }
}

Future<Uint8List?> _infer(Uint8List rgba) async {
  if (Platform.isIOS)
    return const MethodChannel(
      'navo/badge_subject',
    ).invokeMethod<Uint8List>('mask', rgba);
  final model = (await rootBundle.load(
    'assets/badge_photo/u2netp.onnx',
  )).buffer.asUint8List();
  return Isolate.run(() => localSubjectMask(model, rgba));
}

bool usableSubject(Uint8List alpha) {
  if (alpha.length != 320 * 320) return false;
  int fg = 0, bg = 0;
  for (final a in alpha) {
    if (a > 210) fg++;
    if (a < 40) bg++;
  }
  return fg >= 3500 && bg >= 4200 && fg + bg >= 72000;
}

Future<PhotoEdit> identifyPhoto(
  Uint8List png, {
  bool deferSubject = false,
}) async {
  final edit = PhotoEdit(png);
  final image = await _decode(png);
  try {
    final small = await _render(
      320,
      (c, s) => c.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Offset.zero & s,
        Paint()..filterQuality = FilterQuality.medium,
      ),
    );
    final rgba = await _bytes(small);
    small.dispose();
    int clear = 0;
    for (int i = 3; i < rgba.length; i += 4) {
      if (rgba[i] < 224) clear++;
    }
    if (clear > 1024)
      return edit
        ..transparent = true
        ..keep = false;
    if (deferSubject) return edit..pending = true;
    try {
      final a = await _infer(rgba).timeout(const Duration(seconds: 3));
      if (a != null && usableSubject(a)) {
        for (int i = 0; i < a.length; i++) {
          final j = i * 4;
          rgba[j] = rgba[j + 1] = rgba[j + 2] = 0;
          rgba[j + 3] = a[i];
        }
        final result = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          rgba,
          320,
          320,
          ui.PixelFormat.rgba8888,
          result.complete,
        );
        final m = await result.future;
        edit.mask = await _bytes(m, ui.ImageByteFormat.png);
        m.dispose();
        edit.keep = false;
      }
    } catch (_) {
      /* Unsupported device or slow model: keep the photo local. */
    }
    return edit;
  } finally {
    image.dispose();
  }
}

class _Preview extends CustomPainter {
  _Preview(
    this.image,
    this.mask,
    this.edit, {
    this.compare = false,
    this.repair = false,
    this.revision = 0,
  });
  final ui.Image image;
  final ui.Image? mask;
  final PhotoEdit edit;
  final bool compare, repair;
  final int revision;
  @override
  void paint(Canvas c, Size size) {
    final side = size.shortestSide;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dst = Alignment.center.inscribe(
      applyBoxFit(BoxFit.contain, src.size, size).destination,
      Offset.zero & size,
    );
    final ink = Paint()..filterQuality = FilterQuality.medium;
    c.save();
    c.clipRect(Offset.zero & size);
    if (compare) {
      c.drawImageRect(image, src, dst, ink);
      c.restore();
      return;
    }
    if (edit.keep && !repair) {
      c.clipRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(side * .085),
        ),
      );
      final cover = applyBoxFit(BoxFit.cover, src.size, size);
      c.drawImageRect(
        image,
        Alignment.center.inscribe(cover.source, src),
        Offset.zero & size,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: side * .06,
            sigmaY: side * .06,
            tileMode: TileMode.clamp,
          ),
      );
      c.drawColor(const Color(0x290b1931), BlendMode.srcOver);
    }
    if (!repair) {
      c.translate(side * (.5 + edit.offset.dx), side * (.5 + edit.offset.dy));
      c.rotate(edit.angle);
      c.scale(edit.scale);
      c.translate(-side / 2, -side / 2);
    }
    if (edit.keep)
      c.clipRRect(
        RRect.fromRectAndRadius(dst, Radius.circular(dst.shortestSide * .054)),
      );
    c.saveLayer(dst, Paint());
    c.drawImageRect(image, src, dst, ink);
    if (!edit.keep) {
      c.saveLayer(dst, Paint()..blendMode = BlendMode.dstIn);
      if (mask != null) {
        c.drawImageRect(
          mask!,
          Rect.fromLTWH(0, 0, mask!.width.toDouble(), mask!.height.toDouble()),
          dst,
          ink,
        );
      } else {
        c.drawRect(dst, Paint());
      }
      for (final stroke in edit.strokes) {
        final pen = Paint()
          ..blendMode = stroke.restore ? BlendMode.srcOver : BlendMode.clear
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            (side * stroke.width * .055).clamp(.25, 4),
          )
          ..strokeCap = StrokeCap.round
          ..strokeWidth = side * stroke.width
          ..strokeJoin = StrokeJoin.round;
        final pts = stroke.points;
        if (pts.length == 1)
          c.drawCircle(pts.first * side, pen.strokeWidth / 2, pen);
        else if (pts.isNotEmpty)
          c.drawPath(
            Path()..addPolygon([for (final p in pts) p * side], false),
            pen..style = PaintingStyle.stroke,
          );
      }
      c.restore();
    }
    c.restore();
    c.restore();
  }

  @override
  bool shouldRepaint(_Preview old) =>
      revision != old.revision ||
      compare != old.compare ||
      repair != old.repair ||
      image != old.image ||
      edit != old.edit;
}

// Standardize the finished pixels before upload. Export straight alpha to
// avoid dark fringes and discard invisible RGB data and source metadata.
Future<Uint8List> _encodePhoto(Uint8List rgba, int side) => Isolate.run(() {
  var visible = false;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] == 0) {
      rgba[i - 3] = rgba[i - 2] = rgba[i - 1] = 0;
    } else if (rgba[i] > 32) {
      visible = true;
    }
  }
  if (!visible) throw const FormatException('empty_photo');
  final image = img.Image.fromBytes(
    width: side,
    height: side,
    bytes: rgba.buffer,
    bytesOffset: rgba.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return img.encodePng(image, level: 4);
});

Future<CommunityBadgeReference> photoProduct(PhotoEdit e) async {
  final image = await _decode(e.source);
  final mask = e.mask == null ? null : await _decode(e.mask!);
  try {
    final painted = await _render(
      math.min(1600, math.max(image.width, image.height)),
      _Preview(image, mask, e).paint,
    );
    try {
      final rgba = await _bytes(painted, ui.ImageByteFormat.rawStraightRgba);
      if (!e.keep && !e.transparent && e.mask == null) {
        var background = false;
        for (int i = 3; i < rgba.length; i += 4) {
          if (rgba[i] < 224) {
            background = true;
            break;
          }
        }
        if (!background || !e.strokes.any((s) => !s.restore)) {
          throw const FormatException('empty_photo');
        }
      }
      final png = await _encodePhoto(rgba, painted.width);
      return (await CommunityBadgeReference.prepare(
        png,
      )).withMedia('hd', png).asPhoto();
    } finally {
      painted.dispose();
    }
  } finally {
    image.dispose();
    mask?.dispose();
  }
}

Future<PhotoEdit?> editBadgePhoto(
  BuildContext context,
  PhotoEdit edit, {
  bool historical = false,
}) => showGlassSheet<PhotoEdit>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 760),
    child: _PhotoSheet(edit.copy(), historical),
  ),
);

class _PhotoSheet extends StatefulWidget {
  const _PhotoSheet(this.edit, this.historical);
  final PhotoEdit edit;
  final bool historical;
  @override
  State<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends State<_PhotoSheet> {
  late final e = widget.edit;
  ui.Image? image, mask;
  bool compare = false, repair = false, restore = false;
  double brush = .064, initialScale = 1, initialAngle = 0;
  Offset initialOffset = Offset.zero, start = Offset.zero;
  final zoom = TransformationController();
  final redo = <_Stroke>[];
  final pointers = <int>{};
  int? drawing;
  bool drawingInProgress = false;
  bool detecting = false;
  void endPointer(PointerEvent d) {
    pointers.remove(d.pointer);
    if (drawing == d.pointer) {
      drawing = null;
      drawingInProgress = false;
    }
  }

  int revision = 0;
  final viewed = GlobalKey();
  String t(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;
  void change(VoidCallback fn) => setState(() {
    fn();
    revision++;
  });
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final i = await _decode(e.source),
        m = e.mask == null ? null : await _decode(e.mask!);
    if (!mounted) {
      i.dispose();
      m?.dispose();
      return;
    }
    setState(() {
      image = i;
      mask = m;
      detecting = e.pending;
      e.pending = false;
    });
    if (detecting) {
      // Never replace a manual edit or an explicitly retained background.
      try {
        final detected = await identifyPhoto(e.source);
        if (!mounted || revision != 0 || detected.mask == null) return;
        final view = await _decode(detected.mask!);
        if (!mounted || revision != 0) {
          view.dispose();
          return;
        }
        change(() {
          mask = view;
          e.mask = detected.mask;
          e.keep = false;
        });
      } on Exception {
        // The already visible framed photo remains usable offline.
      } finally {
        if (mounted) setState(() => detecting = false);
      }
    }
  }

  @override
  void dispose() {
    image?.dispose();
    mask?.dispose();
    zoom.dispose();
    super.dispose();
  }

  void resetView() {
    zoom.value = Matrix4.identity();
    compare = false;
    repair = false;
  }

  Widget preview(double edge) {
    final painter = _Preview(
      image!,
      mask,
      e,
      compare: compare,
      repair: repair,
      revision: revision,
    );
    final painted = CustomPaint(
      key: viewed,
      painter: painter,
      size: Size.square(edge),
    );
    Offset pos(Offset global) =>
        (viewed.currentContext!.findRenderObject()! as RenderBox).globalToLocal(
          global,
        ) /
        edge;
    return Stack(
      alignment: Alignment.bottomRight,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: edge,
            height: edge,
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                colors: [Color(0xff487bc6), Color(0xff14294b)],
              ),
            ),
            child: repair
                ? InteractiveViewer(
                    transformationController: zoom,
                    minScale: 1,
                    maxScale: 4,
                    panEnabled: pointers.length > 1,
                    child: Listener(
                      onPointerUp: endPointer,
                      onPointerCancel: endPointer,
                      onPointerDown: (d) {
                        pointers.add(d.pointer);
                        if (compare) return;
                        if (pointers.length > 1) {
                          change(() {
                            if (drawing != null &&
                                !drawingInProgress &&
                                e.strokes.isNotEmpty)
                              e.strokes.removeLast();
                            drawing = null;
                          });
                          return;
                        }
                        drawing = d.pointer;
                        drawingInProgress = false;
                        change(() {
                          redo.clear();
                          e.strokes.add(
                            _Stroke(
                              restore,
                              brush / zoom.value.getMaxScaleOnAxis(),
                              [pos(d.position)],
                            ),
                          );
                        });
                      },
                      onPointerMove: (d) {
                        if (compare ||
                            e.strokes.isEmpty ||
                            drawing != d.pointer ||
                            pointers.length != 1)
                          return;
                        drawingInProgress = true;
                        change(
                          () => e.strokes.last.points.add(pos(d.position)),
                        );
                      },
                      child: painted,
                    ),
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      initialScale = e.scale;
                      initialAngle = e.angle;
                      initialOffset = e.offset;
                      start = d.localFocalPoint;
                    },
                    onScaleUpdate: (d) {
                      if (compare) return;
                      change(() {
                        e.scale = (initialScale * d.scale).clamp(.4, 2.0);
                        e.angle = (initialAngle + d.rotation).clamp(
                          -math.pi,
                          math.pi,
                        );
                        final p =
                            initialOffset + (d.localFocalPoint - start) / edge;
                        e.offset = Offset(
                          p.dx.clamp(-.5, .5),
                          p.dy.clamp(-.5, .5),
                        );
                      });
                    },
                    child: painted,
                  ),
          ),
        ),
        if (!repair)
          IgnorePointer(
            child: Semantics(
              label: t('佩戴预览', 'Worn preview'),
              child: CircleAvatar(
                radius: edge * .106,
                backgroundColor: const Color(0xff234675),
                child: CustomPaint(
                  size: Size.square(edge * .15),
                  painter: _Preview(image!, mask, e, revision: revision),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget tools() {
    Widget slider(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double> action,
    ) => Row(
      children: [
        Text(label),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: compare ? null : action,
          ),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.center,
          children: [
            ChoiceChip(
              label: Text(t('智能适配', 'Subject')),
              selected: !e.keep,
              onSelected: (_) => change(() {
                resetView();
                e.keep = false;
                if (e.mask == null && !e.transparent) repair = true;
              }),
            ),
            ChoiceChip(
              label: Text(t('保留背景', 'Keep background')),
              selected: e.keep && !(detecting && revision == 0),
              onSelected: (_) => change(() {
                resetView();
                e.keep = true;
              }),
            ),
            TextButton(
              onPressed: () => change(() => compare = !compare),
              child: Text(
                compare ? t('查看效果', 'Preview') : t('对比原图', 'Compare'),
              ),
            ),
          ],
        ),
        if (repair) ...[
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              ChoiceChip(
                label: Text(t('恢复', 'Restore')),
                selected: restore,
                onSelected: (_) => change(() => restore = true),
              ),
              ChoiceChip(
                label: Text(t('擦除', 'Erase')),
                selected: !restore,
                onSelected: (_) => change(() => restore = false),
              ),
              IconButton(
                tooltip: t('撤销', 'Undo'),
                onPressed: e.strokes.isEmpty
                    ? null
                    : () => change(() => redo.add(e.strokes.removeLast())),
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: t('重做', 'Redo'),
                onPressed: redo.isEmpty
                    ? null
                    : () => change(() => e.strokes.add(redo.removeLast())),
                icon: const Icon(Icons.redo),
              ),
            ],
          ),
          slider(
            t('笔刷', 'Brush'),
            brush,
            .005,
            .18,
            (v) => change(() => brush = v),
          ),
          TextButton(
            onPressed: () => change(resetView),
            child: Text(t('返回构图', 'Composition')),
          ),
        ] else ...[
          slider(
            t('大小', 'Scale'),
            e.scale,
            .4,
            2,
            (v) => change(() => e.scale = v),
          ),
          slider(
            t('旋转', 'Rotate'),
            e.angle,
            -math.pi,
            math.pi,
            (v) => change(() => e.angle = v),
          ),
          Wrap(
            children: [
              TextButton.icon(
                onPressed: () => change(() {
                  repair = true;
                  compare = false;
                  e.keep = false;
                }),
                icon: const Icon(Icons.brush_outlined),
                label: Text(t('手动修复', 'Retouch')),
              ),
              TextButton(
                onPressed: () => change(() {
                  e.scale = 1;
                  e.angle = 0;
                  e.offset = Offset.zero;
                }),
                child: Text(t('重置构图', 'Reset')),
              ),
            ],
          ),
        ],
        Text(
          widget.historical
              ? t(
                  '保存后所有持有人同步更新展示，发行记录和 NFT 不变。',
                  'Updates all holders. The original issue and NFT are unchanged.',
                )
              : e.keep
              ? t(
                  '照片仅在本机，发行时会展示背景。',
                  'Local only. Issuing includes the background.',
                )
              : t(
                  '拖动调整位置，仅同步完成后的抠图。',
                  'Drag to move. Only the finished cutout syncs.',
                ),
          style: Theme.of(context).textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .82,
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(t('取消', 'Cancel')),
                ),
                Flexible(
                  child: Text(
                    t('调整照片', 'Adjust photo'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: image == null || detecting && revision == 0
                      ? null
                      : () => Navigator.pop(context, e),
                  child: Text(
                    widget.historical ? t('更新展示', 'Update') : t('完成', 'Done'),
                  ),
                ),
              ],
            ),
            if (detecting && revision == 0)
              LinearProgressIndicator(
                semanticsLabel: t('正在本机识别主体', 'Finding subject locally'),
              ),
            Expanded(
              child: image == null
                  ? const Center(child: CircularProgressIndicator())
                  : LayoutBuilder(
                      builder: (context, b) {
                        final wide = b.maxWidth >= 620;
                        final edge = math.min(
                          b.maxWidth * (wide ? .45 : .86),
                          b.maxHeight * (wide ? .88 : .51),
                        );
                        return SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: wide
                              ? Row(
                                  children: [
                                    preview(edge),
                                    const SizedBox(width: 16),
                                    Expanded(child: tools()),
                                  ],
                                )
                              : Column(
                                  children: [
                                    preview(edge),
                                    const SizedBox(height: 12),
                                    tools(),
                                  ],
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// Cache only inside the app's non-backed-up temporary directory. Drafts on
// other devices receive a job handle, never source pixels or editing history.
Future<Directory> _photoDir(int owner, int draft) async => Directory(
  '${(await getTemporaryDirectory()).path}/badge_studio/$owner/$draft',
);

Future<void> removePhotoCache(int owner, int draft) async {
  try {
    final dir = await _photoDir(owner, draft);
    if (await dir.exists()) await dir.delete(recursive: true);
  } on Exception {
    /* The OS may have evicted this cache already. */
  }
}

Future<void> rememberPhoto(int owner, int draft, String id, PhotoEdit e) async {
  if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) return;
  try {
    final dir = await _photoDir(owner, draft);
    await dir.create(recursive: true);
    final file = File('${dir.path}/$id');
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'input': base64Encode(e.source),
        'mask': e.mask == null ? null : base64Encode(e.mask!),
        'keep': e.keep,
        'alpha': e.transparent,
        'scale': e.scale,
        'angle': e.angle,
        'offset': [e.offset.dx, e.offset.dy],
        'paths': [
          for (final s in e.strokes)
            [
              s.restore,
              s.width,
              for (final p in s.points) [p.dx, p.dy],
            ],
        ],
      }),
    );
    await temp.rename(file.path);
  } on Exception {
    /* The live local preview stays available. */
  }
}

Future<PhotoEdit?> recallPhoto(int owner, int draft, String id) async {
  if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(id)) return null;
  try {
    final path = (await _photoDir(owner, draft)).path;
    final file = File('$path/$id');
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    Offset point(dynamic p) =>
        Offset((p[0] as num).toDouble(), (p[1] as num).toDouble());
    final photo = PhotoEdit(base64Decode(data['input']))
      ..mask = data['mask'] == null ? null : base64Decode(data['mask'])
      ..keep = data['keep']
      ..transparent = data['alpha']
      ..scale = (data['scale'] as num).toDouble()
      ..angle = (data['angle'] as num).toDouble()
      ..offset = point(data['offset']);
    for (final s in data['paths']) {
      photo.strokes.add(
        _Stroke(s[0], (s[1] as num).toDouble(), [
          for (final p in (s as List).skip(2)) point(p),
        ]),
      );
    }
    return photo;
  } catch (_) {
    return null;
  }
}

// A publish on a second device leaves this device offline until its next
// successful draft index. Never delete on a partial or failed fetch.
Future<void> prunePhotoCache(int owner, Set<int> live) async {
  try {
    final root = (await _photoDir(owner, 0)).parent;
    if (!await root.exists()) return;
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory) continue;
      final id = int.tryParse(dir.path.split(Platform.pathSeparator).last);
      if (id == null || live.contains(id)) continue;
      // Allow an in-flight save to finish before a concurrent refresh.
      if (DateTime.now().difference((await dir.stat()).modified) <
          const Duration(minutes: 5))
        continue;
      await removePhotoCache(owner, id);
    }
  } on Exception {
    /* Retry next time the index is refreshed. */
  }
}
