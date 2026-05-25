




import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final cameras = await availableCameras();

  runApp(MyApp(cameras: cameras));
}

class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    required this.cameras,
  });

  final List<CameraDescription> cameras;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hand Gesture Detection',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blue,
      ),
      home: HandGestureScreen(cameras: cameras),
    );
  }
}

// =====================================================
// MODEL
// =====================================================

class HandLandmark {
  const HandLandmark({
    required this.x,
    required this.y,
    required this.z,
  });

  final double x;
  final double y;
  final double z;

  factory HandLandmark.fromMap(Map<dynamic, dynamic> map) {
    return HandLandmark(
      x: (map['x'] as num?)?.toDouble() ?? 0,
      y: (map['y'] as num?)?.toDouble() ?? 0,
      z: (map['z'] as num?)?.toDouble() ?? 0,
    );
  }
}

class HandDetectionResult {
  const HandDetectionResult({
    required this.imageWidth,
    required this.imageHeight,
    required this.hands,
  });

  final int imageWidth;
  final int imageHeight;
  final List<DetectedHand> hands;

  factory HandDetectionResult.empty() {
    return const HandDetectionResult(
      imageWidth: 0,
      imageHeight: 0,
      hands: [],
    );
  }

  factory HandDetectionResult.fromMap(Map<dynamic, dynamic> map) {
    final rawHands = map['hands'];

    return HandDetectionResult(
      imageWidth: (map['imageWidth'] as num?)?.toInt() ?? 0,
      imageHeight: (map['imageHeight'] as num?)?.toInt() ?? 0,
      hands: rawHands is List
          ? rawHands
          .whereType<Map<dynamic, dynamic>>()
          .map(DetectedHand.fromMap)
          .toList()
          : [],
    );
  }
}

class DetectedHand {
  const DetectedHand({
    required this.handedness,
    required this.score,
    required this.landmarks,
  });

  final String handedness;
  final double score;
  final List<HandLandmark> landmarks;

  factory DetectedHand.fromMap(Map<dynamic, dynamic> map) {
    final rawLandmarks = map['landmarks'];

    return DetectedHand(
      handedness: map['handedness']?.toString() ?? 'Unknown',
      score: (map['score'] as num?)?.toDouble() ?? 0,
      landmarks: rawLandmarks is List
          ? rawLandmarks
          .whereType<Map<dynamic, dynamic>>()
          .map(HandLandmark.fromMap)
          .toList()
          : [],
    );
  }
}

// =====================================================
// METHOD CHANNEL SERVICE
// =====================================================

class HandDetectorChannel {
  static const MethodChannel _channel = MethodChannel(
    'custom.hand.detector/channel',
  );

  static Future<HandDetectionResult> detect({
    required CameraImage image,
    required int rotationDegrees,
  }) async {
    if (image.planes.length < 3) {
      return HandDetectionResult.empty();
    }

    final Plane yPlane = image.planes[0];
    final Plane uPlane = image.planes[1];
    final Plane vPlane = image.planes[2];

    final Map<String, dynamic> args = {
      'width': image.width,
      'height': image.height,

      'y': Uint8List.fromList(yPlane.bytes),
      'u': Uint8List.fromList(uPlane.bytes),
      'v': Uint8List.fromList(vPlane.bytes),

      'yRowStride': yPlane.bytesPerRow,
      'uvRowStride': uPlane.bytesPerRow,
      'uvPixelStride': uPlane.bytesPerPixel ?? 1,

      'rotationDegrees': rotationDegrees,
    };

    final Map<dynamic, dynamic>? response =
    await _channel.invokeMapMethod<dynamic, dynamic>('detect', args);

    if (response == null) {
      return HandDetectionResult.empty();
    }

    return HandDetectionResult.fromMap(response);
  }
}

// =====================================================
// GESTURE CLASSIFIER
// =====================================================

