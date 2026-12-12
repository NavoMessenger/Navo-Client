import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

const _configuredPath = String.fromEnvironment('NAVO_ANIMATION_STRESS_PATH');
const _configuredSources = int.fromEnvironment(
  'NAVO_ANIMATION_STRESS_SOURCES',
  defaultValue: 100,
);
const _uniquePhysicalPaths = bool.fromEnvironment(
  'NAVO_ANIMATION_STRESS_UNIQUE_PATHS',
);
const _maximumThreadPeak = int.fromEnvironment(
  'NAVO_ANIMATION_STRESS_THREAD_PEAK',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  fvp.registerWith(
    options: {
      'video.decoders': const ['FFmpeg:threads=1', 'dav1d:threads=1'],
      'maxWidth': 720,
      'maxHeight': 720,
      'fitMaxSize': true,
    },
  );
  final inputs = [
    Platform.environment['NAVO_ANIMATION_STRESS_PATH'] ?? _configuredPath,
    ...?Platform.environment['NAVO_ANIMATION_STRESS_EXTRA_PATHS']
        ?.split('\n')
        .where((path) => path.isNotEmpty),
  ];
  final resolved = [
    for (var index = 0; index < inputs.length; index++)
      await _resolveStressPath(inputs[index], index),
  ];
  final path = resolved.first;
  final paths = await _prepareStressPaths(resolved);
  final probe = await fvp.probeMediaMetadata(path);
  debugPrint('ANIMATION_STRESS_PROBE path=$path result=$probe');
  runApp(_StressApp(paths: paths));
}

Future<List<String>> _prepareStressPaths(List<String> paths) async {
  if (!_uniquePhysicalPaths) {
    return List.generate(
      _configuredSources,
      (index) => paths[index % paths.length],
    );
  }
  final directory = Directory(
    '${Directory.systemTemp.path}/navo-animation-unique-sources',
  );
  await directory.create(recursive: true);
  final inputs = [for (final path in paths) await File(path).readAsBytes()];
  return [
    for (var index = 0; index < _configuredSources; index++)
      (await File(
        '${directory.path}/source-$index.media',
      ).writeAsBytes(inputs[index % inputs.length])).path,
  ];
}

Future<String> _resolveStressPath(String configuredPath, int index) async {
  if (configuredPath.startsWith('asset:')) {
    final asset = configuredPath.substring('asset:'.length);
    final data = await rootBundle.load(asset);
    final file = File(
      '${Directory.systemTemp.path}/navo-animation-stress-media-$index',
    );
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }
  return configuredPath.isEmpty
      ? '${Directory.current.path}/.tdlib-build/ntgcalls-src/.github/images/light.gif'
      : configuredPath;
}

class _StressApp extends StatelessWidget {
  const _StressApp({required this.paths});

  final List<String> paths;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      appBar: AppBar(title: const Text('Shared animation fixed-pool stress')),
      body: _StressGrid(paths: paths),
    ),
  );
}

class _StressGrid extends StatefulWidget {
  const _StressGrid({required this.paths});

  final List<String> paths;

  @override
  State<_StressGrid> createState() => _StressGridState();
}

