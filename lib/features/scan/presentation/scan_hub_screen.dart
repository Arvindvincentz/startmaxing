import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' as drift;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../diary/presentation/scanner_screen.dart';

import '../../../data/database_helper.dart';
import '../../../navigation/app_route_observer.dart';
import '../../../services/haptic_feedback_service.dart';
import '../../../services/subscription_service.dart';
import '../../../services/ai_service.dart';
import '../../../services/ai/lookmaxxing_ai.dart';
import '../../../util/design_constants.dart';
import '../../../widgets/common/dual_rotating_arrows_icon.dart';
import '../../diary/data/meal_photo_store.dart';
import '../../diary/data/sources/product_local_data_source.dart';
import '../../diary/domain/models/food_entry.dart';
import '../../diary/domain/models/food_item.dart';
import '../../diary/domain/models/meal_entry.dart';
import '../../diary/domain/models/tracked_food_item.dart';
import '../../diary/presentation/ai_meal_capture_screen.dart';
import '../../diary/presentation/dialogs/quantity_log_flow.dart';
import '../../diary/presentation/widgets/food_progress_placeholder_screen.dart';
import '../../looksmaxing/data/look_photo_service.dart';
import '../../looksmaxing/domain/models/look_photo_entry.dart';
import '../../looksmaxing/presentation/add_look_photo_screen.dart';
import '../../looksmaxing/presentation/face_progress_gallery_screen.dart';
import '../../looksmaxing/presentation/look_review_screen.dart';
import '../../looksmaxing/presentation/widgets/gemini_avatar_face_scanner.dart';
import '../../looksmaxing/presentation/widgets/gemini_avatar_slider_overlay.dart';
import '../../looksmaxing/presentation/services/live_face_detector_service.dart';
import '../../looksmaxing/data/face_3d_scan_service.dart';
import '../../looksmaxing/data/face_scan_capture_controller.dart';
import '../../looksmaxing/data/face_mesh_reconstructor.dart';
import '../../looksmaxing/data/face_scale_estimator.dart';
import '../../looksmaxing/data/face_surface_completion.dart';
import '../../looksmaxing/data/face_vertex_color_baker.dart';
import '../../looksmaxing/data/depth_anything_runner.dart';
import '../../looksmaxing/data/face_depth_relief_builder.dart';
import '../../looksmaxing/domain/models/face_depth_relief.dart';
import '../../../services/vision/face_mesh_pipeline.dart';
import '../../looksmaxing/domain/models/face_scan_result.dart';
import '../../profile/presentation/widgets/subscription_paywall_sheet.dart';

enum ScanTabMode { meal, face }

enum FaceScanCaptureMode {
  full180,
  frontOnly,
}



class _FoodScanItem {
  final MealEntry mealEntry;
  final File? photoFile;
  final int totalCalories;
  final double totalProtein;
  final double totalCarbs;
  final double totalFat;
  final List<TrackedFoodItem> items;

  const _FoodScanItem({
    required this.mealEntry,
    this.photoFile,
    this.totalCalories = 0,
    this.totalProtein = 0,
    this.totalCarbs = 0,
    this.totalFat = 0,
    this.items = const [],
  });
}

/// The dedicated AI Vision & Biometric Scan Hub screen.
///
/// Houses a direct live camera AI scanner viewfinder, a [Meal | Face] mode
/// selector, camera actions (gallery, barcode, shutter, voice, text), and a
/// collapsible history tray for food and face scans, sitting seamlessly above
/// the app's persistent bottom navigation bar.
class ScanHubScreen extends StatefulWidget {
  final bool isActive;
  final ScanTabMode initialTab;

  const ScanHubScreen({
    super.key,
    this.isActive = true,
    this.initialTab = ScanTabMode.meal,
  });

  @override
  State<ScanHubScreen> createState() => _ScanHubScreenState();
}