class GestureClassifier {
  static String classify(
      List<HandLandmark> lm, {
        required String handedness,
      }) {
    if (lm.length < 21) return 'No hand';

    final bool indexOpen = _isFingerOpen(lm, tip: 8, pip: 6);
    final bool middleOpen = _isFingerOpen(lm, tip: 12, pip: 10);
    final bool ringOpen = _isFingerOpen(lm, tip: 16, pip: 14);
    final bool pinkyOpen = _isFingerOpen(lm, tip: 20, pip: 18);
    final bool thumbOpen = _isThumbOpen(lm);

    final int openCount = [
      thumbOpen,
      indexOpen,
      middleOpen,
      ringOpen,
      pinkyOpen,
    ].where((e) => e).length;

    final bool fourFingersClosed =
        !indexOpen && !middleOpen && !ringOpen && !pinkyOpen;

    if (openCount >= 4) {
      return 'Open Palm';
    }

    if (openCount == 0) {
      return 'Fist';
    }

    if (indexOpen && !middleOpen && !ringOpen && !pinkyOpen && !thumbOpen) {
      return 'One Finger';
    }

    if (indexOpen && middleOpen && !ringOpen && !pinkyOpen) {
      return 'Two Fingers';
    }

    if (thumbOpen && fourFingersClosed && lm[4].y < lm[3].y) {
      return 'Thumb Up';
    }

    return 'Unknown Gesture';
  }

  static bool _isFingerOpen(
      List<HandLandmark> lm, {
        required int tip,
        required int pip,
      }) {
    return lm[tip].y < lm[pip].y;
  }

  static bool _isThumbOpen(List<HandLandmark> lm) {
    final double wristToThumbTip = _distance(lm[0], lm[4]);
    final double wristToThumbIp = _distance(lm[0], lm[3]);

    final double horizontalGap = (lm[4].x - lm[2].x).abs();

    return wristToThumbTip > wristToThumbIp && horizontalGap > 0.04;
  }

  static double _distance(HandLandmark a, HandLandmark b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;

    return sqrt(dx * dx + dy * dy + dz * dz);
  }
}

// =====================================================
// LANDMARK PAINTER
// =====================================================

class LandmarkPainter extends CustomPainter {
  LandmarkPainter({
    required this.landmarks,
  });

  final List<HandLandmark> landmarks;

