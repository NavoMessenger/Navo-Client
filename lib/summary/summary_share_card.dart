//
//  summary_share_card.dart
//
//  Brand share card for chat summaries + PNG export helpers.
//  Visual language: minimal liquid-glass — soft orbs, frosted panels,
//  high-contrast type (titles never sit on dark brand wash).
//

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../chat/media_save.dart';
import '../components/modern_ui.dart';
import 'summary_result.dart';

/// Visual card used on-screen (preview). Export PNG uses
/// [buildSummarySharePng] in summary_share_render.dart.
class SummaryShareCard extends StatelessWidget {
  const SummaryShareCard({
    super.key,
    required this.result,
    required this.chatTitle,
    required this.rangeLabel,
    required this.brandColor,
    this.compact = true,
    this.todoLabel = '',
  });

  final SummaryResult result;
  final String chatTitle;
  final String rangeLabel;
  final Color brandColor;
  final bool compact;
  final String todoLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Readable ink on glass — never brand-on-brand.
    final primary = isDark ? const Color(0xFFF5F7FA) : const Color(0xFF0F172A);
    final secondary = isDark
        ? const Color(0xFFB8C0D0)
        : const Color(0xFF64748B);
    final glassFillColor = isDark
        ? const Color(0x33FFFFFF)
        : const Color(0xE6FFFFFF);
    final glassBorderColor = isDark
        ? const Color(0x40FFFFFF)
        : const Color(0x66FFFFFF);
    final pad = compact ? 16.0 : 40.0;
    final titleSize = compact ? 20.0 : 36.0;
    final bodySize = compact ? 14.0 : 24.0;
    final radius = compact ? 18.0 : 28.0;

