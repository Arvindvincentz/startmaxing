// lib/features/looksmaxing/presentation/add_look_photo_screen.dart

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../services/ai_service.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../../../widgets/common/dual_rotating_arrows_icon.dart';
import '../../settings/presentation/ai_settings_screen.dart';
import '../../../../services/ai/lookmaxxing_ai.dart';
import '../../../../services/ai/on_device/lookmaxxing_on_device_engine.dart';
import '../data/face_3d_scan_service.dart';
import 'look_review_screen.dart';
import 'services/live_face_detector_service.dart';
import 'widgets/gemini_avatar_slider_overlay.dart';
import 'widgets/gemini_avatar_face_scanner.dart';

enum ScanAngleStep { front, left, right, analyzing }

class AddLookPhotoScreen extends StatefulWidget {
  final bool singleFrontOnly;
  const AddLookPhotoScreen({super.key, this.singleFrontOnly = false});

  @override
  State<AddLookPhotoScreen> createState() => _AddLookPhotoScreenState();
}

class _AddLookPhotoScreenState extends State<AddLookPhotoScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // --- Camera & ML Kit Stream State ---
  List<CameraDescription> _availableCameras = [];
  CameraController? _cameraController;
  int _selectedCameraIndex = 0;
  bool _isCameraInitializing = true;
  String? _cameraErrorMessage;
  bool _isStreaming = false;
  bool _isCapturing = false;
  bool _isProcessingFaceFrame = false;
  int _lastFaceFrameMs = 0;

  // --- Real-time ML Kit Face Detector ---
  LiveFaceDetectorService? _faceDetector;
  FaceTrackingResult? _latestTracking;

  // --- Gemini Avatar Verification State Machine ---
  late GeminiVerificationPhase _phase;
  bool _isTargetReached = false;
  bool _isHoldingStill = false;
  bool _isStepVerified = false;
  double _holdStillProgress = 0.0;
  DateTime? _holdStartTime;
  Timer? _holdStillTicker;

  // --- 3D Scan Photos (Front, Left, Right) ---
  File? _frontImage;
  File? _leftImage;
  File? _rightImage;
  final Set<int> _completedSteps = {}; // 0: FRONT, 1: LEFT, 2: RIGHT

  // --- Animation Controllers ---
  late final AnimationController _breatheController;
  late final AnimationController _shutterFlashController;

  // --- Server Analysis Status & Timer ---
  Timer? _analysisPhaseTimer;
  int _analysisPhaseIndex = 0;
  String? _serverStatusMessage;

  static const List<String> _analysisPhases = [
    "RECONSTRUCTING 3D FACIAL GEOMETRY...",
    "CALCULATING MIDLINE SYMMETRY & PROPORTIONS...",
    "MEASURING JAWLINE & GONIAL ANGLE...",
    "EVALUATING FACIAL THIRDS & HARMONY...",
    "FINALIZING 3D BIOMETRIC REPORT...",
  ];

  static const Color _accentColor = Colors.white;
  static const Color _darkBg = Colors.black;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _phase = widget.singleFrontOnly
        ? GeminiVerificationPhase.ready
        : GeminiVerificationPhase.turnRight;

    _faceDetector = LiveFaceDetectorService();

    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);

    _shutterFlashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );

    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _holdStillTicker?.cancel();
    _analysisPhaseTimer?.cancel();
    _breatheController.dispose();
    _shutterFlashController.dispose();
    _faceDetector?.dispose();
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (_cameraController == null || !_cameraController!.value.isInitialized) {
        return;
      }
      _stopImageStreamSafe();
      _cameraController?.dispose();
      // Null the field so _startCameraController can never touch (or
      // double-dispose) this disposed instance again.
      _cameraController = null;
    } else if (state == AppLifecycleState.resumed) {
      // The controller was nulled while backgrounded, so unconditionally
      // re-init here; _startCameraController handles the null field.
      _initCamera();
    }
  }

  // ---------------------------------------------------------------------------
  // Camera Setup & Stream Management
  // ---------------------------------------------------------------------------
  Future<void> _initCamera() async {
    if (!mounted) return;
    // Re-entry guard: a rapid pause/resume while a permission prompt or
    // initialize() is in flight must not run two interleaved camera setups.
    if (_isCameraInitializing) return;
    setState(() {
      _isCameraInitializing = true;
      _cameraErrorMessage = null;
    });

    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _cameraErrorMessage = "Camera permission is required to perform 3D face scanning.";
        });
      }
      return;
    }

    try {
      _availableCameras = await availableCameras();
      if (_availableCameras.isEmpty) {
        if (mounted) {
          setState(() {
            _isCameraInitializing = false;
            _cameraErrorMessage = "No camera hardware detected on this device.";
          });
        }
        return;
      }

      int frontIndex = _availableCameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      _selectedCameraIndex = frontIndex != -1 ? frontIndex : 0;

      await _startCameraController(_availableCameras[_selectedCameraIndex]);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _cameraErrorMessage = "Camera initialization error: $e";
        });
      }
    }
  }

  Future<void> _startCameraController(CameraDescription description) async {
    await _stopImageStreamSafe();
    if (_cameraController != null) {
      await _cameraController!.dispose();
      _cameraController = null;
    }

    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    _cameraController = controller;

    try {
      await controller.initialize();
      if (!mounted) return;
      setState(() {
        _isCameraInitializing = false;
      });

      await _startImageStream();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCameraInitializing = false;
          _cameraErrorMessage = "Failed to launch camera feed: $e";
        });
      }
    }
  }

  Future<void> _startImageStream() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized || _isStreaming) {
      return;
    }
    try {
      _isStreaming = true;
      await _cameraController!.startImageStream((CameraImage image) {
        _onCameraFrame(image);
      });
    } catch (e) {
      debugPrint("[AddLookPhotoScreen] Error starting image stream: $e");
      _isStreaming = false;
    }
  }

  Future<void> _stopImageStreamSafe() async {
    if (_cameraController != null && _cameraController!.value.isInitialized && _isStreaming) {
      try {
        await _cameraController!.stopImageStream();
      } catch (e) {
        debugPrint("[AddLookPhotoScreen] Error stopping image stream: $e");
      } finally {
        _isStreaming = false;
      }
    }
  }

  Future<void> _toggleCamera() async {
    if (_availableCameras.length < 2 || _isCapturing) return;
    HapticFeedbackService.instance.lightImpact();

    _selectedCameraIndex = (_selectedCameraIndex + 1) % _availableCameras.length;
    setState(() => _isCameraInitializing = true);
    await _startCameraController(_availableCameras[_selectedCameraIndex]);
  }

  // ---------------------------------------------------------------------------
  // Live Frame Telemetry & Gemini Avatar Verification Engine
  // ---------------------------------------------------------------------------
  void _onCameraFrame(CameraImage image) async {
    if (_isCapturing || _isStepVerified || _phase == GeminiVerificationPhase.uploading) {
      return;
    }

    // 135ms frame decimator (~7.4 FPS) prevents ML Kit call pileups, mirroring
    // the gate ScanHubScreen uses for its live face stream.
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastFaceFrameMs < 135) {
      return;
    }
    if (_isProcessingFaceFrame) {
      return;
    }
    _isProcessingFaceFrame = true;
    _lastFaceFrameMs = nowMs;

    try {
      final camera = _availableCameras[_selectedCameraIndex];
      final result = await _faceDetector?.processImage(image, camera);

      if (!mounted || result == null) return;

      setState(() {
        _latestTracking = result;
      });

      if (!result.isFaceDetected) {
        _resetHoldStill();
        return;
      }

      _evaluatePoseForCurrentPhase(result);
    } catch (e) {
      debugPrint("[AddLookPhotoScreen] Frame processing error: $e");
    } finally {
      _isProcessingFaceFrame = false;
    }
  }

  void _evaluatePoseForCurrentPhase(FaceTrackingResult tracking) {
    if (_isCapturing || _isStepVerified) return;

    switch (_phase) {
      case GeminiVerificationPhase.turnRight:
        // Physical head rotated right: yaw >= 17° or normalizedYaw >= 0.55
        if (tracking.headYaw >= 17.0 || tracking.normalizedYaw >= 0.55) {
          _isTargetReached = true;
          _startOrUpdateHoldStill(
            targetDurationMs: 650,
            onVerified: () => _handleAngleVerified(ScanAngleStep.right),
          );
        } else {
          _resetHoldStill();
        }
        break;

      case GeminiVerificationPhase.returnCenterFromRight:
        // Returning back to center: yaw within ±8° and centered
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isTargetReached = true;
          _startOrUpdateHoldStill(
            targetDurationMs: 500,
            onVerified: () => _handleAngleVerified(ScanAngleStep.front),
          );
        } else {
          _resetHoldStill();
        }
        break;

      case GeminiVerificationPhase.turnLeft:
        // Physical head rotated left: yaw <= -17° or normalizedYaw <= -0.55
        if (tracking.headYaw <= -17.0 || tracking.normalizedYaw <= -0.55) {
          _isTargetReached = true;
          _startOrUpdateHoldStill(
            targetDurationMs: 650,
            onVerified: () => _handleAngleVerified(ScanAngleStep.left),
          );
        } else {
          _resetHoldStill();
        }
        break;

      case GeminiVerificationPhase.returnCenterFromLeft:
        // Returning back to center after left turn: yaw within ±8° and centered
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isTargetReached = true;
          _startOrUpdateHoldStill(
            targetDurationMs: 500,
            onVerified: () => _handleReturnCenterComplete(),
          );
        } else {
          _resetHoldStill();
        }
        break;

      case GeminiVerificationPhase.ready:
        // Single front only mode: centered alignment
        if (tracking.headYaw.abs() <= 8.5 && tracking.isCentered) {
          _isTargetReached = true;
          _startOrUpdateHoldStill(
            targetDurationMs: 600,
            onVerified: () => _handleAngleVerified(ScanAngleStep.front),
          );
        } else {
          _resetHoldStill();
        }
        break;

      default:
        break;
    }
  }

  void _startOrUpdateHoldStill({
    required int targetDurationMs,
    required VoidCallback onVerified,
  }) {
    if (!_isHoldingStill) {
      _isHoldingStill = true;
      _holdStartTime = DateTime.now();
      _holdStillTicker?.cancel();

      _holdStillTicker = Timer.periodic(const Duration(milliseconds: 30), (timer) {
        if (!mounted || !_isHoldingStill || _holdStartTime == null) {
          timer.cancel();
          return;
        }

        final elapsed = DateTime.now().difference(_holdStartTime!).inMilliseconds;
        final progress = (elapsed / targetDurationMs).clamp(0.0, 1.0);

        setState(() {
          _holdStillProgress = progress;
        });

        if (elapsed >= targetDurationMs) {
          timer.cancel();
          _isHoldingStill = false;
          onVerified();
        }
      });
    }
  }

  void _resetHoldStill() {
    if (_isHoldingStill || _isTargetReached) {
      _isHoldingStill = false;
      _isTargetReached = false;
      _holdStartTime = null;
      _holdStillTicker?.cancel();
      if (mounted) {
        setState(() {
          _holdStillProgress = 0.0;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Photo Auto-Capture at Angle Lock
  // ---------------------------------------------------------------------------
  Future<void> _handleAngleVerified(ScanAngleStep step) async {
    if (_isCapturing || _cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }

    _holdStillTicker?.cancel();
    setState(() {
      _isStepVerified = true;
      _isHoldingStill = false;
      _isCapturing = true;
    });

    HapticFeedbackService.instance.confirmationFeedback();
    _shutterFlashController.forward(from: 0.0);

    try {
      await _stopImageStreamSafe();

      final XFile photo = await _cameraController!.takePicture();
      final File file = File(photo.path);

      if (!mounted) return;

      if (step == ScanAngleStep.right) {
        _rightImage = file;
        _completedSteps.add(2);
      } else if (step == ScanAngleStep.front) {
        _frontImage = file;
        _completedSteps.add(0);
      } else if (step == ScanAngleStep.left) {
        _leftImage = file;
        _completedSteps.add(1);
      }

      // Visual pause so user sees the verified checkmark
      await Future.delayed(const Duration(milliseconds: 420));
      if (!mounted) return;

      if (widget.singleFrontOnly) {
        _startAnalysisFlow();
        return;
      }

      // Advance state machine
      if (step == ScanAngleStep.right) {
        setState(() {
          _phase = GeminiVerificationPhase.returnCenterFromRight;
          _isStepVerified = false;
          _isTargetReached = false;
          _holdStillProgress = 0.0;
          _isCapturing = false;
        });
        await _startImageStream();
      } else if (step == ScanAngleStep.front) {
        setState(() {
          _phase = GeminiVerificationPhase.turnLeft;
          _isStepVerified = false;
          _isTargetReached = false;
          _holdStillProgress = 0.0;
          _isCapturing = false;
        });
        await _startImageStream();
      } else if (step == ScanAngleStep.left) {
        setState(() {
          _phase = GeminiVerificationPhase.returnCenterFromLeft;
          _isStepVerified = false;
          _isTargetReached = false;
          _holdStillProgress = 0.0;
          _isCapturing = false;
        });
        await _startImageStream();
      }
    } catch (e) {
      debugPrint("[AddLookPhotoScreen] Auto-capture error: $e");
      if (mounted) {
        setState(() {
          _isCapturing = false;
          _isStepVerified = false;
          _holdStillProgress = 0.0;
        });
        await _startImageStream();
      }
    }
  }

  Future<void> _handleReturnCenterComplete() async {
    _holdStillTicker?.cancel();
    setState(() {
      _isStepVerified = true;
      _isHoldingStill = false;
    });

    HapticFeedbackService.instance.confirmationFeedback();

    await Future.delayed(const Duration(milliseconds: 380));
    if (!mounted) return;

    _startAnalysisFlow();
  }

  // Manual capture button fallback for any angle
  Future<void> _triggerManualShutter() async {
    if (_isCapturing || _cameraController == null || !_cameraController!.value.isInitialized) {
      return;
    }

    ScanAngleStep currentStep;
    switch (_phase) {
      case GeminiVerificationPhase.turnRight:
        currentStep = ScanAngleStep.right;
        break;
      case GeminiVerificationPhase.returnCenterFromRight:
        currentStep = ScanAngleStep.front;
        break;
      case GeminiVerificationPhase.turnLeft:
        currentStep = ScanAngleStep.left;
        break;
      case GeminiVerificationPhase.returnCenterFromLeft:
        _handleReturnCenterComplete();
        return;
      case GeminiVerificationPhase.ready:
      default:
        currentStep = ScanAngleStep.front;
        break;
    }

    await _handleAngleVerified(currentStep);
  }

  // ---------------------------------------------------------------------------
  // Biometric Analysis & Review Screen Transition
  // ---------------------------------------------------------------------------
  Future<void> _startAnalysisFlow() async {
    await _stopImageStreamSafe();

    setState(() {
      _phase = GeminiVerificationPhase.uploading;
      _isCapturing = false;
      _isStepVerified = false;
      _isHoldingStill = false;
    });

    _analysisPhaseTimer = Timer.periodic(const Duration(milliseconds: 1200), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _analysisPhaseIndex = (_analysisPhaseIndex + 1) % _analysisPhases.length;
      });
    });

    try {
      final primaryImage = _frontImage ?? _leftImage ?? _rightImage;
      if (primaryImage == null) {
        throw Exception("No captured biometric photo recorded.");
      }

      final result = await Face3dScanService.instance.execute3dFaceScan(
        frontImage: primaryImage,
        slightLeftImage: _leftImage,
        slightRightImage: _rightImage,
        onProgress: (status, progress, msg) {
          if (!mounted) return;
          setState(() {
            _serverStatusMessage = msg;
          });
        },
      );

      _analysisPhaseTimer?.cancel();
      if (!mounted) return;

      final isFace = result['isFaceDetected'] as bool? ?? true;
      if (!isFace) {
        _handleNoFaceDetected(
          result['summary'] as String? ??
              "No face detected. Please ensure your face is well-lit and aligned.",
        );
        return;
      }

      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => LookReviewScreen(
            imageFile: primaryImage,
            leftImageFile: _leftImage,
            rightImageFile: _rightImage,
            // Nullable on purpose: the review screen hides any dimension the
            // scan did not report. These used to default to the overall score,
            // which reprinted the headline number as a separate measurement.
            overallScore: (result['overallScore'] as num).toDouble(),
            symmetryScore: (result['symmetryScore'] as num?)?.toDouble(),
            skinClarityScore: (result['skinClarityScore'] as num?)?.toDouble(),
            eyeHarmonyScore: (result['eyeHarmonyScore'] as num?)?.toDouble(),
            aestheticTier: result['aestheticTier'] as String? ?? '',
            archetype: result['archetype'] as String? ?? '',
            strengths: (result['strengths'] as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .toList() ??
                const [],
            summary: result['summary'] as String? ?? '',
            recommendations: (result['recommendations'] as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .toList() ??
                const [],
            measurements: result['measurements'] as Map<String, dynamic>?,
          ),
        ),
      );

      if (saved == true && mounted) {
        Navigator.of(context).pop(true);
      } else if (mounted) {
        _resetScan();
      }
    } on FaceNotDetectedException catch (e) {
      _analysisPhaseTimer?.cancel();
      if (!mounted) return;
      _handleNoFaceDetected(e.message);
    } on AiKeyMissingException {
      _analysisPhaseTimer?.cancel();
      if (!mounted) return;
      _showKeyMissingDialog();
    } catch (e) {
      _analysisPhaseTimer?.cancel();
      if (!mounted) return;
      _showErrorFallbackDialog(e.toString());
    }
  }

  void _resetScan() {
    _holdStillTicker?.cancel();
    _analysisPhaseTimer?.cancel();
    setState(() {
      _phase = widget.singleFrontOnly
          ? GeminiVerificationPhase.ready
          : GeminiVerificationPhase.turnRight;
      _completedSteps.clear();
      _frontImage = null;
      _leftImage = null;
      _rightImage = null;
      _isCapturing = false;
      _isStepVerified = false;
      _isTargetReached = false;
      _isHoldingStill = false;
      _holdStillProgress = 0.0;
      _analysisPhaseIndex = 0;
      _serverStatusMessage = null;
    });
    _startImageStream();
  }

  Future<void> _pickFromGallery() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;

      final file = File(picked.path);
      setState(() {
        _frontImage = file;
        _completedSteps.add(0);
      });
      _startAnalysisFlow();
    } catch (e) {
      debugPrint("[AddLookPhotoScreen] Gallery pick error: $e");
    }
  }

  Future<void> _proceedWithLocalEvaluation() async {
    final primaryImage = _frontImage ?? _leftImage ?? _rightImage;
    if (primaryImage == null) return;

    setState(() {
      _phase = GeminiVerificationPhase.uploading;
    });

    try {
      final fallbackResult = await LookMaxxingOnDeviceEngine.instance.analyzeFace(
        frontImage: primaryImage,
        slightLeftImage: _leftImage,
        slightRightImage: _rightImage,
      );

      if (!mounted) return;

      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => LookReviewScreen(
            imageFile: primaryImage,
            leftImageFile: _leftImage,
            rightImageFile: _rightImage,
            overallScore: (fallbackResult['overallScore'] as num).toDouble(),
            symmetryScore: (fallbackResult['symmetryScore'] as num?)?.toDouble(),
            skinClarityScore:
                (fallbackResult['skinClarityScore'] as num?)?.toDouble(),
            eyeHarmonyScore:
                (fallbackResult['eyeHarmonyScore'] as num?)?.toDouble(),
            aestheticTier: fallbackResult['aestheticTier'] as String? ?? '',
            archetype: fallbackResult['archetype'] as String? ?? '',
            strengths: (fallbackResult['strengths'] as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .toList() ??
                const [],
            summary: fallbackResult['summary'] as String? ?? '',
            recommendations: (fallbackResult['recommendations'] as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .toList() ??
                const [],
            measurements: fallbackResult['measurements'] as Map<String, dynamic>?,
          ),
        ),
      );

      if (mounted) Navigator.of(context).pop(true);
    } on FaceNotDetectedException catch (e) {
      if (mounted) {
        _handleNoFaceDetected(e.message);
      }
    } catch (e) {
      debugPrint("[AddLookPhotoScreen] Local evaluation failed: $e");
      // _handleNoFaceDetected resets the capture state machine (parked in
      // `uploading` here) and shows the error; skip both when already gone.
      if (mounted) {
        _handleNoFaceDetected('Analysis failed: $e');
      }
    }
  }

  void _handleNoFaceDetected(String message) {
    _resetScan();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E1F2A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Colors.white24),
        ),
        content: Row(
          children: [
            const Icon(LucideIcons.circle_alert, color: Color(0xFFF87171), size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.3),
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _showKeyMissingDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161A24),
        title: const Text("AI Key Not Configured", style: TextStyle(color: Colors.white)),
        content: const Text(
          "To use online AI multi-angle facial scoring, configure your API key in Settings.\n\nWould you like to open Settings, or use local evaluation for this scan?",
          style: TextStyle(color: Colors.white70, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _proceedWithLocalEvaluation();
            },
            child: const Text("Local Evaluation", style: TextStyle(color: _accentColor)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _accentColor,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AiSettingsScreen()),
              );
            },
            child: const Text("Open Settings", style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  void _showErrorFallbackDialog(String error) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161A24),
        title: const Text("Analysis Note", style: TextStyle(color: Colors.white)),
        content: Text(
          "Online evaluation unavailable ($error).\n\nProceed with on-device biometric scoring?",
          style: const TextStyle(color: Colors.white70, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _startAnalysisFlow();
            },
            child: const Text("Retry", style: TextStyle(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _accentColor,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              _proceedWithLocalEvaluation();
            },
            child: const Text("Local Evaluation", style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build UI
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final containerHeight = (screenHeight * 0.52).clamp(340.0, 490.0);

    return Scaffold(
      backgroundColor: _darkBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Top Minimal Header
            _buildTopHeader(),

            // 2. Exact Gemini Avatar Hierarchy (Title & Subtitle above camera)
            _buildInstructionHeader(),

            const SizedBox(height: 10),

            // 3. Large Rounded-Rectangle Camera Viewport
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                height: containerHeight,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: _accentColor.withValues(alpha: 0.30),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(31.5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Camera Preview
                      _buildCameraViewfinder(),

                      // Circular Biometric Face Framing Ring
                      CustomPaint(
                        painter: MinimalCircularFaceGuidePainter(
                          breatheValue: _breatheController.value,
                          progress: _isHoldingStill ? _holdStillProgress : 0.0,
                          activeStep: _getActiveStepIndex(),
                          completedSteps: _completedSteps,
                          isAnalyzing: _phase == GeminiVerificationPhase.uploading,
                        ),
                      ),

                      // Gemini Avatar Horizontal Capsule Slider Overlay
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 22,
                        child: GeminiAvatarSliderOverlay(
                          phase: _phase,
                          normalizedYaw: _latestTracking?.normalizedYaw ?? 0.0,
                          isTargetReached: _isTargetReached,
                          isHoldingStill: _isHoldingStill,
                          isStepVerified: _isStepVerified,
                          holdStillProgress: _holdStillProgress,
                        ),
                      ),

                      // Shutter Flash
                      _buildShutterFlash(),
                    ],
                  ),
                ),
              ),
            ),

            const Spacer(),

            // 4. Bottom Controls / Verification Progress
            _buildBottomHud(),
          ],
        ),
      ),
    );
  }

  int _getActiveStepIndex() {
    switch (_phase) {
      case GeminiVerificationPhase.turnRight:
        return 2;
      case GeminiVerificationPhase.returnCenterFromRight:
        return 0;
      case GeminiVerificationPhase.turnLeft:
        return 1;
      case GeminiVerificationPhase.returnCenterFromLeft:
        return 0;
      case GeminiVerificationPhase.uploading:
        return 3;
      default:
        return 0;
    }
  }

  Widget _buildCameraViewfinder() {
    if (_isCameraInitializing) {
      return Container(
        color: _darkBg,
        child: const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.0,
            color: _accentColor,
          ),
        ),
      );
    }

    if (_cameraErrorMessage != null ||
        _cameraController == null ||
        !_cameraController!.value.isInitialized) {
      return Container(
        color: _darkBg,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.camera_off, color: _accentColor, size: 44),
              const SizedBox(height: 16),
              Text(
                _cameraErrorMessage ?? "Camera feed unavailable",
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _initCamera,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _accentColor,
                      side: const BorderSide(color: _accentColor),
                    ),
                    icon: const Icon(LucideIcons.refresh_cw, size: 16),
                    label: const Text("Retry"),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _pickFromGallery,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _accentColor,
                      foregroundColor: Colors.black,
                    ),
                    icon: const Icon(LucideIcons.image, size: 16),
                    label: const Text("Gallery"),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final previewSize = _cameraController!.value.previewSize;
        if (previewSize == null) return const SizedBox.shrink();

        final double scale;
        final previewAspectRatio = previewSize.width / previewSize.height;
        final screenAspectRatio = constraints.maxHeight / constraints.maxWidth;

        if (screenAspectRatio > previewAspectRatio) {
          scale = screenAspectRatio / previewAspectRatio;
        } else {
          scale = previewAspectRatio / screenAspectRatio;
        }

        final Widget preview = ClipRect(
          child: OverflowBox(
            maxWidth: constraints.maxWidth * scale,
            maxHeight: constraints.maxHeight * scale,
            child: CameraPreview(_cameraController!),
          ),
        );

        return preview;
      },
    );
  }

  Widget _buildShutterFlash() {
    return AnimatedBuilder(
      animation: _shutterFlashController,
      builder: (context, child) {
        if (_shutterFlashController.value == 0.0) return const SizedBox.shrink();
        return Container(
          color: Colors.white.withValues(alpha: (1.0 - _shutterFlashController.value) * 0.7),
        );
      },
    );
  }

  Widget _buildTopHeader() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(LucideIcons.x, color: Colors.white, size: 22),
                onPressed: () => Navigator.of(context).pop(),
              ),
              const Spacer(),
              if (_availableCameras.length > 1 && _phase != GeminiVerificationPhase.uploading)
                IconButton(
                  icon: const DualRotatingArrowsIcon(color: Colors.white70, size: 20),
                  tooltip: "Switch Camera",
                  onPressed: _toggleCamera,
                ),
              IconButton(
                icon: const Icon(LucideIcons.image, color: Colors.white70, size: 22),
                tooltip: "Upload from Gallery",
                onPressed: _pickFromGallery,
              ),
            ],
          ),
        ),

        // 3-Angle Step Indicators: CENTER, LEFT, RIGHT
        if (!widget.singleFrontOnly)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Row(
              children: [
                _buildMinimalStepPill(
                  index: 0,
                  label: "CENTER",
                  isActive: _phase == GeminiVerificationPhase.returnCenterFromRight ||
                      _phase == GeminiVerificationPhase.returnCenterFromLeft,
                ),
                const SizedBox(width: 8),
                _buildMinimalStepPill(
                  index: 1,
                  label: "LEFT",
                  isActive: _phase == GeminiVerificationPhase.turnLeft,
                ),
                const SizedBox(width: 8),
                _buildMinimalStepPill(
                  index: 2,
                  label: "RIGHT",
                  isActive: _phase == GeminiVerificationPhase.turnRight,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildInstructionHeader() {
    String title;
    String subtitle;

    switch (_phase) {
      case GeminiVerificationPhase.turnRight:
        title = "Turn your head right";
        subtitle = "Keep going until the dot turns green";
        break;
      case GeminiVerificationPhase.returnCenterFromRight:
        title = "Turn your head back to the center";
        subtitle = "Keep going until the dot turns green";
        break;
      case GeminiVerificationPhase.turnLeft:
        title = "Turn your head left";
        subtitle = "Keep going until the dot turns green";
        break;
      case GeminiVerificationPhase.returnCenterFromLeft:
        title = "Turn your head back to the center";
        subtitle = "Keep going until the dot turns green";
        break;
      case GeminiVerificationPhase.uploading:
        title = "Uploading...";
        subtitle = "This may take a few moments";
        break;
      case GeminiVerificationPhase.ready:
      default:
        title = "Look at your phone";
        subtitle = "Center your face in the circle";
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        child: Column(
          key: ValueKey('instruction_${_phase.name}'),
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: Colors.white.withValues(alpha: 0.65),
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMinimalStepPill({
    required int index,
    required String label,
    required bool isActive,
  }) {
    final isDone = _completedSteps.contains(index);

    return Expanded(
      child: Container(
        height: 28,
        decoration: BoxDecoration(
          color: isActive
              ? Colors.white.withValues(alpha: 0.18)
              : isDone
                  ? _accentColor.withValues(alpha: 0.15)
                  : Colors.black.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isActive
                ? Colors.white
                : isDone
                    ? _accentColor
                    : Colors.white12,
            width: 1.0,
          ),
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isDone) ...[
                const Icon(Icons.check, size: 12, color: _accentColor),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: isActive
                      ? Colors.white
                      : isDone
                          ? _accentColor
                          : Colors.white38,
                  fontSize: 10,
                  fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomHud() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_phase == GeminiVerificationPhase.uploading) ...[
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: _accentColor,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _serverStatusMessage ?? _analysisPhases[_analysisPhaseIndex],
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w600,
              ),
            ),
          ] else ...[
            GestureDetector(
              onTap: _isCapturing ? null : _triggerManualShutter,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_isHoldingStill)
                    SizedBox(
                      width: 72,
                      height: 72,
                      child: CircularProgressIndicator(
                        value: _holdStillProgress,
                        strokeWidth: 2.6,
                        color: const Color(0xFF60A5FA),
                        backgroundColor: Colors.white12,
                      ),
                    ),
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isCapturing
                          ? Colors.white24
                          : Colors.white,
                      border: Border.all(
                        color: Colors.white38,
                        width: 1.5,
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        LucideIcons.scan_face,
                        color: _isCapturing ? Colors.white70 : Colors.black87,
                        size: _isCapturing ? 20 : 24,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
