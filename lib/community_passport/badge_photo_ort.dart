// Small binding to the ONNX Runtime C ABI already shipped for offline speech.
// The indices below are offsetof(OrtApi, name)/sizeof(void*) in the append-only
// v12 C API, not implementation addresses. Only called off the UI isolate.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

typedef _P = Pointer<Void>;
typedef _Out = Pointer<_P>;
typedef _Release = Void Function(_P);

Uint8List? localSubjectMask(
  Uint8List model,
  Uint8List pixels, {
  String? library,
}) {
  if (pixels.length != 320 * 320 * 4 || model.isEmpty) return null;
  final lib = DynamicLibrary.open(
    library ??
        (Platform.isWindows
            ? 'onnxruntime.dll'
            : Platform.isMacOS
            ? 'libonnxruntime.1.17.1.dylib'
            : 'libonnxruntime.so'),
  );
  final base = lib.lookupFunction<_Out Function(), _Out Function()>(
    'OrtGetApiBase',
  )();
  final api = base.value
      .cast<NativeFunction<_Out Function(Uint32)>>()
      .asFunction<_Out Function(int)>()(12);
  if (api == nullptr) return null;
  final arena = Arena(), cleanup = <void Function()>[];
  void release(int slot, _P ref) => api[slot]
      .cast<NativeFunction<_Release>>()
      .asFunction<void Function(_P)>()(ref);
  void check(_P status) {
    if (status != nullptr) {
      release(93, status);
      throw const FormatException('local_photo_unavailable');
    }
  }

  _P allocate(int slot, _P Function(_Out) create) {
    final out = arena<_P>();
    check(create(out));
    final value = out.value;
    if (value == nullptr) throw const FormatException('photo_model');
    cleanup.add(() => release(slot, value));
    return value;
  }

  _P text(String value) => value.toNativeUtf8(allocator: arena).cast();
  try {
    final env = allocate(
      92,
      (o) => api[3]
          .cast<NativeFunction<_P Function(Int32, _P, _Out)>>()
          .asFunction<_P Function(int, _P, _Out)>()(3, text('photo'), o),
    );
    final opts = allocate(
      100,
      (o) => api[10]
          .cast<NativeFunction<_P Function(_Out)>>()
          .asFunction<_P Function(_Out)>()(o),
    );
    check(
      api[24]
          .cast<NativeFunction<_P Function(_P, Int32)>>()
          .asFunction<_P Function(_P, int)>()(opts, 2),
    );
    final bytes = arena<Uint8>(model.length)
      ..asTypedList(model.length).setAll(0, model);
    final session = allocate(
      95,
      (o) =>
          api[8]
              .cast<NativeFunction<_P Function(_P, _P, Size, _P, _Out)>>()
              .asFunction<_P Function(_P, _P, int, _P, _Out)>()(
            env,
            bytes.cast(),
            model.length,
            opts,
            o,
          ),
    );
    final info = allocate(
      94,
      (o) => api[69]
          .cast<NativeFunction<_P Function(Int32, Int32, _Out)>>()
          .asFunction<_P Function(int, int, _Out)>()(1, 0, o),
    );
    const n = 320 * 320;
    final input = arena<Float>(3 * n);
    for (int i = 0; i < n; i++) {
      input[i] = (pixels[i * 4] / 255 - .485) / .229;
      input[n + i] = (pixels[i * 4 + 1] / 255 - .456) / .224;
      input[2 * n + i] = (pixels[i * 4 + 2] / 255 - .406) / .225;
    }
    final shape = arena<Int64>(4)..asTypedList(4).setAll(0, [1, 3, 320, 320]);
    final tensor = allocate(
      96,
      (o) => api[49]
          .cast<
            NativeFunction<
              _P Function(_P, _P, Size, Pointer<Int64>, Size, Int32, _Out)
            >
          >()
          .asFunction<
            _P Function(_P, _P, int, Pointer<Int64>, int, int, _Out)
          >()(info, input.cast(), 12 * n, shape, 4, 1, o),
    );
    final inName = arena<_P>()..value = text('input.1');
    final outName = arena<_P>()..value = text('1959');
    final tensors = arena<_P>()..value = tensor;
    final result = allocate(
      96,
      (o) => api[9]
          .cast<
            NativeFunction<
              _P Function(_P, _P, _Out, _Out, Size, _Out, Size, _Out)
            >
          >()
          .asFunction<
            _P Function(_P, _P, _Out, _Out, int, _Out, int, _Out)
          >()(session, nullptr, inName, tensors, 1, outName, 1, o),
    );
    final data = arena<_P>();
    check(
      api[51]
          .cast<NativeFunction<_P Function(_P, _Out)>>()
          .asFunction<_P Function(_P, _Out)>()(result, data),
    );
    final segment = data.value.cast<Float>().asTypedList(n);
    final alpha = Uint8List(n);
    for (int i = 0; i < n; i++) {
      alpha[i] = ((segment[i] - .1) * 255 / .8).round().clamp(0, 255);
    }
    return alpha;
  } finally {
    for (final release in cleanup.reversed) {
      release();
    }
    arena.releaseAll();
  }
}
