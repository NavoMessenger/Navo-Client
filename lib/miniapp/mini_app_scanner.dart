import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:zxing2/qrcode.dart' as zx;

import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';

String? decodeMiniAppQr((int, int, int, Uint8List) frame) {
  final (width, height, stride, bytes) = frame;
  if (stride < width * 4 || bytes.length < height * stride) return null;
  final pixels = Int32List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final offset = y * stride + x * 4;
      pixels[y * width + x] =
          bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);
    }
  }
  try {
    final source = zx.RGBLuminanceSource(width, height, pixels);
    return zx.QRCodeReader()
        .decode(zx.BinaryBitmap(zx.HybridBinarizer(source)))
        .text;
  } on Exception {
    return null;
  }
}

class MiniAppScanner extends StatefulWidget {
  const MiniAppScanner({super.key, required this.prompt, required this.onCode});
  final String prompt;
  final ValueChanged<String> onCode;
  @override
  State<MiniAppScanner> createState() => _MiniAppScannerState();
}

class _MiniAppScannerState extends State<MiniAppScanner> {
  CameraController? _camera;
  String? _last;
  DateTime? _next;
  bool _busy = false, _failed = false;
  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) unawaited(_windows());
  }

  void _code(String? text) {
    if (!mounted ||
        text == null ||
        text.isEmpty ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (_last == text && DateTime.now().isBefore(_next!)) return;
    _last = text;
    _next = DateTime.now().add(const Duration(seconds: 2));
    widget.onCode(text);
  }

  Future<void> _windows() async {
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      final camera = _camera = CameraController(
        cameras.first,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await camera.initialize();
      if (!mounted) return;
      setState(() {});
      await camera.startImageStream((frame) async {
        if (!mounted || _busy || frame.planes.isEmpty) return;
        _busy = true;
        final plane = frame.planes.first;
        try {
          _code(
            await compute(decodeMiniAppQr, (
              frame.width,
              frame.height,
              plane.bytesPerRow,
              plane.bytes,
            )),
          );
          await Future<void>.delayed(const Duration(milliseconds: 180));
        } catch (_) {
          _fail();
        } finally {
          _busy = false;
        }
      });
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!mounted || _failed) return;
    _failed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    unawaited(_camera?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      appBar: NavoGlassAppBar(
        leading: const CloseButton(),
        title: Text(AppStrings.t(AppStringKeys.miniAppScan)),
      ),
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            if (widget.prompt.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  widget.prompt,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            Expanded(
              child: Platform.isWindows
                  ? Center(
                      child: camera != null && camera.value.isInitialized
                          ? CameraPreview(camera)
                          : const CircularProgressIndicator(),
                    )
                  : MobileScanner(
                      onDetect: (capture) {
                        for (final code in capture.barcodes) {
                          if (code.format == BarcodeFormat.qrCode &&
                              code.rawValue != null) {
                            _code(code.rawValue);
                            break;
                          }
                        }
                      },
                      errorBuilder: (_, error) {
                        _fail();
                        return const SizedBox.shrink();
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