class _StressGridState extends State<_StressGrid> {
  String _lastSnapshot = '';
  int _visibleSources = math.min(10, _configuredSources);
  int? _tenSourceThreads;
  int? _allSourceThreads;
  int? _tenSourcePeak;
  int? _allSourcePeak;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _runAcceptancePhases();
  }

  Future<({int? median, int? peak})> _threadSamples(Duration duration) async {
    final samples = <int>[];
    final elapsed = Stopwatch()..start();
    while (mounted && elapsed.elapsed < duration) {
      final value = await fvp.debugProcessThreadCount();
      if (value != null) samples.add(value);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (samples.isEmpty) return (median: null, peak: null);
    samples.sort();
    return (median: samples[samples.length ~/ 2], peak: samples.last);
  }

  Future<void> _runAcceptancePhases() async {
    // Let the fixed pool initialize and switch among the first ten sources so
    // its renderer, codec and deletion-worker threads are included in both
    // measurements.
    await Future<void>.delayed(const Duration(seconds: 5));
    if (!mounted) return;
    final warm = await _threadSamples(const Duration(seconds: 2));
    _tenSourceThreads = warm.median;
    _tenSourcePeak = warm.peak;
    if (!mounted) return;
    setState(() {
      _visibleSources = _configuredSources;
      _expanded = true;
    });
    final dense = await _threadSamples(const Duration(seconds: 9));
    _allSourceThreads = dense.median;
    _allSourcePeak = dense.peak;
    if (!mounted) return;
    final snapshot = SharedVideoAnimationRepository.shared.debugSnapshot;
    final threadDelta = _tenSourceThreads == null || _allSourceThreads == null
        ? null
        : _allSourceThreads! - _tenSourceThreads!;
    final fixedPool =
        snapshot['workers'] ==
            AnimationResourceGovernor.shared.targetWorkerCount &&
        snapshot['decoderContexts']! <= snapshot['workers']! &&
        snapshot['codecThreadLimit']! <= snapshot['workers']! &&
        snapshot['inFlight']! <= snapshot['workers']! &&
        snapshot['textures'] == _configuredSources &&
        snapshot['frameBuffers'] == _configuredSources &&
        snapshot['failures'] == 0 &&
        snapshot['staleCallbacks'] == 0 &&
        snapshot['frameAdvances']! > 0;
    // Native/runtime service threads can move between samples. Use the
    // measured peak for a machine-specific ceiling in native regression runs.
    final warmPeak = _tenSourcePeak;
    final densePeak = _allSourcePeak;
    final passed =
        fixedPool &&
        (_maximumThreadPeak <= 0 ||
            (warmPeak != null &&
                densePeak != null &&
                math.max(warmPeak, densePeak) <= _maximumThreadPeak));
    debugPrint(
      'ANIMATION_THREAD_ACCEPTANCE passed=$passed '
      'sources=$_configuredSources tenThreads=$_tenSourceThreads '
      'allThreads=$_allSourceThreads delta=$threadDelta '
      'warmPeak=$_tenSourcePeak densePeak=$_allSourcePeak '
      'peakLimit=$_maximumThreadPeak snapshot=$snapshot',
    );
    setState(() {});
  }

  Future<void> _refresh() async {
    while (mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (mounted) {
        final snapshot = SharedVideoAnimationRepository.shared.debugSnapshot
            .toString();
        if (snapshot != _lastSnapshot) {
          _lastSnapshot = snapshot;
          debugPrint('ANIMATION_STRESS $snapshot');
        }
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = SharedVideoAnimationRepository.shared.debugSnapshot;
    final threadDelta = _tenSourceThreads == null || _allSourceThreads == null
        ? null
        : _allSourceThreads! - _tenSourceThreads!;
    return Column(
      children: [
        SelectableText(
          'phase=${_expanded ? '$_visibleSources sources' : '10-source warmup'} '
          'threads10=$_tenSourceThreads threadsAll=$_allSourceThreads '
          'delta=$threadDelta warmPeak=$_tenSourcePeak densePeak=$_allSourcePeak\n'
          '$snapshot',
        ),
        Expanded(
          child: SingleChildScrollView(
            child: Wrap(
              children: [
                for (var index = 0; index < _visibleSources; index++)
                  SizedBox.square(
                    dimension: 64,
                    child: _StressTile(index: index, path: widget.paths[index]),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StressTile extends StatefulWidget {
  const _StressTile({required this.index, required this.path});

  final int index;
  final String path;

  @override
  State<_StressTile> createState() => _StressTileState();
}

class _StressTileState extends State<_StressTile> {
  SharedVideoAnimationLease? _lease;

  @override
  void initState() {
    super.initState();
    _acquire();
  }

  Future<void> _acquire() async {
    final lease = await SharedVideoAnimationRepository.shared.acquire(
      key: SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: widget.index + 1,
        format: SharedAnimationFormat.gif,
        physicalSizeBucket: 64,
        mode: SharedAnimationMode.loop,
      ),
      path: widget.path,
      owner: MediaSessionOwner.decorative,
    );
    if (!mounted) {
      lease?.release();
      return;
    }
    _lease = lease;
    lease
      ?..addListener(_changed)
      ..updateVisibility(
        visible: true,
        normalizedDistanceToCenter: (widget.index % 10) / 9,
      );
    setState(() {});
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lease?.removeListener(_changed);
    _lease?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _lease?.image;
    return ColoredBox(
      color: Colors.black12,
      child: image == null
          ? const Center(child: SizedBox.square(dimension: 8))
          : RawImage(image: image, fit: BoxFit.contain),
    );
  }
}