class _ScanHubScreenState extends State<ScanHubScreen>
    with WidgetsBindingObserver, RouteAware, SingleTickerProviderStateMixin {
  late ScanTabMode _selectedTab;
  FaceScanCaptureMode _faceScanMode = FaceScanCaptureMode.frontOnly;
  final Set<int> _faceCompletedSteps = {};
  bool _isMealViewAllExpanded = false;
  bool _isFaceViewAllExpanded = false;

  // --- Unified Native CameraX State ---
  CameraController? _cameraController;
  List<CameraDescription> _availableCameras = [];
  CameraDescription? _currentCameraDesc;
  bool _isCameraInitialized = false;
  bool _isCameraInitializing = false;
  bool _isCameraStreaming = false;
  bool _isCapturing = false;
  String? _cameraErrorMessage;

  // Biometric Face Tracking State
  LiveFaceDetectorService? _liveFaceDetector;
  GeminiVerificationPhase _geminiFacePhase = GeminiVerificationPhase.ready;
  bool _isFaceCapturing = false;
  bool _isFaceAnalysisRunning = false;
  bool _isFaceTargetReached = false;
  bool _isFaceHoldingStill = false;
  bool _isFaceStepVerified = false;
  double _faceHoldStillProgress = 0.0;
  DateTime? _faceHoldStartTime;
  Timer? _faceHoldStillTicker;
  File? _faceFrontImage;
  File? _faceLeftImage;
  File? _faceRightImage;
  int _lastFaceFrameProcessTimestampMs = 0;
  bool _isProcessingFaceFrame = false;
  FaceTrackingResult? _latestTracking;

  /// The guided scan's multi-view mesh capture.
  ///
  /// Null means this device could not load the mesh model, and the scan keeps
  /// measuring the frontal frame with the landmark analyser — the behaviour the
  /// screen had before the mesh existed. [_meshCaptureStarted] says whether the
  /// current guided run has begun collecting frames, so a finished or abandoned
  /// scan cannot hand its frames to the next one.
  FaceScanCaptureController? _meshCapture;
  bool _meshCaptureStarted = false;
  bool _meshCaptureUnavailable = false;

  // Camera & Barcode State
  PermissionStatus _cameraPermission = PermissionStatus.denied;
  bool _isFlashOn = false;
  String? _detectedBarcode;
  FoodItem? _detectedProduct;
  bool _isLoggingBarcode = false;

  // Capture & Inputs State
  final List<File> _capturedImages = [];
  final TextEditingController _textController = TextEditingController();
  bool _showTextInput = false;
  final ImagePicker _picker = ImagePicker();

  // Lifecycle state
  bool _isRouteObserverAttached = false;
  bool _isTopRoute = true;
  bool _isCameraSuspended = false;
  bool _isCameraTearingDown = false;

  // History State
  List<_FoodScanItem> _foodScans = [];

  /// Breathing pulse for the on-screen face guide. It is deliberately NOT head
  /// pose: the guide's yaw/pitch come from [_latestTracking], which is fed by
  /// real camera frames. (This controller used to drive a fake yaw sweep.)
  late final AnimationController _yawSweepController;

  void _updateYawAnimation() {
    final shouldAnimate = widget.isActive &&
        _isTopRoute &&
        !_isCameraSuspended &&
        _selectedTab == ScanTabMode.face &&
        _faceScanMode == FaceScanCaptureMode.full180;
    if (shouldAnimate) {
      if (!_yawSweepController.isAnimating) {
        _yawSweepController.repeat(reverse: true);
      }
    } else {
      if (_yawSweepController.isAnimating) {
        _yawSweepController.stop();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab;
    WidgetsBinding.instance.addObserver(this);
    // _loadEntries notifies listeners when it settles, so the viewfinder and
    // face tray rebuild off that instead of blocking initState here.
    unawaited(LookPhotoService.instance.init());
    _yawSweepController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
    _updateYawAnimation();
    _loadFoodScans();
    unawaited(_initCameraLifecycle());
  }

  Future<void> _initCameraLifecycle() async {
    await _checkPermission();
    if (_cameraPermission.isGranted && mounted && widget.isActive && _isTopRoute) {
      await _initializeCameraForCurrentMode();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!_isRouteObserverAttached && route is PageRoute<dynamic>) {
      appRouteObserver.subscribe(this, route);
      _isRouteObserverAttached = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _suspendCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (widget.isActive && _isTopRoute) {
        _resumeCamera();
      }
    }
  }

  @override
  void didPushNext() {
    _isTopRoute = false;
    _suspendCamera();
  }

  @override
  void didPopNext() {
    _isTopRoute = true;
    if (widget.isActive) {
      _resumeCamera();
    }
    _loadFoodScans();
  }

  @override
  void didUpdateWidget(ScanHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive && _isTopRoute) {
        _resumeCamera();
      } else {
        _suspendCamera();
      }
    }
  }

  @override
  void deactivate() {
    _faceHoldStillTicker?.cancel();
    _isProcessingFaceFrame = false;
    if (!_isCameraTearingDown) {
      unawaited(_stopImageStreamSafe());
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _faceHoldStillTicker?.cancel();
    _isProcessingFaceFrame = false;
    WidgetsBinding.instance.removeObserver(this);
    if (_isRouteObserverAttached) {
      appRouteObserver.unsubscribe(this);
    }
    _textController.dispose();
    _yawSweepController.dispose();
    _disposeCamera();
    super.dispose();
  }

  void _resetFaceVerification() {
    _faceHoldStillTicker?.cancel();
    _isProcessingFaceFrame = false;
    // The next guided run starts from no frames. Whatever the previous attempt
    // collected belongs to that attempt's poses, not this one's.
    _meshCapture?.stop();
    _meshCaptureStarted = false;
    if (mounted) {
      setState(() {
        _geminiFacePhase = GeminiVerificationPhase.ready;
        _faceCompletedSteps.clear();
        _isFaceCapturing = false;
        // The capture lock has to be released here as well. Only the meal
        // branch of _takeShutterPhoto used to clear `_isCapturing`, so a face
        // capture that ended in the review screen (or in a failure) left the
        // lock held: the frame callback returned early forever, live tracking
        // stopped, and every later shutter tap hit its `_isCapturing` guard and
        // did nothing at all. Nothing else clears this flag, so the screen was
        // stuck for the rest of the session.
        _isCapturing = false;
        _isFaceStepVerified = false;
        _isFaceTargetReached = false;
        _isFaceHoldingStill = false;
        _faceHoldStillProgress = 0.0;
        _faceFrontImage = null;
        _faceLeftImage = null;
        _faceRightImage = null;
        _latestTracking = null;
      });
    }
  }

  Future<void> _checkPermission() async {
    final status = await Permission.camera.status;
    if (status.isGranted) {
      if (mounted) setState(() => _cameraPermission = status);
    } else {
      final req = await Permission.camera.request();
      if (mounted) setState(() => _cameraPermission = req);
    }
  }

  Future<void> _suspendCamera() async {
    if (_isCameraSuspended) return;
    _isCameraSuspended = true;
    _isProcessingFaceFrame = false;
    _updateYawAnimation();
    _faceHoldStillTicker?.cancel();
    await _stopImageStreamSafe();
    if (_cameraController != null) {
      final old = _cameraController;
      _cameraController = null;
      _isCameraInitialized = false;
      old?.removeListener(_handleCameraValueChanged);
      try {
        await old?.dispose();
      } catch (e) {
        debugPrint("[ScanHubScreen] Error disposing controller on suspend: $e");
      }
    }
    _liveFaceDetector?.dispose();
    _liveFaceDetector = null;
  }

  Future<void> _resumeCamera() async {
    if (!_isCameraSuspended) return;
    _isCameraSuspended = false;
    _updateYawAnimation();
    if (widget.isActive && _isTopRoute) {
      await _initializeCameraForCurrentMode();
    }
  }

  // ---------------------------------------------------------------------------
  // Unified CameraX Controller Initialization & Stream Management
  // ---------------------------------------------------------------------------
  Future<void> _initializeCameraForCurrentMode({CameraLensDirection? preferredDirection}) async {
    if (_isCameraInitializing) return;
    if (!_cameraPermission.isGranted) {
      await _checkPermission();
      if (!_cameraPermission.isGranted) return;
    }

    if (mounted) {
      setState(() {
        _isCameraInitializing = true;
        _cameraErrorMessage = null;
      });
    }

    try {
      if (_availableCameras.isEmpty) {
        _availableCameras = await availableCameras();
      }
      if (_availableCameras.isEmpty) {
        if (mounted) {
          setState(() {
            _isCameraInitializing = false;
            _cameraErrorMessage = "No cameras detected on this device.";
          });
        }
        return;
      }

      final targetLens = preferredDirection ??
          (_selectedTab == ScanTabMode.face
              ? CameraLensDirection.front
              : CameraLensDirection.back);

      final selectedCam = _availableCameras.firstWhere(
        (c) => c.lensDirection == targetLens,
        orElse: () => _availableCameras.first,
      );

      // Cleanly unbind and dispose prior camera session
      await _stopImageStreamSafe();
      if (_cameraController != null) {
        final old = _cameraController;
        _cameraController = null;
        _isCameraInitialized = false;
        old?.removeListener(_handleCameraValueChanged);
        try {
          await old?.dispose();
        } catch (e) {
          debugPrint("[ScanHubScreen] Error disposing previous camera: $e");
        }
      }

      final controller = CameraController(
        selectedCam,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      if (!mounted ||
          _isCameraSuspended ||
          !_isTopRoute ||
          !widget.isActive) {
        _isCameraInitializing = false;
        await controller.dispose();
        return;
      }

      _cameraController = controller;
      _currentCameraDesc = selectedCam;
      _isCameraInitialized = true;
      _isFlashOn = false;
      controller.addListener(_handleCameraValueChanged);

      if (_selectedTab == ScanTabMode.face) {
        _liveFaceDetector ??= LiveFaceDetectorService();
        await _startFaceImageStream();
      }

      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
        });
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Camera initialization error: $e");
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _isCameraInitialized = false;
          _cameraErrorMessage = "Camera initialization failed: $e";
        });
      }
    }
  }

  Future<void> _startFaceImageStream() async {
    if (_cameraController == null ||
        !_isCameraInitialized ||
        _isCameraStreaming ||
        _selectedTab != ScanTabMode.face) {
      return;
    }
    try {
      _isCameraStreaming = true;
      final camDesc = _cameraController!.description;

      // The guided scan's mesh capture shares this stream. Loading the model
      // happens here, once, rather than in the frame callback: it spawns an
      // isolate and reads a model file, and the frames before it is ready are
      // simply not offered to it.
      if (_faceScanMode == FaceScanCaptureMode.full180) {
        await _ensureMeshCaptureStarted();
        if (!mounted || _cameraController == null || !_isCameraInitialized) {
          _isCameraStreaming = false;
          return;
        }
      }

      await _cameraController!.startImageStream((CameraImage image) async {
        if (_isCapturing ||
            _isFaceStepVerified ||
            _geminiFacePhase == GeminiVerificationPhase.uploading ||
            _selectedTab != ScanTabMode.face) {
          return;
        }

        // 135ms frame decimator gate (~7.4 FPS) prevents thermal throttling & frame pileups
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - _lastFaceFrameProcessTimestampMs < 135) {
          return;
        }
        if (_isProcessingFaceFrame) {
          return;
        }
        _isProcessingFaceFrame = true;
        _lastFaceFrameProcessTimestampMs = nowMs;

        try {
          final result = await _liveFaceDetector?.processImage(image, camDesc);
          if (!mounted || result == null || _isCapturing || _isFaceStepVerified) return;

          setState(() {
            _latestTracking = result;
          });

          if (!result.isFaceDetected) {
            _resetFaceHoldStill();
            return;
          }

          _evaluateFacePose(result);

          // The same frames feed the mesh capture, when the guided scan is
          // running one. Awaiting it here is safe: the pipeline reads the
          // camera image's planes into its own message before its first await,
          // so nothing touches a buffer the camera plugin may already have
          // recycled.
          final meshCapture = _meshCapture;
          if (meshCapture != null && meshCapture.isCollecting) {
            await meshCapture.submit(image, camDesc);
          }
        } catch (e) {
          debugPrint("[ScanHubScreen] Frame processing error: $e");
        } finally {
          _isProcessingFaceFrame = false;
        }
      });
    } catch (e) {
      debugPrint("[ScanHubScreen] startFaceImageStream error: $e");
      _isCameraStreaming = false;
    }
  }

  Future<void> _stopImageStreamSafe() async {
    if (_cameraController != null &&
        _isCameraInitialized &&
        _isCameraStreaming) {
      try {
        await _cameraController!.stopImageStream();
      } catch (e) {
        debugPrint("[ScanHubScreen] stopImageStreamSafe error: $e");
      } finally {
        _isCameraStreaming = false;
      }
    }
  }

  // Controller notifications are low-rate value changes; the rebuild is what
  // lets the viewfinder render the error branch when the camera dies.
  void _handleCameraValueChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _disposeCamera() async {
    _isCameraTearingDown = true;
    _faceHoldStillTicker?.cancel();
    _isProcessingFaceFrame = false;
    await _stopImageStreamSafe();
    if (_cameraController != null) {
      final old = _cameraController;
      _cameraController = null;
      _isCameraInitialized = false;
      old?.removeListener(_handleCameraValueChanged);
      try {
        await old?.dispose();
      } catch (e) {
        debugPrint("[ScanHubScreen] Error disposing camera: $e");
      }
    }
    _liveFaceDetector?.dispose();
    _liveFaceDetector = null;

    final meshCapture = _meshCapture;
    _meshCapture = null;
    _meshCaptureStarted = false;
    await meshCapture?.dispose();
  }

  /// Closes the measured surface into something that reads as a head.
  ///
  /// The measured vertices, their support classes and every number measured from
  /// them are untouched: this pass appends surface *after* them, marks it
  /// modelled, and rebuilds the meta counts so the observed fraction cannot be
  /// flattered by the addition. Colour for the added surface arrives with the
  /// bake that follows, sampled from the same stills the face itself was baked
  /// from — which is why this runs first.
  FaceScanResult _completeSurface(FaceScanResult scan) {
    final mesh = scan.reconstruction;
    if (mesh == null) return scan;
    final completed = FaceSurfaceCompletion.complete(mesh);
    if (completed == null) {
      debugPrint(
        '[ScanHubScreen] Surface completion left the mesh as it was: '
        '${mesh.vertexCount} vertices, ${mesh.triangleCount} triangles.',
      );
      return scan;
    }
    debugPrint(
      '[ScanHubScreen] Surface completed: ${mesh.vertexCount} to '
      '${completed.vertexCount} vertices, ${mesh.triangleCount} to '
      '${completed.triangleCount} triangles, '
      '${completed.meta.modelledVertices} of them modelled.',
    );
    return scan.withReconstruction(completed);
  }

  /// Longest side a still is decoded at for colour sampling. Matches the
  /// texture path's bound: enough resolution for a 3x3 landmark patch, small
  /// enough that three decodes stay cheap.
  static const int _bakeMaxDimension = 1280;

  /// Bakes the capture's own colours onto the fused surface, from every pose
  /// still the scan saved.
  ///
  /// Each still is decoded, measured by the mesh model, registered against the
  /// fused geometry over the pose-stable landmarks and held to the same
  /// alignment gate the frames passed; vertices are then coloured by the same
  /// facing weights the geometry itself was fused with. A bake failure — an
  /// unreadable still, a face the model missed, a still that does not fit —
  /// leaves the scan exactly as it was: the review screen falls back to the
  /// frontal-photo texture, never to a guessed colouring.
  Future<FaceScanResult> _bakeVertexColors(FaceScanResult scan) async {
    final mesh = scan.reconstruction;
    if (mesh == null) return scan;

    final stills = <(File, double)>[
      if (_faceFrontImage != null) (_faceFrontImage!, FaceVertexColorBaker.frontalTrust),
      if (_faceLeftImage != null) (_faceLeftImage!, FaceVertexColorBaker.sideTrust),
      if (_faceRightImage != null) (_faceRightImage!, FaceVertexColorBaker.sideTrust),
    ];
    if (stills.isEmpty) return scan;

    final normals = FaceMeshReconstructor.vertexNormals(
      mesh.positions,
      mesh.triangleIndices,
      mesh.vertexCount,
    );
    if (normals == null) return scan;

    final views = <ColorView>[];
    for (final (file, trust) in stills) {
      final pixels = await FaceVertexColorBaker.decodePixels(
        file,
        maxDimension: _bakeMaxDimension,
      );
      if (pixels == null) continue;
      final landmarks = await _meshCapture?.textureCoordinates(file);
      if (landmarks == null || landmarks.length < mesh.vertexCount) continue;
      views.add(
        ColorView(
          pixels: pixels.pixels,
          width: pixels.width,
          height: pixels.height,
          landmarks: landmarks,
          meanLuminance: FaceVertexColorBaker.meanFaceLuminance(pixels),
          trust: trust,
        ),
      );
    }
    if (views.isEmpty) return scan;

    final baked = FaceVertexColorBaker.bake(
      mesh: mesh,
      normals: normals,
      views: views,
    );
    if (baked == null) {
      debugPrint(
        '[ScanHubScreen] No vertex colours baked: ${scan.framesKept} frames, '
        '${views.length} stills usable but none contributed.',
      );
      return scan;
    }
    debugPrint(
      '[ScanHubScreen] Vertex colours baked onto ${baked.coveredVertices} of '
      '${mesh.vertexCount} vertices from ${views.length} stills '
      '(gain ${baked.appliedGain.toStringAsFixed(2)}).',
    );
    return scan.withReconstruction(
      mesh.withVertexColors(colors: baked.colors, source: FaceVertexColorBaker.captureSource),
    );
  }

  /// Longest side the frontal still is decoded at for the depth model. Matches
  /// the bake path's bound: enough resolution for the face, small enough that
  /// the decode is cheap next to the inference.
  static const int _depthMaxDimension = 1280;

  /// Builds the display-only photoreal relief from the frontal photograph.
  ///
  /// Depth Anything V2 Small infers an inverse-depth map entirely on-device
  /// (Apache-2.0 weights shipped in the package; nothing uploaded), the
  /// frontal still's own landmarks give the face crop and the interocular
  /// anchor, and the map becomes a grid the photograph itself colours. This is
  /// independent of the fused reconstruction on purpose: a capture whose
  /// frames never aligned still gets a photoreal view of the user's actual
  /// face, and a relief failure must never fail the scan.
  Future<FaceScanResult?> _buildDepthRelief(FaceScanResult? scan) async {
    // A capture whose frames never fused arrives here as null. There is then no
    // scan to hang a status on, and `scan?.withReliefStatus(...)` would be null
    // too — the reason for a missing photo view would vanish with the scan.
    // Carrying the outcome on a geometry-less scan is invisible to the
    // measurement path, which only ever looks at `reconstruction`.
    final base = scan ??
        FaceScanResult.unavailable(
          reason: 'No reconstruction was fused this scan.',
        );

    // Every exit below attaches *why*, because the device's log buffer floods
    // and a silently absent photo view has already cost two debug rounds. The
    // raw text of the failing step comes from the runner, which swallows its
    // exceptions by design.
    String failure(String reason) {
      final raw = DepthAnythingRunner.lastError;
      return raw == null ? reason : '$reason [$raw]';
    }

    // One guard around the whole pass, session teardown included: whatever
    // throws, the scan still completes and the screen says what happened.
    try {
      final frontal = _faceFrontImage;
      if (frontal == null) {
        return base.withReliefStatus('Photoreal view: no frontal photo to '
            'infer depth from.');
      }

      final session = await DepthAnythingRunner.openSession();
      if (session == null) {
        return base.withReliefStatus(
          failure(
            'Photoreal view unavailable: the on-device depth model failed to '
            'load.',
          ),
        );
      }
      try {
        final image = await DepthAnythingRunner.decodeImage(
          frontal,
          maxDimension: _depthMaxDimension,
        );
        if (image == null) {
          return base.withReliefStatus(
            failure(
              'Photoreal view unavailable: the frontal photo could not be '
              'decoded.',
            ),
          );
        }

        final depth = await DepthAnythingRunner.run(session, image);
        if (depth == null) {
          return base.withReliefStatus(
            failure('Photoreal view unavailable: depth inference failed.'),
          );
        }

        final landmarks = await _meshCapture?.textureCoordinates(frontal);
        final relief = await compute(_buildReliefIsolate, (depth, landmarks));
        if (relief == null) {
          return base.withReliefStatus(
            'Photoreal view unavailable: the face could not be separated from '
            'the inferred depth map.',
          );
        }
        debugPrint(
          '[ScanHubScreen] Depth relief built: ${relief.vertexCount} vertices, '
          '${relief.triangleCount} triangles on a '
          '${relief.meta.gridColumns}×${relief.meta.gridRows} grid.',
        );
        return base.withRelief(relief).withReliefStatus(
          'Photoreal view built on-device from your photo '
          '(${relief.triangleCount} triangles).',
        );
      } finally {
        // The session is one-shot: its weights and arena are worth memory only
        // for these seconds, and nothing downstream infers again. A close that
        // throws must not take a finished relief down with it.
        try {
          await session.close();
        } catch (e) {
          debugPrint('[ScanHubScreen] Depth session close failed: $e');
        }
      }
    } catch (e) {
      return base.withReliefStatus('Photoreal view error: $e');
    }
  }

  /// The grid build on a background isolate. Pure and static, so the closure
  /// carries no widget state across the isolate boundary.
  static FaceDepthRelief? _buildReliefIsolate(
    (DepthMap, List<MeshLandmark>?) input,
  ) {
    final (depth, landmarks) = input;
    return FaceDepthReliefBuilder.build(depth: depth, landmarks: landmarks);
  }

  /// Starts the guided scan's multi-view capture, if this device can run it.
  ///
  /// The mesh model is loaded once per screen. When it cannot be loaded the
  /// screen stops asking, because [FaceScanCaptureController.create] spawns an
  /// isolate and reads a model file, and retrying that behind every frame would
  /// cost more than the single-frame path it falls back to.
  Future<void> _ensureMeshCaptureStarted() async {
    if (_meshCaptureUnavailable) return;

    var capture = _meshCapture;
    if (capture == null) {
      capture = await FaceScanCaptureController.create();
      if (capture == null) {
        _meshCaptureUnavailable = true;
        debugPrint(
          '[ScanHubScreen] Face mesh model unavailable; this scan will measure '
          'the frontal frame instead.',
        );
        return;
      }
      _meshCapture = capture;
    }

    if (!_meshCaptureStarted) {
      capture.begin();
      _meshCaptureStarted = true;
    }
  }

  /// Fuses the frames the guided scan kept into one mesh, and measures an
  /// absolute scale for it when this device's depth camera can.
  ///
  /// Returns null when this run collected nothing, which leaves the scan on the
  /// single-frame analyser. A non-null result may still carry no geometry:
  /// [FaceScanResult.reconstruction] is null then and
  /// [FaceScanResult.unavailableReason] says why, which the review screen shows
  /// rather than presenting a frontal-frame measurement as a reconstruction.
  Future<FaceScanResult?> _finishMeshCapture() async {
    final capture = _meshCapture;
    if (capture == null || !_meshCaptureStarted) return null;
    _meshCaptureStarted = false;

    // The one place millimetres enter a scan. The measurement is the depth
    // camera's distance to the face and the frontal frame's own interocular
    // distance in pixels; when either is missing the scale stays scale-free and
    // says so.
    final frontal = capture.frontalFrame;
    final estimate = await FaceScaleEstimator.measure(
      interocularPx: frontal?.quality.interocularPx,
      imageWidth: capture.imageWidth,
      imageHeight: capture.imageHeight,
    );
    if (!estimate.scale.isAbsolute) {
      debugPrint(
        '[ScanHubScreen] Reconstruction stays scale-free: '
        '${estimate.unavailableReason}',
      );
    }

    final result = capture.finish(scale: estimate.scale);
    if (result.reconstruction == null) {
      debugPrint(
        '[ScanHubScreen] No reconstruction this scan: '
        '${result.unavailableReason}',
      );
    }
    return result;
  }

  void _evaluateFacePose(FaceTrackingResult tracking) {
    if (_isFaceCapturing || _isFaceStepVerified) return;

    if (_faceScanMode == FaceScanCaptureMode.frontOnly) {
      if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
        _isFaceTargetReached = true;
        _startOrUpdateFaceHoldStill(
          targetDurationMs: 600,
          onVerified: () => _handleFaceAngleVerified(ScanAngleStep.front),
        );
      } else {
        _resetFaceHoldStill();
      }
      return;
    }

    // 180° Biometric State Machine: Center (Ready) -> Right -> Center -> Left -> Synthesis
    switch (_geminiFacePhase) {
      case GeminiVerificationPhase.ready:
        // Step 1: Center alignment & capture front pose
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isFaceTargetReached = true;
          _startOrUpdateFaceHoldStill(
            targetDurationMs: 600,
            onVerified: () => _handleFaceAngleVerified(ScanAngleStep.front),
          );
        } else {
          _resetFaceHoldStill();
        }
        break;

      case GeminiVerificationPhase.turnRight:
        // Step 2: Head rotated right >= 17°
        if (tracking.headYaw >= 17.0 || tracking.normalizedYaw >= 0.55) {
          _isFaceTargetReached = true;
          _startOrUpdateFaceHoldStill(
            targetDurationMs: 650,
            onVerified: () => _handleFaceAngleVerified(ScanAngleStep.right),
          );
        } else {
          _resetFaceHoldStill();
        }
        break;

      case GeminiVerificationPhase.returnCenterFromRight:
        // Step 3: Re-center head after right turn
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isFaceTargetReached = true;
          _startOrUpdateFaceHoldStill(
            targetDurationMs: 500,
            onVerified: () => _handleFaceReCenterFromRightComplete(),
          );
        } else {
          _resetFaceHoldStill();
        }
        break;

      case GeminiVerificationPhase.turnLeft:
        // Step 4: Head rotated left <= -17°
        if (tracking.headYaw <= -17.0 || tracking.normalizedYaw <= -0.55) {
          _isFaceTargetReached = true;
          _startOrUpdateFaceHoldStill(
            targetDurationMs: 650,
            onVerified: () => _handleFaceAngleVerified(ScanAngleStep.left),
          );
        } else {
          _resetFaceHoldStill();
        }
        break;

      case GeminiVerificationPhase.returnCenterFromLeft:
        // Step 5: Re-center head after left turn -> trigger 3D synthesis
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isFaceTargetReached = true;
          _startOrUpdateFaceHoldStill(
            targetDurationMs: 500,
            onVerified: () => _handleFaceReturnCenterComplete(),
          );
        } else {
          _resetFaceHoldStill();
        }
        break;

      default:
        break;
    }
  }

  void _startOrUpdateFaceHoldStill({
    required int targetDurationMs,
    required VoidCallback onVerified,
  }) {
    if (!_isFaceHoldingStill) {
      _isFaceHoldingStill = true;
      _faceHoldStartTime = DateTime.now();
      _faceHoldStillTicker?.cancel();

      _faceHoldStillTicker = Timer.periodic(const Duration(milliseconds: 30), (timer) {
        if (!mounted || !_isFaceHoldingStill || _faceHoldStartTime == null) {
          timer.cancel();
          return;
        }

        final elapsed = DateTime.now().difference(_faceHoldStartTime!).inMilliseconds;
        final progress = (elapsed / targetDurationMs).clamp(0.0, 1.0);

        if ((progress - _faceHoldStillProgress).abs() > 0.01) {
          setState(() {
            _faceHoldStillProgress = progress;
          });
        }

        if (elapsed >= targetDurationMs) {
          timer.cancel();
          _isFaceHoldingStill = false;
          onVerified();
        }
      });
    }
  }

  void _resetFaceHoldStill() {
    if (_isFaceHoldingStill || _isFaceTargetReached) {
      _isFaceHoldingStill = false;
      _isFaceTargetReached = false;
      _faceHoldStartTime = null;
      _faceHoldStillTicker?.cancel();
      if (mounted) {
        setState(() {
          _faceHoldStillProgress = 0.0;
        });
      }
    }
  }

  Future<void> _handleFaceAngleVerified(ScanAngleStep step) async {
    if (_isCapturing ||
        _cameraController == null ||
        !_isCameraInitialized) {
      return;
    }

    _faceHoldStillTicker?.cancel();
    setState(() {
      _isFaceStepVerified = true;
      _isFaceHoldingStill = false;
      // Both flags move together now. `_isCapturing` is the lock that the frame
      // callback and this method itself check, while `_isFaceCapturing` is what
      // the shutter UI reacts to — setting only one of them is what left the
      // scan dead after the first shot.
      _isCapturing = true;
      _isFaceCapturing = true;
    });

    HapticFeedbackService.instance.confirmationFeedback();

    try {
      await _stopImageStreamSafe();
      // The controller can be suspended (null) by lifecycle/route changes while
      // the stream stop above awaits; never force-unwrap it after that wait.
      final controller = _cameraController;
      if (controller == null) {
        if (mounted) {
          setState(() {
            _isCapturing = false;
            _isFaceCapturing = false;
            _isFaceStepVerified = false;
            _faceHoldStillProgress = 0.0;
          });
        }
        return;
      }
      final photo = await controller.takePicture();
      final file = File(photo.path);

      if (!mounted) return;

      if (step == ScanAngleStep.right) {
        _faceRightImage = file;
        _faceCompletedSteps.add(2);
      } else if (step == ScanAngleStep.front) {
        _faceFrontImage = file;
        _faceCompletedSteps.add(0);
      } else if (step == ScanAngleStep.left) {
        _faceLeftImage = file;
        _faceCompletedSteps.add(1);
      }

      await Future.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;

      if (_faceScanMode == FaceScanCaptureMode.frontOnly) {
        _executeFace3dScanAnalysis();
        return;
      }

      if (step == ScanAngleStep.front) {
        // Step 1 Center completed -> advance to Step 2 Turn Right
        setState(() {
          _geminiFacePhase = GeminiVerificationPhase.turnRight;
          _isFaceStepVerified = false;
          _isFaceTargetReached = false;
          _faceHoldStillProgress = 0.0;
          _isFaceCapturing = false;
          // Release the lock so the next step's frames are actually evaluated.
          _isCapturing = false;
        });
        await _startFaceImageStream();
      } else if (step == ScanAngleStep.right) {
        // Step 2 Turn Right completed -> advance to Step 3 Re-Center
        setState(() {
          _geminiFacePhase = GeminiVerificationPhase.returnCenterFromRight;
          _isFaceStepVerified = false;
          _isFaceTargetReached = false;
          _faceHoldStillProgress = 0.0;
          _isFaceCapturing = false;
          _isCapturing = false;
        });
        await _startFaceImageStream();
      } else if (step == ScanAngleStep.left) {
        // Step 4 Turn Left completed -> advance to Step 5 Re-Center for Synthesis
        setState(() {
          _geminiFacePhase = GeminiVerificationPhase.returnCenterFromLeft;
          _isFaceStepVerified = false;
          _isFaceTargetReached = false;
          _faceHoldStillProgress = 0.0;
          _isFaceCapturing = false;
          _isCapturing = false;
        });
        await _startFaceImageStream();
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Capture angle error: $e");
      if (mounted) {
        setState(() {
          _isFaceCapturing = false;
          // A failed capture must not leave the lock held either, or the user is
          // left with a shutter that ignores them and no way back.
          _isCapturing = false;
          _isFaceStepVerified = false;
          _faceHoldStillProgress = 0.0;
        });
        await _startFaceImageStream();
      }
    }
  }

  Future<void> _handleFaceReCenterFromRightComplete() async {
    _faceHoldStillTicker?.cancel();
    setState(() {
      _isFaceStepVerified = true;
      _isFaceHoldingStill = false;
    });
    HapticFeedbackService.instance.confirmationFeedback();
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    setState(() {
      _geminiFacePhase = GeminiVerificationPhase.turnLeft;
      _isFaceStepVerified = false;
      _isFaceTargetReached = false;
      _faceHoldStillProgress = 0.0;
      _isFaceCapturing = false;
    });
    await _startFaceImageStream();
  }

  Future<void> _handleFaceReturnCenterComplete() async {
    _faceHoldStillTicker?.cancel();
    setState(() {
      _isFaceStepVerified = true;
      _isFaceHoldingStill = false;
    });
    HapticFeedbackService.instance.confirmationFeedback();
    await Future.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    _executeFace3dScanAnalysis();
  }

  Future<void> _executeFace3dScanAnalysis() async {
    _isFaceAnalysisRunning = true;
    await _stopImageStreamSafe();
    setState(() {
      _geminiFacePhase = GeminiVerificationPhase.uploading;
      _isFaceCapturing = false;
      _isFaceStepVerified = false;
      _isFaceHoldingStill = false;
    });

    // Every failure below used to end in `debugPrint` plus a silent reset, which
    // is why the scan page could look like it simply did nothing: the reset was
    // the only visible effect of an error.
    String? failureMessage;

    try {
      final primary = _faceFrontImage ?? _faceLeftImage ?? _faceRightImage;
      if (primary == null) {
        throw const ScanUnavailableException(
          'No face photo was captured. Please try again.',
        );
      }

      // Fuse the guided capture's frames before measuring. When they support a
      // reconstruction every geometric number in the result comes from it and
      // the photos supply only what photos can; when they do not, the scan says
      // why and measures the frontal frame as it always did.
      var meshScan = await _finishMeshCapture();
      if (meshScan?.hasGeometry ?? false) {
        // Complete the *measured* surface before it is coloured: denser, with the
        // eye openings closed and a cranium vault behind the hairline, all of it
        // marked modelled so nothing downstream can measure it. No frontal-photo
        // texture is attached any more — one photograph projected across a mask is
        // the 2.5-D look this replaced, and the baked colours already come from
        // every still the capture took.
        meshScan = _completeSurface(meshScan!);
        meshScan = await _bakeVertexColors(meshScan);
      }

      // The photoreal relief is display-only and independent of the fused
      // reconstruction: it needs the frontal photograph and its landmarks
      // alone, so it can exist — and show the user's own face, skin and hair —
      // even when the multi-view fusion produced nothing usable. Any failure
      // leaves the scan exactly as it was; the review screen then shows the
      // modes it always had.
      meshScan = await _buildDepthRelief(meshScan);

      final result = await Face3dScanService.instance.execute3dFaceScan(
        frontImage: primary,
        slightLeftImage: _faceLeftImage,
        slightRightImage: _faceRightImage,
        meshScan: meshScan,
      );

      if (!mounted) return;

      final overallRaw = result['overallScore'];
      if (overallRaw is! num) {
        throw const ScanUnavailableException(
          'The scan finished without a score. Please try again.',
        );
      }
      final overallScore = overallRaw.toDouble();

      // Per-dimension readings are passed through as-is, null included. They
      // used to fall back to the scan's overall score, and before that to the
      // literals 8.1 and 8.0 — either way the review screen printed the headline
      // number again as if it were a separate measurement. A dimension the scan
      // did not produce now hides its row.
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => LookReviewScreen(
            imageFile: primary,
            leftImageFile: _faceLeftImage,
            rightImageFile: _faceRightImage,
            overallScore: overallScore,
            symmetryScore: (result['symmetryScore'] as num?)?.toDouble(),
            skinClarityScore: (result['skinClarityScore'] as num?)?.toDouble(),
            eyeHarmonyScore: (result['eyeHarmonyScore'] as num?)?.toDouble(),
            aestheticTier: result['aestheticTier'] as String? ?? '',
            archetype: result['archetype'] as String? ?? '',
            strengths: (result['strengths'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
            summary: result['summary'] as String? ?? '',
            recommendations: (result['recommendations'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
            measurements: result['measurements'] as Map<String, dynamic>?,
            engineDetail: result['engineDetail'] as String?,
            // Which engine measured these numbers, and the geometry itself when
            // there is one. Passing the mesh through here is what puts the
            // rotatable surface in front of the user instead of three stills.
            engine: result['engine'] as String?,
            meshScan: meshScan,
          ),
        ),
      );
    } on FaceNotDetectedException catch (e) {
      failureMessage = e.message;
    } on AiKeyMissingException catch (e) {
      failureMessage = e.message;
    } on ScanUnavailableException catch (e) {
      failureMessage = e.message;
    } catch (e) {
      debugPrint("[ScanHubScreen] Analysis error: $e");
      failureMessage = 'The face scan could not be completed. Please try again.';
    } finally {
      _resetFaceVerification();
      _isFaceAnalysisRunning = false;
      if (mounted && _selectedTab == ScanTabMode.face) {
        await _startFaceImageStream();
      }
    }

    if (failureMessage != null && mounted) {
      _showScanFailure(failureMessage);
    }
  }

  /// Shows a scan failure with a Retry action.
  void _showScanFailure(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.scan_face, color: Colors.redAccent, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF1C1C1E),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.3)),
        ),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Retry',
          textColor: Colors.redAccent,
          onPressed: _resetFaceVerification,
        ),
      ),
    );
  }

  Future<void> _handleScannedBarcode(String code) async {
    if (code.isEmpty) return;
    HapticFeedbackService.instance.confirmationFeedback();
    setState(() {
      _detectedBarcode = code;
      _detectedProduct = null;
    });

    try {
      final item = await ProductLocalDataSource.instance.getProductByBarcode(code);
      if (item != null && mounted && _detectedBarcode == code) {
        setState(() => _detectedProduct = item);
      }
    } on Exception catch (e) {
      debugPrint("[ScanHubScreen] Barcode lookup failed for $code: $e");
    }
  }

  Future<void> _openBarcodeScanner() async {
    await _suspendCamera();
    if (!mounted) return;
    final barcode = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    if (barcode != null && barcode.isNotEmpty) {
      await _handleScannedBarcode(barcode);
    }
    if (mounted) {
      await _resumeCamera();
    }
  }

  Future<void> _toggleFlash() async {
    HapticFeedbackService.instance.lightImpact();
    if (_cameraController == null || !_isCameraInitialized) return;
    try {
      final nextMode = _isFlashOn ? FlashMode.off : FlashMode.torch;
      await _cameraController!.setFlashMode(nextMode);
      if (mounted) {
        setState(() => _isFlashOn = (nextMode == FlashMode.torch));
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Error toggling flash: $e");
    }
  }

  Future<void> _toggleCameraFacing() async {
    HapticFeedbackService.instance.lightImpact();
    if (_availableCameras.length < 2 || _isCameraInitializing) return;
    final currentLens = _currentCameraDesc?.lensDirection ??
        (_selectedTab == ScanTabMode.face ? CameraLensDirection.front : CameraLensDirection.back);
    final nextLens = currentLens == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    await _initializeCameraForCurrentMode(preferredDirection: nextLens);

    // Frames from two different lenses are two different projections of the
    // face, and fusing them as one capture would silently mix viewpoints. The
    // guided run starts its capture over instead; the photos already taken stay
    // as they are.
    if (_meshCaptureStarted) {
      _meshCapture?.begin();
    }
  }

  Future<void> _loadFoodScans() async {
    final db = DatabaseHelper.driftDb;
    if (db == null) return;
    try {
      final rows = await (db.select(db.mealEntries)
            ..where((tbl) => tbl.photoPath.isNotNull())
            ..orderBy([
              (t) => drift.OrderingTerm(
                    expression: t.consumedAt,
                    mode: drift.OrderingMode.desc,
                  )
            ])
            ..limit(15))
          .get();

      final results = <_FoodScanItem>[];
      for (final row in rows) {
        final meal = MealEntry(
          id: row.id,
          userId: row.userId,
          consumedAt: row.consumedAt,
          mealType: row.mealType,
          title: row.title,
          source: row.source,
          photoPath: row.photoPath,
          photoThumbPath: row.photoThumbPath,
          voiceTranscript: row.voiceTranscript,
          captureMeta: row.captureMeta,
          createdAt: row.createdAt,
          updatedAt: row.updatedAt,
        );

        File? file;
        for (final p in [meal.photoThumbPath, meal.photoPath]) {
          if (p != null) {
            final resolved = MealPhotoStore.instance.resolveSync(p);
            if (resolved != null && resolved.existsSync()) {
              file = resolved;
              break;
            }
          }
        }

        // Keep the scan photos list completely empty until an actual meal is captured
        if (file == null || !file.existsSync()) {
          continue;
        }

        final logs = await (db.select(db.nutritionLogs)
              ..where((t) => t.mealEntryId.equals(meal.id)))
            .get();

        // One concurrent lookup per distinct barcode instead of a serial await
        // behind every log row; rows without a barcode simply carry no product.
        final barcodes = logs
            .map((log) => (log.legacyBarcode ?? '').trim())
            .where((code) => code.isNotEmpty)
            .toSet();
        final productsByBarcode = Map<String, FoodItem?>.fromIterables(
          barcodes,
          await Future.wait(barcodes.map(
            (code) => ProductLocalDataSource.instance.getProductByBarcode(code),
          )),
        );

        int totalKcal = 0;
        double totalP = 0;
        double totalC = 0;
        double totalF = 0;
        final trackedItems = <TrackedFoodItem>[];

        for (final log in logs) {
          final barcode = (log.legacyBarcode ?? '').trim();
          final foodItem =
              barcode.isEmpty ? null : productsByBarcode[barcode];
          final entry = FoodEntry(
            id: log.localId,
            barcode: barcode,
            timestamp: log.consumedAt,
            quantityInGrams: log.amount.round(),
            mealType: log.mealType,
            updatedAt: log.updatedAt,
            archiveLocalId: log.archiveLocalId,
            mealEntryId: log.mealEntryId,
          );

          if (foodItem != null) {
            final ratio = log.amount / 100.0;
            totalKcal += (foodItem.calories * ratio).round();
            totalP += (foodItem.protein * ratio);
            totalC += (foodItem.carbs * ratio);
            totalF += (foodItem.fat * ratio);
            trackedItems.add(TrackedFoodItem(entry: entry, item: foodItem));
          }
        }

        results.add(_FoodScanItem(
          mealEntry: meal,
          photoFile: file,
          totalCalories: totalKcal,
          totalProtein: totalP,
          totalCarbs: totalC,
          totalFat: totalF,
          items: trackedItems,
        ));
      }

      if (mounted) {
        setState(() {
          _foodScans = results;
        });
      }
    } catch (e) {
      debugPrint('Error loading food scans: $e');
    }
  }

  Future<void> _logDetectedBarcode() async {
    final code = _detectedBarcode;
    if (code == null || _isLoggingBarcode) return;

    try {
      final product = _detectedProduct ??
          await ProductLocalDataSource.instance.getProductByBarcode(code);
      if (!mounted) return;

      if (product == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Barcode not found: $code'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      setState(() => _isLoggingBarcode = true);
      await _suspendCamera();
      if (!mounted) return;

      final logged = await logFoodItemWithQuantity(
        context,
        product,
        initialDate: DateTime.now(),
        initialMealType: 'mealtypeSnack',
        telemetrySource: 'scan_hub_barcode',
      );
      if (logged && mounted) {
        setState(() {
          _detectedBarcode = null;
          _detectedProduct = null;
        });
        _loadFoodScans();
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Failed to log barcode $code: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not log barcode: $e'),
            backgroundColor: Colors.red.shade900,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoggingBarcode = false);
        if (widget.isActive && _isTopRoute) {
          unawaited(_resumeCamera());
        }
      }
    }
  }

  Future<void> _pickFromGallery() async {
    HapticFeedbackService.instance.lightImpact();
    await _suspendCamera();

    try {
      if (_selectedTab == ScanTabMode.meal) {
        final List<XFile> picked = await _picker.pickMultiImage(
          imageQuality: 85,
          maxWidth: 1440,
        );
        if (picked.isNotEmpty && mounted) {
          setState(() {
            _capturedImages.addAll(picked.map((x) => File(x.path)));
          });
        }
      } else {
        // Face mode: Pick single image and run aesthetic review
        final XFile? photo = await _picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 90,
          maxWidth: 1440,
        );
        if (photo != null && mounted) {
          final imageFile = File(photo.path);
          try {
            final result = await LookMaxxingAIService.instance.analyzeFace(
              frontImage: imageFile,
            );
            if (!mounted) return;
            final overallRaw = result['overallScore'];
            if (overallRaw is! num) {
              throw const ScanUnavailableException(
                'The scan finished without a score. Please try again.',
              );
            }
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => LookReviewScreen(
                  imageFile: imageFile,
                  overallScore: overallRaw.toDouble(),
                  symmetryScore: (result['symmetryScore'] as num?)?.toDouble(),
                  skinClarityScore:
                      (result['skinClarityScore'] as num?)?.toDouble(),
                  eyeHarmonyScore:
                      (result['eyeHarmonyScore'] as num?)?.toDouble(),
                  aestheticTier: (result['aestheticTier'] as String?) ?? '',
                  archetype: (result['archetype'] as String?) ?? '',
                  strengths: (result['strengths'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
                  summary: (result['summary'] as String?) ?? '',
                  recommendations: (result['recommendations'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
                  measurements: result['measurements'] as Map<String, dynamic>?,
                  engine: result['engine'] as String?,
                  engineDetail: result['engineDetail'] as String?,
                ),
              ),
            );
          } on FaceNotDetectedException catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Row(
                    children: [
                      const Icon(LucideIcons.scan_face, color: Colors.redAccent, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          e.message,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                  backgroundColor: const Color(0xFF1C1C1E),
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.3)),
                  ),
                  duration: const Duration(seconds: 4),
                ),
              );
            }
          } on AiKeyMissingException catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Row(
                    children: [
                      const Icon(LucideIcons.key_round, color: Colors.redAccent, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          e.message,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                  backgroundColor: const Color(0xFF1C1C1E),
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.3)),
                  ),
                  duration: const Duration(seconds: 4),
                ),
              );
            }
          } on ScanUnavailableException catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Row(
                    children: [
                      const Icon(LucideIcons.scan_face, color: Colors.redAccent, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          e.message,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                  backgroundColor: const Color(0xFF1C1C1E),
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.3)),
                  ),
                  duration: const Duration(seconds: 4),
                ),
              );
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Analysis failed: $e'),
                  backgroundColor: Colors.red.shade900,
                ),
              );
            }
          }
        }
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Gallery pick failed: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not pick from gallery: $e'),
            backgroundColor: Colors.red.shade900,
          ),
        );
      }
    } finally {
      if (mounted && widget.isActive && _isTopRoute) {
        unawaited(_resumeCamera());
      }
    }
  }

  Future<void> _takeShutterPhoto() async {
    HapticFeedbackService.mediumImpact();

    if (_selectedTab == ScanTabMode.face) {
      // While the 3D analysis/upload runs the state machine must not be
      // re-entered; the shutter is disabled visually for the same window.
      if (_isFaceCapturing || _isFaceAnalysisRunning) return;
      if (_faceScanMode == FaceScanCaptureMode.full180) {
        if (_geminiFacePhase == GeminiVerificationPhase.returnCenterFromRight) {
          await _handleFaceReCenterFromRightComplete();
          return;
        } else if (_geminiFacePhase == GeminiVerificationPhase.returnCenterFromLeft) {
          await _handleFaceReturnCenterComplete();
          return;
        }
        // In 3D mode, capture the step matching the current phase
        final step = switch (_geminiFacePhase) {
          GeminiVerificationPhase.ready => ScanAngleStep.front,
          GeminiVerificationPhase.turnRight => ScanAngleStep.right,
          GeminiVerificationPhase.turnLeft => ScanAngleStep.left,
          _ => ScanAngleStep.front,
        };
        await _handleFaceAngleVerified(step);
      } else {
        await _handleFaceAngleVerified(ScanAngleStep.front);
      }
      return;
    }

    // Meal photo capture
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'AI Meal Scanner',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) {
        return;
      }
    }
    if (!mounted) return;

    if (_isCapturing || _cameraController == null || !_isCameraInitialized) return;
    setState(() => _isCapturing = true);

    try {
      await _stopImageStreamSafe();
      // The controller can be suspended (null) while the stream stop above
      // awaits; never force-unwrap it after that wait.
      final controller = _cameraController;
      if (controller == null) return;
      final XFile photo = await controller.takePicture();
      final file = File(photo.path);
      if (mounted) {
        setState(() {
          _capturedImages.add(file);
        });
      }
    } catch (e) {
      debugPrint("[ScanHubScreen] Meal camera capture error: $e");
    } finally {
      if (mounted) {
        setState(() => _isCapturing = false);
      }
    }
  }

  Future<void> _analyzeMeal() async {
    if (_capturedImages.isEmpty && _textController.text.trim().isEmpty) return;

    HapticFeedbackService.instance.selectionFeedback();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'AI Meal Analysis',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) {
        return;
      }
    }

    await _suspendCamera();
    if (mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AiMealCaptureScreen(
            initialDate: DateTime.now(),
            initialImages: List<File>.from(_capturedImages),
            initialText: _textController.text.trim().isNotEmpty
                ? _textController.text.trim()
                : null,
          ),
        ),
      );
      if (mounted) {
        setState(() {
          _capturedImages.clear();
          _textController.clear();
          _showTextInput = false;
        });
        _loadFoodScans();
      }
    }
    if (mounted && widget.isActive && _isTopRoute) {
      unawaited(_resumeCamera());
    }
  }

  void _openLookReview(BuildContext context, LookPhotoEntry entry) {
    HapticFeedbackService.instance.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LookReviewScreen(
          imageFile: File(entry.imagePath),
          overallScore: entry.overallScore,
          symmetryScore: entry.symmetryScore,
          skinClarityScore: entry.skinClarityScore,
          // No `?? entry.overallScore` here: a stored entry that has no eye-line
          // reading should show no eye-line row, not the headline number again.
          eyeHarmonyScore: entry.eyeHarmonyScore,
          aestheticTier: entry.aestheticTier ?? '',
          archetype: entry.archetype ?? '',
          strengths: entry.strengths ?? const [],
          summary: entry.summary,
          recommendations: entry.recommendations,
          measurements: entry.measurements,
          // The geometry goes back in with the photo: reopening a stored scan
          // shows the surface it was measured from, read from its sidecar.
          engine: entry.engine,
          engineDetail: entry.engineDetail,
          meshPath: entry.meshPath,
        ),
      ),
    );
  }

  Future<void> _switchToMealTab() async {
    if (_selectedTab == ScanTabMode.meal) return;
    HapticFeedbackService.instance.selectionFeedback();
    _resetFaceVerification();
    setState(() {
      _selectedTab = ScanTabMode.meal;
      _updateYawAnimation();
    });
    await _initializeCameraForCurrentMode(preferredDirection: CameraLensDirection.back);
  }

  Future<void> _switchToFaceTab() async {
    if (_selectedTab == ScanTabMode.face) return;
    HapticFeedbackService.instance.selectionFeedback();
    if (_showTextInput) {
      FocusScope.of(context).unfocus();
    }
    _resetFaceVerification();
    setState(() {
      _showTextInput = false;
      _selectedTab = ScanTabMode.face;
      _updateYawAnimation();
    });
    await _initializeCameraForCurrentMode(preferredDirection: CameraLensDirection.front);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final statusBarHeight = MediaQuery.of(context).padding.top;
    final topPadding = statusBarHeight + 10.0;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final navBarBottom = bottomInset > 0 ? (bottomInset + 4.0) : 16.0;
    final bottomPadding = 68.0 + navBarBottom + 6.0;

    return Scaffold(
      backgroundColor: isDark ? Colors.black : theme.scaffoldBackgroundColor,
      body: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: topPadding,
          left: 16,
          right: 16,
          bottom: bottomPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Live Camera Scanner Viewfinder Card (Maximized viewport area)
            _buildCameraViewfinder(context, isDark),
            const SizedBox(height: 5),

            // 2. Captured Photo Strip (if any)
            if (_capturedImages.isNotEmpty) ...[
              _buildCapturedImagesStrip(isDark),
              const SizedBox(height: 5),
            ],

            // 3. Text Note Input (Meal Mode only)
            if (_selectedTab == ScanTabMode.meal && _showTextInput) ...[
              _buildTextInputField(isDark),
              const SizedBox(height: 5),
            ],

            // 4. Primary Camera Action Controls Bar
            _buildCameraActionControls(isDark),
            const SizedBox(height: 5),

            // 5. Analyze Button (Meal Mode only when input ready)
            if (_selectedTab == ScanTabMode.meal &&
                (_capturedImages.isNotEmpty || _textController.text.trim().isNotEmpty)) ...[
              _buildAnalyzeButton(isDark),
              const SizedBox(height: 8),
            ],

            // 6. Segmented Tab Switch [ Meal | Face ]
            _buildTabSelector(isDark),
            const SizedBox(height: 5),

            // 7. Collapsible History Tray (Food Scans / Face Scans)
            _buildCollapsibleHistoryTray(context, isDark),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraViewfinder(BuildContext context, bool isDark) {
    final screenHeight = MediaQuery.of(context).size.height;
    final statusBarHeight = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final navBarBottom = bottomInset > 0 ? (bottomInset + 4.0) : 16.0;
    final topPadding = statusBarHeight + 10.0;
    final bottomPadding = 68.0 + navBarBottom + 6.0;

    final isExpanded = _selectedTab == ScanTabMode.meal
        ? _isMealViewAllExpanded
        : _isFaceViewAllExpanded;
    // The face branch reads the scan history service directly, so it must
    // rebuild when that service changes or the height goes stale.
    return ListenableBuilder(
      listenable: LookPhotoService.instance,
      builder: (context, _) {
        final hasEntries = _selectedTab == ScanTabMode.meal
            ? _foodScans.isNotEmpty
            : LookPhotoService.instance.allEntries.isNotEmpty;
        final nonCameraBudget = isExpanded
            ? (hasEntries ? 320.0 : 154.0)
            : (hasEntries ? 154.0 : 60.0);
        final availableHeight =
            screenHeight - topPadding - bottomPadding - nonCameraBudget;
        final viewfinderHeight = availableHeight.clamp(280.0, screenHeight);

        return AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: viewfinderHeight,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.black.withValues(alpha: 0.10),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(31.5),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (!_cameraPermission.isGranted)
                  _buildCameraFallback(isDark)
                else if (!_isCameraInitialized || _cameraController == null)
                  _buildCameraLoading(isDark)
                else
                  _buildLiveCameraFeed(isDark),

                // Barcode Detection Pill (Meal Mode)
                if (_selectedTab == ScanTabMode.meal &&
                    _detectedBarcode != null)
                  Positioned(
                    bottom: 12,
                    left: 12,
                    right: 12,
                    child: _buildBarcodeDetectedBanner(isDark),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCameraLoading(bool isDark) {
    return Container(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(
              strokeWidth: 2.0,
              color: Colors.white70,
            ),
            if (_cameraErrorMessage != null) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _cameraErrorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLiveCameraFeed(bool isDark) {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return _buildCameraLoading(isDark);
    }

    if (controller.value.hasError) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          controller.value.errorDescription ?? 'The camera has stopped. Please retry.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final previewSize = controller.value.previewSize;
        if (previewSize == null) return _buildCameraLoading(isDark);

        final previewAspectRatio = previewSize.width / previewSize.height;
        final screenAspectRatio = constraints.maxHeight / constraints.maxWidth;
        final double scale = screenAspectRatio > previewAspectRatio
            ? screenAspectRatio / previewAspectRatio
            : previewAspectRatio / screenAspectRatio;

        final Widget preview = ClipRect(
          child: OverflowBox(
            maxWidth: constraints.maxWidth * scale,
            maxHeight: constraints.maxHeight * scale,
            child: CameraPreview(controller),
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            preview,

            if (_selectedTab == ScanTabMode.face) ...[
              // Face framing guide circle
              CustomPaint(
                painter: MinimalCircularFaceGuidePainter(
                  breatheValue: _yawSweepController.value,
                  progress: _isFaceHoldingStill ? _faceHoldStillProgress : 0.0,
                  activeStep: _getActiveFaceStepIndex(),
                  completedSteps: _faceCompletedSteps,
                  isAnalyzing: _geminiFacePhase == GeminiVerificationPhase.uploading,
                ),
              ),

              // Gemini Avatar Capsule Slider HUD Overlay
              if (_faceScanMode == FaceScanCaptureMode.full180)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 22,
                  child: GeminiAvatarSliderOverlay(
                    phase: _geminiFacePhase,
                    normalizedYaw: _latestTracking?.normalizedYaw ?? 0.0,
                    isTargetReached: _isFaceTargetReached,
                    isHoldingStill: _isFaceHoldingStill,
                    isStepVerified: _isFaceStepVerified,
                    holdStillProgress: _faceHoldStillProgress,
                  ),
                ),

              // Top Guidance Status Pill
              Positioned(
                top: 20,
                left: 0,
                right: 0,
                child: Center(child: _buildFaceGuidancePill()),
              ),
            ],
          ],
        );
      },
    );
  }

  int _getActiveFaceStepIndex() {
    switch (_geminiFacePhase) {
      case GeminiVerificationPhase.ready:
        return 0;
      case GeminiVerificationPhase.turnRight:
        return 2;
      case GeminiVerificationPhase.returnCenterFromRight:
        return 0;
      case GeminiVerificationPhase.turnLeft:
        return 1;
      case GeminiVerificationPhase.returnCenterFromLeft:
        return 0;
      case GeminiVerificationPhase.uploading:
      case GeminiVerificationPhase.complete:
        return 3;
    }
  }

  Widget _buildFaceGuidancePill() {
    final String text;
    final IconData icon;
    if (_geminiFacePhase == GeminiVerificationPhase.uploading) {
      text = "Synthesizing 3D Face Scan...";
      icon = LucideIcons.sparkles;
    } else if (_isFaceHoldingStill) {
      text = "Hold still...";
      icon = LucideIcons.shield_check;
    } else if (_faceScanMode == FaceScanCaptureMode.frontOnly || _geminiFacePhase == GeminiVerificationPhase.ready) {
      text = "Center face in circle";
      icon = LucideIcons.scan_face;
    } else if (_geminiFacePhase == GeminiVerificationPhase.turnRight) {
      text = "Turn head right →";
      icon = LucideIcons.arrow_right;
    } else if (_geminiFacePhase == GeminiVerificationPhase.returnCenterFromRight) {
      text = "Re-center your head";
      icon = LucideIcons.scan_face;
    } else if (_geminiFacePhase == GeminiVerificationPhase.turnLeft) {
      text = "← Turn head left";
      icon = LucideIcons.arrow_left;
    } else if (_geminiFacePhase == GeminiVerificationPhase.returnCenterFromLeft) {
      text = "Re-center head to finish";
      icon = LucideIcons.scan_face;
    } else {
      text = "Position face in circle";
      icon = LucideIcons.scan_face;
    }

    final note = _meshCaptureNote();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white12, width: 1.0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: const Color(0xFF60A5FA)),
              const SizedBox(width: 8),
              Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
          // What the multi-view capture has actually kept, and the last thing
          // it objected to. The quality gates are silent by design — a frame is
          // admitted or refused with a named reason — so the reason is shown
          // here rather than only being discoverable after the scan.
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(
              note,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 10.5,
                height: 1.25,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// One line about the guided scan's mesh capture, or null when it has nothing
  /// to say.
  String? _meshCaptureNote() {
    if (_faceScanMode != FaceScanCaptureMode.full180) return null;

    final capture = _meshCapture;
    if (capture == null) {
      return _meshCaptureUnavailable
          ? 'No mesh model on this device — measuring the frontal frame.'
          : null;
    }
    if (!capture.isCollecting) return null;

    final kept = capture.framesKept;
    final parts = <String>[
      if (kept > 0)
        '$kept ${kept == 1 ? 'frame' : 'frames'} kept',
      '${capture.binsCovered}/${capture.targetBins} poses',
    ];
    final guidance = capture.guidance;
    if (guidance != null) parts.add(guidance);
    return parts.join(' · ');
  }

  Widget _buildCameraFallback(bool isDark) {
    return Container(
      color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardSecondaryLightMode,
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.camera_off,
              size: 44,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
            const SizedBox(height: 12),
            Text(
              'Camera Access Required',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Enable camera access in settings to scan meals and faces.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => openAppSettings(),
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? Colors.white : Colors.black,
                foregroundColor: isDark ? Colors.black : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('Open Settings'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBarcodeDetectedBanner(bool isDark) {
    final name = _detectedProduct?.name ?? _detectedBarcode ?? 'Barcode detected';
    final kcal = _detectedProduct?.calories;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white24,
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            LucideIcons.scan_barcode,
            size: 20,
            color: Colors.white,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
                if (kcal != null)
                  Text(
                    '$kcal kcal / 100g',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                      fontSize: 10.5,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _isLoggingBarcode ? null : _logDetectedBarcode,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: _isLoggingBarcode
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Text(
                      'Log',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCapturedImagesStrip(bool isDark) {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _capturedImages.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final file = _capturedImages[index];
          return Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  file,
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  onTap: () {
                    HapticFeedbackService.instance.selectionFeedback();
                    setState(() => _capturedImages.removeAt(index));
                  },
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: const BoxDecoration(
                      color: Colors.black87,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(LucideIcons.x, size: 11, color: Colors.white),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTextInputField(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? DesignConstants.summaryCardSecondaryDarkMode : DesignConstants.summaryCardSecondaryLightMode,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black12,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _textController,
              autofocus: true,
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 13.5,
              ),
              decoration: const InputDecoration(
                hintText: 'Describe meal or ingredients (optional)...',
                hintStyle: TextStyle(fontSize: 12.5, color: Colors.grey),
                border: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(LucideIcons.check, size: 18),
            onPressed: () => setState(() => _showTextInput = false),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraActionControls(bool isDark) {
    if (_selectedTab == ScanTabMode.meal) {
      return _buildMealScanControls(isDark);
    } else {
      return _buildFaceScanControls(isDark);
    }
  }

  Widget _buildMealScanControls(bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Left Action Buttons: Gallery & Flashlight
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildFrostedButton(
                icon: LucideIcons.image,
                onTap: _pickFromGallery,
                tooltip: 'Pick from Gallery',
                semanticsLabel: 'Pick meal photo from gallery',
                isDark: isDark,
              ),
              _buildFrostedButton(
                icon: _isFlashOn ? LucideIcons.zap : LucideIcons.zap_off,
                onTap: _toggleFlash,
                tooltip: _isFlashOn ? 'Flashlight: ON' : 'Flashlight: OFF',
                semanticsLabel: 'Toggle flashlight',
                isDark: isDark,
              ),
            ],
          ),
        ),

        // Center Shutter Button (64px diameter)
        GestureDetector(
          onTap: _takeShutterPhoto,
          child: Semantics(
            button: true,
            label: 'Capture meal photo',
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white38,
                  width: 3.0,
                ),
              ),
              padding: const EdgeInsets.all(4),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark ? Colors.white : DesignConstants.summaryCardDarkMode,
                ),
              ),
            ),
          ),
        ),

        // Right Action Buttons: Dual Rotating Arrows Camera Switch & Barcode Toggle
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildFrostedButton(
                iconWidget: DualRotatingArrowsIcon(
                  size: 20,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                onTap: _toggleCameraFacing,
                tooltip: 'Switch Camera',
                semanticsLabel: 'Switch between front and rear camera',
                isDark: isDark,
              ),
              _buildFrostedButton(
                icon: _detectedBarcode != null ? LucideIcons.scan_barcode : LucideIcons.barcode,
                isActive: false,
                onTap: _openBarcodeScanner,
                tooltip: _detectedBarcode != null ? 'Barcode: $_detectedBarcode' : 'Barcode Scanner',
                semanticsLabel: 'Scan barcode',
                isDark: isDark,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFaceScanControls(bool isDark) {
    final is180Mode = _faceScanMode == FaceScanCaptureMode.full180;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Left Action Buttons: Gallery & Flashlight
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildFrostedButton(
                icon: LucideIcons.image,
                onTap: _pickFromGallery,
                tooltip: 'Pick from Gallery',
                semanticsLabel: 'Pick face photo from gallery for review',
                isDark: isDark,
              ),
              _buildFrostedButton(
                icon: _isFlashOn ? LucideIcons.zap : LucideIcons.zap_off,
                onTap: _toggleFlash,
                tooltip: _isFlashOn ? 'Flashlight: ON' : 'Flashlight: OFF',
                semanticsLabel: 'Toggle flashlight',
                isDark: isDark,
              ),
            ],
          ),
        ),

        // Center Shutter Button (64px diameter)
        GestureDetector(
          onTap: (_isFaceCapturing || _isFaceAnalysisRunning)
              ? null
              : _takeShutterPhoto,
          child: Semantics(
            button: true,
            label: is180Mode
                ? 'Start 180 degree biometric face scan'
                : 'Capture single front face scan',
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (_isFaceHoldingStill)
                  SizedBox(
                    width: 72,
                    height: 72,
                    child: CircularProgressIndicator(
                      value: _faceHoldStillProgress,
                      strokeWidth: 2.6,
                      color: const Color(0xFF60A5FA),
                      backgroundColor: Colors.white12,
                    ),
                  ),
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white38,
                      width: 3.0,
                    ),
                  ),
                  padding: const EdgeInsets.all(4),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (_isFaceCapturing || _isFaceAnalysisRunning)
                          ? Colors.white24
                          : (isDark ? Colors.white : DesignConstants.summaryCardDarkMode),
                    ),
                    child: Center(
                      child: Icon(
                        LucideIcons.scan_face,
                        size: 26,
                        color: (_isFaceCapturing || _isFaceAnalysisRunning)
                            ? Colors.white70
                            : (isDark ? Colors.black87 : Colors.white),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Right Action Buttons: Camera Switch & 3D Scan Mode Toggle
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildFrostedButton(
                iconWidget: DualRotatingArrowsIcon(
                  size: 20,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                onTap: _toggleCameraFacing,
                tooltip: 'Switch Camera',
                semanticsLabel: 'Switch between front and rear camera',
                isDark: isDark,
              ),
              _buildFrostedButton(
                icon: is180Mode ? LucideIcons.rotate_3d : LucideIcons.focus,
                isActive: false,
                onTap: () {
                  HapticFeedbackService.instance.selectionFeedback();
                  setState(() {
                    _faceScanMode = is180Mode
                        ? FaceScanCaptureMode.frontOnly
                        : FaceScanCaptureMode.full180;
                    _resetFaceVerification();
                    _updateYawAnimation();
                  });
                },
                tooltip: is180Mode ? 'Mode: 180° Head Turn' : 'Mode: Single Front Scan',
                semanticsLabel: is180Mode
                    ? '180 degree head turn scan mode active. Tap to switch to single front face scan'
                    : 'Single front face scan mode active. Tap to switch to 180 degree head turn scan',
                isDark: isDark,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFrostedButton({
    IconData? icon,
    Widget? iconWidget,
    required VoidCallback onTap,
    bool isActive = false,
    String? tooltip,
    String? semanticsLabel,
    required bool isDark,
  }) {
    return Semantics(
      button: true,
      label: semanticsLabel ?? tooltip ?? '',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Tooltip(
          message: tooltip ?? '',
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: isActive
                  ? (isDark
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.black.withValues(alpha: 0.12))
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.05)),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isActive
                    ? (isDark ? Colors.white38 : Colors.black26)
                    : (isDark ? Colors.white12 : Colors.black12),
                width: 1,
              ),
            ),
            child: Center(
              child: iconWidget ??
                  (icon != null
                      ? Icon(
                          icon,
                          size: 20,
                          color: isDark ? Colors.white : Colors.black87,
                        )
                      : const SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnalyzeButton(bool isDark) {
    final count = _capturedImages.length;
    final label = count > 0 ? 'Analyze Meal ($count)' : 'Analyze Meal Note';

    return SizedBox(
      width: double.infinity,
      height: 44,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? Colors.white : DesignConstants.summaryCardDarkMode,
          foregroundColor: isDark ? Colors.black : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          elevation: 0,
        ),
        onPressed: _analyzeMeal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              LucideIcons.sparkles,
              size: 17,
              color: isDark ? Colors.black : Colors.white,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontWeight: FontWeight.w800,
                fontSize: 14.5,
                color: isDark ? Colors.black : Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabSelector(bool isDark) {
    return Container(
      height: 38,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: isDark ? DesignConstants.summaryCardSecondaryDarkMode : DesignConstants.summaryCardSecondaryLightMode,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.06),
          width: 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _buildTabItem(
              title: 'Meal',
              icon: LucideIcons.utensils,
              isSelected: _selectedTab == ScanTabMode.meal,
              isDark: isDark,
              onTap: _switchToMealTab,
            ),
          ),
          Expanded(
            child: _buildTabItem(
              title: 'Face',
              icon: LucideIcons.scan_face,
              isSelected: _selectedTab == ScanTabMode.face,
              isDark: isDark,
              onTap: _switchToFaceTab,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabItem({
    required String title,
    required IconData icon,
    required bool isSelected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.black.withValues(alpha: 0.10))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: isSelected
              ? Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.22)
                      : Colors.black.withValues(alpha: 0.18),
                  width: 1.0,
                )
              : null,
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected
                  ? (isDark ? Colors.white : Colors.black87)
                  : (isDark ? Colors.white54 : Colors.black45),
            ),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                letterSpacing: 0.2,
                color: isSelected
                    ? (isDark ? Colors.white : Colors.black87)
                    : (isDark ? Colors.white54 : Colors.black45),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCollapsibleHistoryTray(BuildContext context, bool isDark) {
    if (_selectedTab == ScanTabMode.meal) {
      return _buildFoodScansTray(context, isDark);
    } else {
      return _buildFaceScansTray(context, isDark);
    }
  }

  Widget _buildFoodScansTray(BuildContext context, bool isDark) {
    final count = _foodScans.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Tray Header Row (Always visible)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'FOOD SCANS ($count)',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: isDark ? const Color(0xFF6B7280) : const Color(0xFF9CA3AF),
              ),
            ),
            Row(
              children: [
                GestureDetector(
                  onTap: () {
                    HapticFeedbackService.instance.lightImpact();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const FoodProgressPlaceholderScreen(),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      'View All',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // Expand/Compress Toggle Button
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedbackService.instance.selectionFeedback();
                    setState(() => _isMealViewAllExpanded = !_isMealViewAllExpanded);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: _isMealViewAllExpanded
                          ? (isDark
                              ? Colors.white.withValues(alpha: 0.16)
                              : Colors.black.withValues(alpha: 0.10))
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.05)),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _isMealViewAllExpanded
                            ? (isDark ? Colors.white38 : Colors.black38)
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.08)),
                        width: 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isMealViewAllExpanded ? 'Shrink' : 'Expand',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          _isMealViewAllExpanded
                              ? LucideIcons.chevron_up
                              : LucideIcons.chevron_down,
                          size: 13,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Compact History Content
        if (count == 0)
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 260),
            crossFadeState: _isMealViewAllExpanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: SizedBox(
              height: 94,
              child: Center(
                child: Text(
                  'No Meal Scans Yet',
                  style: TextStyle(
                    fontSize: 12.0,
                    fontWeight: FontWeight.w500,
                    color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                  ),
                ),
              ),
            ),
            secondChild: const SizedBox.shrink(),
          )
        else
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 260),
            crossFadeState: _isMealViewAllExpanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: _buildExpandedFoodScansView(context, isDark, _foodScans),
            secondChild: _buildCompressedFoodScansRow(context, isDark, _foodScans),
          ),
      ],
    );
  }

  Widget _buildCompressedFoodScansRow(
    BuildContext context,
    bool isDark,
    List<_FoodScanItem> scans,
  ) {
    return SizedBox(
      height: 94,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: scans.length + (scans.length > 2 ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (index == scans.length) {
            return _buildViewAllFoodCard(context, isDark, scans.length);
          }
          return _buildFoodScanCard(context, isDark, scans[index]);
        },
      ),
    );
  }

  Widget _buildViewAllFoodCard(BuildContext context, bool isDark, int count) {
    return Material(
      color: isDark ? const Color(0xFF14171F) : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          HapticFeedbackService.instance.selectionFeedback();
          setState(() => _isMealViewAllExpanded = true);
        },
        child: Container(
          width: 84,
          height: 94,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF0EA5E9).withValues(alpha: 0.35)
                  : const Color(0xFF0284C7).withValues(alpha: 0.25),
              width: 1.0,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0EA5E9).withValues(alpha: 0.15)
                      : const Color(0xFF0284C7).withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.chevron_down,
                  size: 16,
                  color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'View All\n($count)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedFoodScansView(
    BuildContext context,
    bool isDark,
    List<_FoodScanItem> scans,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0, left: 2, right: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing all ${scans.length} meal scans · Tap to view details',
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.white60 : Colors.black54,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.76,
          ),
          itemCount: scans.length,
          itemBuilder: (context, index) {
            final scan = scans[index];
            return _buildExpandedFoodScanGridCard(context, isDark, scan);
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  foregroundColor: isDark ? Colors.white70 : Colors.black87,
                  side: BorderSide(
                    color: isDark ? Colors.white12 : Colors.black12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  HapticFeedbackService.instance.selectionFeedback();
                  setState(() => _isMealViewAllExpanded = false);
                },
                icon: const Icon(LucideIcons.chevron_up, size: 14),
                label: const Text(
                  'Compress View',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  backgroundColor: isDark
                      ? const Color(0xFF0EA5E9).withValues(alpha: 0.25)
                      : const Color(0xFF0284C7).withValues(alpha: 0.15),
                  foregroundColor: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                  elevation: 0,
                  side: BorderSide(
                    color: isDark
                        ? const Color(0xFF38BDF8).withValues(alpha: 0.3)
                        : const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  HapticFeedbackService.instance.lightImpact();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FoodProgressPlaceholderScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.history, size: 14),
                label: const Text(
                  'Full History',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildExpandedFoodScanGridCard(
    BuildContext context,
    bool isDark,
    _FoodScanItem scan,
  ) {
    final hasFile = scan.photoFile != null && scan.photoFile!.existsSync();

    return Material(
      color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardWhiteMode,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showFoodScanDetail(context, isDark, scan),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                Image.file(scan.photoFile!, fit: BoxFit.cover)
              else
                Container(
                  color: isDark ? const Color(0xFF14171F) : const Color(0xFFF3F4F6),
                  child: Center(
                    child: Icon(
                      LucideIcons.utensils,
                      size: 32,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ),

              // Top row badges: Meal type badge + Calories pill
              Positioned(
                top: 6,
                left: 6,
                right: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Text(
                          scan.mealEntry.mealType.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    ),
                    if (scan.totalCalories > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.8),
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.flame, size: 9, color: Color(0xFF38BDF8)),
                            const SizedBox(width: 3),
                            Text(
                              '${scan.totalCalories} kcal',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),

              // Bottom gradient with meal title, date, and macros
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.8),
                        Colors.black.withValues(alpha: 0.95),
                      ],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scan.mealEntry.title ?? scan.mealEntry.mealType,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${DateFormat.MMMd().format(scan.mealEntry.consumedAt)} · P:${scan.totalProtein.toStringAsFixed(0)}g C:${scan.totalCarbs.toStringAsFixed(0)}g F:${scan.totalFat.toStringAsFixed(0)}g',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 9,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFaceScansTray(BuildContext context, bool isDark) {
    return ListenableBuilder(
      listenable: LookPhotoService.instance,
      builder: (context, _) {
        final entries = LookPhotoService.instance.allEntries;
        final count = entries.length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Tray Header Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'FACE SCANS ($count)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: isDark ? const Color(0xFF6B7280) : const Color(0xFF9CA3AF),
                  ),
                ),
                Row(
                  children: [
                    // Link to open dedicated full progress & exercises gallery
                    GestureDetector(
                      onTap: () {
                        HapticFeedbackService.instance.lightImpact();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const FaceProgressGalleryScreen(),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Text(
                          'View All',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Expand/Compress Toggle Button ('View All' / 'Compress')
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedbackService.instance.selectionFeedback();
                        setState(() => _isFaceViewAllExpanded = !_isFaceViewAllExpanded);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: _isFaceViewAllExpanded
                              ? (isDark
                                  ? Colors.white.withValues(alpha: 0.16)
                                  : Colors.black.withValues(alpha: 0.10))
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.05)),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _isFaceViewAllExpanded
                                ? (isDark ? Colors.white38 : Colors.black38)
                                : (isDark
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.08)),
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _isFaceViewAllExpanded ? 'Shrink' : 'Expand',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              _isFaceViewAllExpanded
                                  ? LucideIcons.chevron_up
                                  : LucideIcons.chevron_down,
                              size: 13,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Compact History Content
            if (count == 0)
              AnimatedCrossFade(
                duration: const Duration(milliseconds: 260),
                crossFadeState: _isFaceViewAllExpanded
                    ? CrossFadeState.showFirst
                    : CrossFadeState.showSecond,
                firstChild: SizedBox(
                  height: 94,
                  child: Center(
                    child: Text(
                      'No Face Scans Yet',
                      style: TextStyle(
                        fontSize: 12.0,
                        fontWeight: FontWeight.w500,
                        color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                      ),
                    ),
                  ),
                ),
                secondChild: const SizedBox.shrink(),
              )
            else
              AnimatedCrossFade(
                duration: const Duration(milliseconds: 260),
                crossFadeState: _isFaceViewAllExpanded
                    ? CrossFadeState.showFirst
                    : CrossFadeState.showSecond,
                firstChild: _buildExpandedFaceScansView(context, isDark, entries),
                secondChild: _buildCompressedFaceScansRow(context, isDark, entries),
              ),
          ],
        );
      },
    );
  }

  Widget _buildCompressedFaceScansRow(
    BuildContext context,
    bool isDark,
    List<LookPhotoEntry> entries,
  ) {
    return SizedBox(
      height: 94,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: entries.length + (entries.length > 2 ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (index == entries.length) {
            return _buildViewAllCard(context, isDark, entries.length);
          }
          return _buildFaceScanCard(context, isDark, entries[index]);
        },
      ),
    );
  }

  Widget _buildViewAllCard(BuildContext context, bool isDark, int count) {
    return Material(
      color: isDark ? const Color(0xFF14171F) : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          HapticFeedbackService.instance.selectionFeedback();
          setState(() => _isFaceViewAllExpanded = true);
        },
        child: Container(
          width: 84,
          height: 94,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF8B5CF6).withValues(alpha: 0.35)
                  : const Color(0xFF7C3AED).withValues(alpha: 0.25),
              width: 1.0,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF8B5CF6).withValues(alpha: 0.15)
                      : const Color(0xFF7C3AED).withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  LucideIcons.chevron_down,
                  size: 16,
                  color: isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'View All\n($count)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedFaceScansView(
    BuildContext context,
    bool isDark,
    List<LookPhotoEntry> entries,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0, left: 2, right: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing all ${entries.length} scans · Tap to view report',
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.white60 : Colors.black54,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.76,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            return _buildExpandedFaceScanGridCard(context, isDark, entry);
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  foregroundColor: isDark ? Colors.white70 : Colors.black87,
                  side: BorderSide(
                    color: isDark ? Colors.white12 : Colors.black12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  HapticFeedbackService.instance.selectionFeedback();
                  setState(() => _isFaceViewAllExpanded = false);
                },
                icon: const Icon(LucideIcons.chevron_up, size: 14),
                label: const Text(
                  'Compress View',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  backgroundColor: isDark
                      ? const Color(0xFF7C3AED).withValues(alpha: 0.25)
                      : const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                  foregroundColor: isDark ? const Color(0xFFA78BFA) : const Color(0xFF6D28D9),
                  elevation: 0,
                  side: BorderSide(
                    color: isDark
                        ? const Color(0xFFA78BFA).withValues(alpha: 0.3)
                        : const Color(0xFF7C3AED).withValues(alpha: 0.3),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  HapticFeedbackService.instance.lightImpact();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FaceProgressGalleryScreen(),
                    ),
                  );
                },
                icon: const Icon(LucideIcons.sparkles, size: 14),
                label: const Text(
                  'The Lab & Stats',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildExpandedFaceScanGridCard(
    BuildContext context,
    bool isDark,
    LookPhotoEntry entry,
  ) {
    final file = File(entry.imagePath);
    final hasFile = file.existsSync();

    return Material(
      color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardWhiteMode,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openLookReview(context, entry),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                Image.file(file, fit: BoxFit.cover)
              else
                Container(
                  color: isDark ? const Color(0xFF14171F) : const Color(0xFFF3F4F6),
                  child: Center(
                    child: Icon(
                      LucideIcons.scan_face,
                      size: 32,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ),

              // Top row badges: Archetype chip + Score pill
              Positioned(
                top: 6,
                left: 6,
                right: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (entry.archetype != null && entry.archetype!.isNotEmpty)
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.75),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Text(
                            entry.archetype!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFF8B5CF6).withValues(alpha: 0.6),
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.sparkles, size: 9, color: Color(0xFFA78BFA)),
                          const SizedBox(width: 3),
                          Text(
                            entry.overallScore.toStringAsFixed(1),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Bottom gradient with date and metrics
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.8),
                        Colors.black.withValues(alpha: 0.95),
                      ],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        DateFormat.yMMMd().format(entry.createdAt),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        // The Jaw reading that used to sit in this summary line is
                        // gone with the jawline score itself — it was a face-box ÷
                        // eye-spacing ratio, not a jaw measurement.
                        'Sym: ${entry.symmetryScore?.toStringAsFixed(1) ?? '--'} · Dermal: ${entry.skinClarityScore?.toStringAsFixed(1) ?? '--'}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 9,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }


  Widget _buildFoodScanCard(BuildContext context, bool isDark, _FoodScanItem scan) {
    final hasFile = scan.photoFile != null && scan.photoFile!.existsSync();

    return Material(
      color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardWhiteMode,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _showFoodScanDetail(context, isDark, scan),
        child: Container(
          width: 98,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    scan.photoFile!,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Center(
                  child: Icon(
                    LucideIcons.utensils,
                    size: 20,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                ),
              if (scan.totalCalories > 0)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.8),
                        width: 1.0,
                      ),
                    ),
                    child: Text(
                      '${scan.totalCalories} kcal',
                      style: const TextStyle(
                        color: Color(0xFF38BDF8),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 38,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.9),
                      ],
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  alignment: Alignment.bottomLeft,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scan.mealEntry.title ?? scan.mealEntry.mealType,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        DateFormat.MMMd().format(scan.mealEntry.consumedAt),
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 8.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFaceScanCard(BuildContext context, bool isDark, LookPhotoEntry entry) {
    final file = File(entry.imagePath);
    final hasFile = file.existsSync();

    return Material(
      color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardWhiteMode,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openLookReview(context, entry),
        child: Container(
          width: 98,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(file, fit: BoxFit.cover),
                )
              else
                Center(
                  child: Icon(
                    LucideIcons.camera,
                    size: 20,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                ),
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: Colors.white24,
                      width: 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.sparkles, size: 8, color: Colors.white),
                      const SizedBox(width: 2),
                      Text(
                        entry.overallScore.toStringAsFixed(1),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 32,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.85),
                      ],
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    DateFormat.MMMd().format(entry.createdAt),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }



  void _showFoodScanDetail(
    BuildContext context,
    bool isDark,
    _FoodScanItem scan,
  ) {
    HapticFeedbackService.instance.lightImpact();
    final hasFile = scan.photoFile != null && scan.photoFile!.existsSync();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (bottomSheetContext) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75,
          ),
          decoration: BoxDecoration(
            color: isDark ? DesignConstants.summaryCardDarkMode : DesignConstants.summaryCardWhiteMode,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 8),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black26,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (hasFile)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SizedBox(
                            width: double.infinity,
                            height: 180,
                            child: Image.file(
                              scan.photoFile!,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  scan.mealEntry.title ?? 'Meal Scan',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  DateFormat.yMMMd().add_jm().format(scan.mealEntry.consumedAt),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (scan.totalCalories > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                                ),
                              ),
                              child: Text(
                                '${scan.totalCalories} kcal',
                                style: const TextStyle(
                                  color: Color(0xFF38BDF8),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (scan.totalProtein > 0 || scan.totalCarbs > 0 || scan.totalFat > 0) ...[
                        Row(
                          children: [
                            _buildMacroChip('Protein', '${scan.totalProtein.toStringAsFixed(1)}g', const Color(0xFF3897F0), isDark),
                            const SizedBox(width: 8),
                            _buildMacroChip('Carbs', '${scan.totalCarbs.toStringAsFixed(1)}g', const Color(0xFF10B981), isDark),
                            const SizedBox(width: 8),
                            _buildMacroChip('Fat', '${scan.totalFat.toStringAsFixed(1)}g', const Color(0xFFF59E0B), isDark),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (scan.items.isNotEmpty) ...[
                        const Text(
                          'Recognized Items',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        ...scan.items.map((t) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(t.item.name, style: const TextStyle(fontSize: 13)),
                                  Text('${t.entry.quantityInGrams}g', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                                ],
                              ),
                            )),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMacroChip(String label, String value, Color color, bool isDark) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.12 : 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Column(
          children: [
            Text(value, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}