    final title = result.title.trim().isNotEmpty
        ? result.title.trim()
        : AppStrings.t(AppStringKeys.summarySheetTitle);
    final bullets = result.bullets.isNotEmpty
        ? result.bullets
        : (result.raw.trim().isEmpty
              ? const <String>[]
              : result.raw
                    .split(RegExp(r'\r?\n'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .take(5)
                    .toList());

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        children: [
          Positioned.fill(
            child: _LiquidGlassBackdrop(brand: brandColor, isDark: isDark),
          ),
          // Soft top sheen so header type stays crisp.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: compact ? 120 : 220,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: isDark ? 0.10 : 0.55),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Container(
            width: compact ? double.infinity : 1080,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: glassBorderColor, width: 1),
            ),
            child: Padding(
              padding: EdgeInsets.all(pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 8,
                    spacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              compact ? 8 : 14,
                            ),
                            child: Image.asset(
                              NavoLogo.asset,
                              cacheWidth:
                                  ((compact ? 28 : 56) *
                                          MediaQuery.devicePixelRatioOf(
                                            context,
                                          ))
                                      .ceil(),
                              width: compact ? 28 : 56,
                              height: compact ? 28 : 56,
                              fit: BoxFit.cover,
                            ),
                          ),
                          SizedBox(width: compact ? 10 : 16),
                          Text(
                            'Navo',
                            style: TextStyle(
                              fontSize: compact ? 18 : 32,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.6,
                              color: primary,
                            ),
                          ),
                        ],
                      ),
                      if (rangeLabel.isNotEmpty)
                        _GlassChip(
                          compact: compact,
                          brand: brandColor,
                          isDark: isDark,
                          child: Text(
                            rangeLabel,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 11 : 18,
                              color: isDark
                                  ? Color.lerp(brandColor, Colors.white, .52)
                                  : Color.lerp(brandColor, Colors.black, .22),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: compact ? 14 : 28),
                  if (chatTitle.trim().isNotEmpty)
                    Text(
                      chatTitle.trim(),
                      style: TextStyle(
                        fontSize: compact ? 12 : 20,
                        color: secondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  SizedBox(height: compact ? 6 : 12),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: titleSize,
                      fontWeight: FontWeight.w700,
                      color: primary,
                      height: 1.25,
                      letterSpacing: -0.4,
                    ),
                  ),
                  SizedBox(height: compact ? 14 : 28),
                  _FrostPanel(
                    isDark: isDark,
                    fill: glassFillColor,
                    border: glassBorderColor,
                    radius: compact ? 14.0 : 22.0,
                    padding: EdgeInsets.all(compact ? 14 : 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < bullets.length; i++) ...[
                          if (i > 0) SizedBox(height: compact ? 10 : 18),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: compact ? 22 : 36,
                                height: compact ? 22 : 36,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: brandColor,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: brandColor.withValues(alpha: 0.35),
                                      blurRadius: compact ? 8 : 14,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${i + 1}',
                                    style: TextStyle(
                                      fontSize: compact ? 12 : 18,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(width: compact ? 10 : 16),
                              Expanded(
                                child: Text(
                                  bullets[i],
                                  style: TextStyle(
                                    fontSize: bodySize,
                                    height: 1.4,
                                    color: primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (result.hasTodo) ...[
                          SizedBox(height: compact ? 14 : 24),
                          Container(
                            width: double.infinity,
                            padding: EdgeInsets.all(compact ? 10 : 18),
                            decoration: BoxDecoration(
                              color: brandColor.withValues(
                                alpha: isDark ? 0.22 : 0.12,
                              ),
                              borderRadius: BorderRadius.circular(
                                compact ? 10 : 14,
                              ),
                              border: Border.all(
                                color: brandColor.withValues(alpha: 0.22),
                              ),
                            ),
                            child: Text(
                              '${todoLabel.isEmpty ? 'Todo' : todoLabel}: ${result.todo}',
                              style: TextStyle(
                                fontSize: bodySize,
                                fontWeight: FontWeight.w600,
                                color: brandColor,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(height: compact ? 14 : 28),
                  Text(
                    AppStrings.t(AppStringKeys.summaryShareFooter),
                    style: TextStyle(
                      fontSize: compact ? 11 : 18,
                      color: secondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiquidGlassBackdrop extends StatelessWidget {
  const _LiquidGlassBackdrop({required this.brand, required this.isDark});

  final Color brand;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final baseTop = isDark ? const Color(0xFF1A2233) : const Color(0xFFF3F7FC);
    final baseBottom = isDark
        ? const Color(0xFF0E141F)
        : const Color(0xFFE8EEF7);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [baseTop, baseBottom],
        ),
      ),
      child: CustomPaint(
        painter: _LiquidOrbPainter(brand: brand, isDark: isDark),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _LiquidOrbPainter extends CustomPainter {
  _LiquidOrbPainter({required this.brand, required this.isDark});

  final Color brand;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    void orb(Offset c, double r, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: c, radius: r));
      canvas.drawCircle(c, r, paint);
    }

    final brandSoft = brand.withValues(alpha: isDark ? 0.38 : 0.22);
    final mist = (isDark ? const Color(0xFF7DD3FC) : const Color(0xFFBFDBFE))
        .withValues(alpha: isDark ? 0.18 : 0.45);
    final glow = Colors.white.withValues(alpha: isDark ? 0.08 : 0.55);

    orb(Offset(size.width * 0.88, size.height * 0.12), size.width * 0.42, mist);
    orb(
      Offset(size.width * 0.12, size.height * 0.78),
      size.width * 0.48,
      brandSoft,
    );
    orb(Offset(size.width * 0.72, size.height * 0.72), size.width * 0.36, glow);
    orb(Offset(size.width * 0.35, size.height * 0.08), size.width * 0.28, glow);
  }

  @override
  bool shouldRepaint(covariant _LiquidOrbPainter oldDelegate) =>
      oldDelegate.brand != brand || oldDelegate.isDark != isDark;
}

class _FrostPanel extends StatelessWidget {
  const _FrostPanel({
    required this.isDark,
    required this.fill,
    required this.border,
    required this.radius,
    required this.padding,
    required this.child,
  });

  final bool isDark;
  final Color fill;
  final Color border;
  final double radius;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border),
        color: Color.alphaBlend(fill, isDark ? Colors.black : Colors.white),
      ),
      child: child,
    );
  }
}

class _GlassChip extends StatelessWidget {
  const _GlassChip({
    required this.compact,
    required this.brand,
    required this.isDark,
    required this.child,
  });

  final bool compact;
  final Color brand;
  final bool isDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 16,
        vertical: compact ? 4 : 8,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: brand.withValues(alpha: isDark ? 0.35 : 0.28),
        ),
        color: isDark ? const Color(0xFF242424) : Colors.white,
      ),
      child: child,
    );
  }
}

String _safePngFileName(String? suggestedName) {
  var stem = (suggestedName ?? '').trim();
  if (stem.toLowerCase().endsWith('.png')) {
    stem = stem.substring(0, stem.length - 4);
  }
  stem = stem
      .replaceAll(RegExp(r'[\\/:*?"<>|\n\r]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (stem.length > 80) stem = stem.substring(0, 80).trim();
  if (stem.isEmpty) stem = 'navo-summary';
  return '$stem.png';
}

/// Writes PNG bytes to a temp file and returns the path (caller deletes).
Future<String?> writeSummaryPngTemp(
  Uint8List bytes, {
  String? suggestedName,
}) async {
  if (bytes.isEmpty) return null;
  final safeName = _safePngFileName(suggestedName);
  final tmpDir = await getTemporaryDirectory();
  final tmpName =
      'navo-summary-${DateTime.now().millisecondsSinceEpoch}-$safeName';
  final tmp = File('${tmpDir.path}${Platform.pathSeparator}$tmpName');
  await tmp.writeAsBytes(bytes, flush: true);
  return tmp.path;
}

Future<String?> saveSummaryPng(Uint8List bytes, {String? suggestedName}) async {
  if (bytes.isEmpty) return 'encode_failed';
  final safeName = _safePngFileName(suggestedName);

  // Always materialize a .png file first. Gal.putImageBytes uses Apache
  // Imaging to guess format and can reject Flutter PNG bytes on Android;
  // putImage uses the file extension and matches chat media save.
  final tmpDir = await getTemporaryDirectory();
  final tmpName = 'navo-summary-${DateTime.now().millisecondsSinceEpoch}.png';
  final tmp = File('${tmpDir.path}${Platform.pathSeparator}$tmpName');
  await tmp.writeAsBytes(bytes, flush: true);

  if (Platform.isAndroid || Platform.isIOS) {
    try {
      final policy = gallerySavePolicy(
        isIOS: Platform.isIOS,
        isAndroid: Platform.isAndroid,
      );
      final hasAccess = await Gal.hasAccess(toAlbum: policy.toAlbum);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: policy.toAlbum);
        if (!granted) return 'permission_denied';
      }
      if (policy.album == null) {
        await Gal.putImage(tmp.path);
      } else {
        await Gal.putImage(tmp.path, album: policy.album);
      }
      return null;
    } on GalException catch (e) {
      debugPrint('Gal save failed: ${e.type} ${e.type.message}');
      return gallerySaveErrorCode(e.type);
    } catch (e) {
      debugPrint('Gal save failed: $e');
      return e.toString();
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  try {
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save Image',
      fileName: safeName,
      type: FileType.custom,
      allowedExtensions: const ['png'],
    );
    if (savePath == null || savePath.isEmpty) return 'cancelled';
    final partial = File('$savePath.navo-part');
    final backup = File('$savePath.navo-backup');
    if (await partial.exists()) await partial.delete();
    if (await backup.exists()) await backup.delete();
    await tmp.copy(partial.path);
    final destination = File(savePath);
    if (await destination.exists()) await destination.rename(backup.path);
    try {
      await partial.rename(destination.path);
      if (await backup.exists()) await backup.delete();
    } catch (_) {
      if (!await destination.exists() && await backup.exists()) {
        await backup.rename(destination.path);
      }
      rethrow;
    }
    return null;
  } catch (e) {
    return e.toString();
  } finally {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
  }
}

/// Writes a temp PNG and opens the system share sheet.
///
/// Returns `null` on success (or when the platform cannot report a result),
/// `'cancelled'` when the user dismisses the sheet, `'unavailable'` when the
/// platform has no share UI (caller should fall back to [saveSummaryPng]),
/// or an error string.
Future<String?> shareSummaryPng(
  Uint8List bytes, {
  String? suggestedName,
}) async {
  if (bytes.isEmpty) return 'encode_failed';
  final safeName = _safePngFileName(suggestedName);

  final tmpDir = await getTemporaryDirectory();
  final tmpName =
      'navo-summary-share-${DateTime.now().millisecondsSinceEpoch}.png';
  final tmp = File('${tmpDir.path}${Platform.pathSeparator}$tmpName');
  await tmp.writeAsBytes(bytes, flush: true);

  try {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(tmp.path, mimeType: 'image/png', name: safeName)],
        fileNameOverrides: [safeName],
      ),
    );
    switch (result.status) {
      case ShareResultStatus.success:
        _scheduleTempDelete(tmp);
        return null;
      case ShareResultStatus.dismissed:
        _scheduleTempDelete(tmp);
        return 'cancelled';
      case ShareResultStatus.unavailable:
        // Linux / some Windows builds have no share UI; force save fallback.
        // On Android / iOS / macOS, unavailable usually means "result unknown"
        // after the sheet was shown — treat as success.
        if (Platform.isLinux || Platform.isWindows) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {}
          return 'unavailable';
        }
        _scheduleTempDelete(tmp);
        return null;
    }
  } catch (e, st) {
    debugPrint('summary share sheet failed: $e\n$st');
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    return e.toString();
  }
}

void _scheduleTempDelete(File tmp) {
  // Share sheet may still be reading the file after the Future completes.
  unawaited(
    Future<void>.delayed(const Duration(seconds: 60), () async {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }),
  );
}