  static const List<List<int>> _connections = [
    [0, 1],
    [1, 2],
    [2, 3],
    [3, 4],

    [0, 5],
    [5, 6],
    [6, 7],
    [7, 8],

    [5, 9],
    [9, 10],
    [10, 11],
    [11, 12],

    [9, 13],
    [13, 14],
    [14, 15],
    [15, 16],

    [13, 17],
    [17, 18],
    [18, 19],
    [19, 20],

    [0, 17],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (landmarks.length < 21) return;

    final linePaint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    final pointPaint = Paint()
      ..color = Colors.redAccent
      ..style = PaintingStyle.fill;

    Offset point(int index) {
      final lm = landmarks[index];

      return Offset(
        lm.x * size.width,
        lm.y * size.height,
      );
    }

    for (final connection in _connections) {
      canvas.drawLine(
        point(connection[0]),
        point(connection[1]),
        linePaint,
      );
    }

    for (int i = 0; i < landmarks.length; i++) {
      canvas.drawCircle(point(i), 5, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant LandmarkPainter oldDelegate) {
    return oldDelegate.landmarks != landmarks;
  }
}

// =====================================================
// MAIN SCREEN
// =====================================================

class HandGestureScreen extends StatefulWidget {
  const HandGestureScreen({
    super.key,
    required this.cameras,
  });

  final List<CameraDescription> cameras;

  @override
  State<HandGestureScreen> createState() => _HandGestureScreenState();
}

class _HandGestureScreenState extends State<HandGestureScreen> {
  CameraController? _cameraController;
  CameraDescription? _selectedCamera;

  bool _isInitializing = true;
  bool _isProcessing = false;
  bool _isDisposed = false;

  DateTime _lastProcessedAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _gestureText = 'Starting camera...';
  String _handedness = '';
  double _score = 0;

  List<HandLandmark> _landmarks = [];

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      if (widget.cameras.isEmpty) {
        setState(() {
          _gestureText = 'No camera found';
          _isInitializing = false;
        });
        return;
      }

      _selectedCamera = widget.cameras.firstWhere(
            (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => widget.cameras.first,
      );

      final controller = CameraController(
        _selectedCamera!,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      _cameraController = controller;

      await controller.initialize();

      if (!mounted || _isDisposed) return;

      await controller.startImageStream(_onCameraImage);

      if (!mounted || _isDisposed) return;

      setState(() {
        _isInitializing = false;
        _gestureText = 'Show your hand';
      });
    } catch (e, st) {
      debugPrint('CAMERA INIT ERROR => $e');
      debugPrint('STACK => $st');

      if (!mounted) return;

      setState(() {
        _isInitializing = false;
        _gestureText = 'Camera init failed';
      });
    }
  }

  Future<void> _onCameraImage(CameraImage image) async {
    if (_isDisposed || _isProcessing || _selectedCamera == null) return;

    final now = DateTime.now();

    // ANR safe: every frame process korbo na.
    if (now.difference(_lastProcessedAt).inMilliseconds < 180) {
      return;
    }

    _lastProcessedAt = now;
    _isProcessing = true;

    try {
      final result = await HandDetectorChannel.detect(
        image: image,
        rotationDegrees: _selectedCamera!.sensorOrientation,
      ).timeout(const Duration(seconds: 2));

      if (!mounted || _isDisposed) return;

      if (result.hands.isEmpty) {
        setState(() {
          _gestureText = 'No hand';
          _handedness = '';
          _score = 0;
          _landmarks = [];
        });
        return;
      }

      final hand = result.hands.first;

      final gesture = GestureClassifier.classify(
        hand.landmarks,
        handedness: hand.handedness,
      );

      setState(() {
        _gestureText = gesture;
        _handedness = hand.handedness;
        _score = hand.score;
        _landmarks = hand.landmarks;
      });
    } catch (e, st) {
      debugPrint('DETECTION ERROR => $e');
      debugPrint('STACK => $st');
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _switchCamera() async {
    if (widget.cameras.length < 2) return;

    final current = _selectedCamera;
    if (current == null) return;

    final CameraDescription nextCamera = widget.cameras.firstWhere(
          (camera) => camera.lensDirection != current.lensDirection,
      orElse: () => widget.cameras.first,
    );

    await _stopCamera();

    if (!mounted) return;

    setState(() {
      _isInitializing = true;
      _gestureText = 'Switching camera...';
      _landmarks = [];
    });

    _selectedCamera = nextCamera;

    final controller = CameraController(
      _selectedCamera!,
      ResolutionPreset.low,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );

    _cameraController = controller;

    try {
      await controller.initialize();

      if (!mounted || _isDisposed) return;

      await controller.startImageStream(_onCameraImage);

      if (!mounted || _isDisposed) return;

      setState(() {
        _isInitializing = false;
        _gestureText = 'Show your hand';
      });
    } catch (e, st) {
      debugPrint('SWITCH CAMERA ERROR => $e');
      debugPrint('STACK => $st');

      if (!mounted) return;

      setState(() {
        _isInitializing = false;
        _gestureText = 'Camera switch failed';
      });
    }
  }

  Future<void> _stopCamera() async {
    final controller = _cameraController;

    if (controller == null) return;

    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (e) {
      debugPrint('STOP STREAM ERROR => $e');
    }

    try {
      await controller.dispose();
    } catch (e) {
      debugPrint('CAMERA DISPOSE ERROR => $e');
    }

    _cameraController = null;
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_stopCamera());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _cameraController;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: _isInitializing ||
            controller == null ||
            !controller.value.isInitialized
            ? Center(
          child: Text(
            _gestureText,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
            ),
          ),
        )
            : Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: CameraPreview(controller),
            ),

            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: LandmarkPainter(
                    landmarks: _landmarks,
                  ),
                ),
              ),
            ),

            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _gestureText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _handedness.isEmpty
                          ? 'Hand: -'
                          : 'Hand: $_handedness | Score: ${_score.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Positioned(
              top: 16,
              right: 16,
              child: FloatingActionButton.small(
                onPressed: _switchCamera,
                child: const Icon(Icons.cameraswitch),
              ),
            ),
          ],
        ),
      ),
    );
  }
}