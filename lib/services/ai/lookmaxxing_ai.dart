// lib/services/ai/lookmaxxing_ai.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../features/looksmaxing/domain/models/face_scan_result.dart';
import '../ai_matching_language_service.dart';
import '../ai_meal_validation.dart';
import '../ai_service.dart';
import 'coach_context_builder.dart';
import 'on_device/lookmaxxing_on_device_engine.dart';

typedef ProgressCallback = void Function(
    String status, int progress, String statusMessage);

/// Exception thrown when biometric validation fails to detect a valid human face
/// with essential facial landmarks in the capture frame.
class FaceNotDetectedException implements Exception {
  final String message;
  const FaceNotDetectedException([
    this.message = 'No face detected. Please ensure your face is well-lit and aligned inside the frame.',
  ]);

  @override
  String toString() => message;
}

/// Core unified AI interface defining all Look Maxxing intelligence capabilities:
/// Biometric Face Scan, Context-Aware Coach, and Multimodal Meal Analysis.
abstract class LookMaxxingAI {
  /// Analyzes a facial photo sequence across multiple angles (frontal, lateral, profiles).
  ///
  /// [meshScan] is the guided capture's multi-view reconstruction, when one was
  /// built. Supplying it makes the on-device engine measure the geometry instead
  /// of the frontal frame; leaving it out keeps the single-frame behaviour.
  Future<Map<String, dynamic>> analyzeFace({
    required File frontImage,
    File? slightLeftImage,
    File? leftProfileImage,
    File? slightRightImage,
    File? rightProfileImage,
    FaceScanResult? meshScan,
    ProgressCallback? onProgress,
  });

  /// Consults the personalized AI Coach with runtime contextual telemetry.
  Future<String> consultCoach({
    required String query,
    required CoachContext context,
  });

  /// Analyzes meal photos for food segmentation and macro decomposition.
  Future<AiMealCandidate> analyzeMeal({
    required List<File> images,
    String? textPrompt,
    AiMatchingContext? matchingContext,
    String? languageCode,
  });
}

/// Central orchestrator implementing [LookMaxxingAI].
///
/// Dispatches requests to the native on-device model ([LookMaxxingOnDeviceEngine])
/// or external Bring-Your-Own-Key (BYOK) providers via [AiService].
class LookMaxxingAIService implements LookMaxxingAI {
  LookMaxxingAIService._();
  static final LookMaxxingAIService instance = LookMaxxingAIService._();

  @override
  Future<Map<String, dynamic>> analyzeFace({
    required File frontImage,
    File? slightLeftImage,
    File? leftProfileImage,
    File? slightRightImage,
    File? rightProfileImage,
    FaceScanResult? meshScan,
    ProgressCallback? onProgress,
  }) async {
    onProgress?.call('initiating', 15, 'Initializing biometric face scan...');

    final selectedProvider = await AiService.instance.getSelectedProvider();

    // 1. Native On-Device Engine (Primary default)
    if (selectedProvider == AiProvider.lookMaxxingNative) {
      onProgress?.call('neural_mesh', 50, 'Evaluating biometric landmarks on-device...');
      final result = await LookMaxxingOnDeviceEngine.instance.analyzeFace(
        frontImage: frontImage,
        slightLeftImage: slightLeftImage,
        leftProfileImage: leftProfileImage,
        slightRightImage: slightRightImage,
        rightProfileImage: rightProfileImage,
        meshScan: meshScan,
      );
      onProgress?.call('complete', 100, 'Biometric evaluation complete.');
      return result;
    }

    // 2. External BYOK Engine with On-Device Fallback
    try {
      final apiKey = await AiService.instance.getApiKey(selectedProvider);
      if (apiKey == null || apiKey.isEmpty) {
        debugPrint(
            '[LookMaxxingAIService] No API key for ${selectedProvider.name}, defaulting to on-device engine.');
        return await LookMaxxingOnDeviceEngine.instance.analyzeFace(
          frontImage: frontImage,
          slightLeftImage: slightLeftImage,
          leftProfileImage: leftProfileImage,
          slightRightImage: slightRightImage,
          rightProfileImage: rightProfileImage,
          meshScan: meshScan,
        );
      }

      onProgress?.call('cloud_analysis', 45, 'Streaming frames to ${selectedProvider.name}...');
      final additional = <File>[
        if (slightLeftImage != null) slightLeftImage,
        if (slightRightImage != null) slightRightImage,
        if (rightProfileImage != null) rightProfileImage,
      ];

      final cloudResult = await AiService.instance.analyzeLookPhoto(
        frontImage,
        leftImage: leftProfileImage ?? slightLeftImage,
        rightImage: rightProfileImage ?? slightRightImage,
        additionalImages: additional.isNotEmpty ? additional : null,
      );

      final isFace = cloudResult['isFaceDetected'] as bool? ?? false;
      if (!isFace) {
        throw FaceNotDetectedException(
          cloudResult['summary'] as String? ??
              'No face detected. Please ensure your face is well-lit and aligned inside the frame.',
        );
      }

      // Attach canonical on-device 3D geometric measurements if not populated
      if (cloudResult['measurements'] == null ||
          (cloudResult['measurements'] as Map).isEmpty) {
        final onDeviceFallback =
            await LookMaxxingOnDeviceEngine.instance.analyzeFace(
          frontImage: frontImage,
          meshScan: meshScan,
        );
        cloudResult['measurements'] = onDeviceFallback['measurements'];
      }

      onProgress?.call('complete', 100, 'Biometric evaluation complete.');
      return cloudResult;
    } on FaceNotDetectedException {
      // Re-throw immediately: NEVER fabricate fake scores when no face is detected!
      rethrow;
    } on AiKeyMissingException {
      // Re-throw: the capture screens key their "configure a key" dialog off
      // this, and a silent on-device fallback would hide a missing key forever.
      rethrow;
    } catch (e) {
      debugPrint(
          '[LookMaxxingAIService] BYOK provider error: $e. Falling back to on-device engine.');
      onProgress?.call('local_fallback', 70, 'Running on-device neural fallback...');
          final fallbackResult =
              await LookMaxxingOnDeviceEngine.instance.analyzeFace(
        frontImage: frontImage,
        slightLeftImage: slightLeftImage,
        leftProfileImage: leftProfileImage,
        slightRightImage: slightRightImage,
        rightProfileImage: rightProfileImage,
        meshScan: meshScan,
      );
      onProgress?.call('complete', 100, 'Biometric evaluation complete.');
      return fallbackResult;
    }
  }

  @override
  Future<String> consultCoach({
    required String query,
    required CoachContext context,
  }) {
    // Coaching is served by the on-device guideline engine for every selected
    // provider. There is no external model call on this path — the previous
    // "BYOK" branch fetched an API key and then ignored it, which implied a
    // provider call that never happened. Provider choice still governs face and
    // meal analysis, which do reach the configured model.
    return LookMaxxingOnDeviceEngine.instance.consultCoach(
      query: query,
      context: context,
    );
  }

  @override
  Future<AiMealCandidate> analyzeMeal({
    required List<File> images,
    String? textPrompt,
    AiMatchingContext? matchingContext,
    String? languageCode,
  }) {
    // No fabricated candidate on failure. This used to return a canned
    // "Balanced Nutrition Meal / 350 g / confidence 0.95" for every error —
    // a bad key, a timeout, a 429 — and that candidate went straight into the
    // diary as a real entry. A failed analysis has to reach the capture screen
    // so the user can retry or log the meal by hand.
    return AiService.instance.analyzeImages(
      images,
      textHint: textPrompt,
      matchingContext: matchingContext,
      languageCode: languageCode,
    );
  }
}
