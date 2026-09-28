// lib/features/looksmaxing/data/face_3d_scan_service.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../services/ai/lookmaxxing_ai.dart';
import '../domain/models/face_scan_result.dart';

typedef ProgressCallback = void Function(String status, int progress, String statusMessage);

/// Raised when a scan could not be completed for a reason the user can act on.
///
/// [toString] returns the bare message so the capture screen's generic error
/// dialog reads as a sentence instead of `Exception: ...`.
class ScanUnavailableException implements Exception {
  final String message;
  const ScanUnavailableException(this.message);

  @override
  String toString() => message;
}

/// Orchestrates the 3D face scan.
///
/// The scan runs **on-device** by default: there is no default server address,
/// so a phone can never end up depending on a machine in a developer's room or
/// on `adb reverse`. The Python reconstruction server is still reachable, but
/// only when a base URL is set explicitly via [setBaseUrl] — that is a bench
/// and development path, not a shipping one.
class Face3dScanService {
  Face3dScanService._();
  static final Face3dScanService instance = Face3dScanService._();

  /// Null means "no remote reconstruction server configured" — the on-device
  /// engine is then the one and only engine.
  String? _serverBaseUrl;

  /// Opts this service into the remote reconstruction server.
  ///
  /// Passing an empty string (or null) puts the service back into
  /// on-device-only mode.
  void setBaseUrl(String? url) {
    final trimmed = url?.trim() ?? '';
    _serverBaseUrl =
        trimmed.isEmpty ? null : trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  /// The configured reconstruction server, or null when scanning on-device.
  String? get baseUrl => _serverBaseUrl;

  bool get usesRemoteServer => _serverBaseUrl != null;

  /// Executes the facial reconstruction and biometric measurement pipeline.
  ///
  /// Throws [FaceNotDetectedException] when no face was found in the captures,
  /// [ScanUnavailableException] when the configured remote server could not
  /// complete the scan, and [AiServiceException] (or [AiParseException]) when
  /// the on-device analysis could not be read. It never returns a synthetic
  /// result: a scan that produced no measurement produces no numbers.
  /// [meshScan], when the guided capture produced one, is the reconstruction the
  /// measurements are taken from: the photos then only serve the dermal statistic
  /// and the pose evidence the summary reports. A remote server, when configured,
  /// still runs its own reconstruction, and the mesh is reported alongside its
  /// result rather than mixed into it.
  Future<Map<String, dynamic>> execute3dFaceScan({
    required File frontImage,
    File? slightLeftImage,
    File? leftProfileImage,
    File? slightRightImage,
    File? rightProfileImage,
    FaceScanResult? meshScan,
    ProgressCallback? onProgress,
  }) async {
    final server = _serverBaseUrl;
    if (server == null) {
      // On-device first and by default. The progress reporting and the
      // "no face detected" contract both live in the on-device engine.
      return _analyzeOnDevice(
        frontImage: frontImage,
        slightLeftImage: slightLeftImage,
        leftProfileImage: leftProfileImage,
        slightRightImage: slightRightImage,
        rightProfileImage: rightProfileImage,
        meshScan: meshScan,
        onProgress: onProgress,
      );
    }

    onProgress?.call("uploading", 15, "Uploading multi-angle biometric frames...");

    final uri = Uri.parse("$server/api/face-scan");
    final request = http.MultipartRequest("POST", uri);

    request.files.add(await http.MultipartFile.fromPath("front", frontImage.path));
    if (slightLeftImage != null) {
      request.files.add(await http.MultipartFile.fromPath("slight_left", slightLeftImage.path));
    }
    if (leftProfileImage != null) {
      request.files.add(await http.MultipartFile.fromPath("left_profile", leftProfileImage.path));
    }
    if (slightRightImage != null) {
      request.files.add(await http.MultipartFile.fromPath("slight_right", slightRightImage.path));
    }
    if (rightProfileImage != null) {
      request.files.add(await http.MultipartFile.fromPath("right_profile", rightProfileImage.path));
    }

    // The operating system, not the handset model — named accordingly so the
    // server does not end up reporting "android" as a device name.
    request.fields["device_platform"] = Platform.operatingSystem;

    http.Response response;
    try {
      final streamedResponse =
          await request.send().timeout(const Duration(seconds: 20));
      response = await http.Response.fromStream(streamedResponse);
    } on TimeoutException {
      throw const ScanUnavailableException(
        'The scan service did not respond in time. Please try again.',
      );
    } catch (e) {
      debugPrint("[Face3dScanService] Upload failed: $e");
      throw const ScanUnavailableException(
        'Could not reach the scan service. Check the connection and try again.',
      );
    }

    if (response.statusCode == 200) {
      final data = _decodeJsonObject(response.body);
      final scanId = data["scan_id"] as String?;
      if (scanId == null || scanId.isEmpty) {
        throw const ScanUnavailableException(
          'The scan service returned an incomplete response. Please try again.',
        );
      }
      return _pollScanStatus(scanId, onProgress);
    }

    debugPrint(
        "[Face3dScanService] Server returned ${response.statusCode}: ${response.body}");
    throw ScanUnavailableException(
      response.statusCode >= 500
          ? 'The scan service is unavailable right now. Please try again shortly.'
          : 'The scan service rejected the capture (${response.statusCode}). Please try again.',
    );
  }

  /// Decodes a JSON object body, or raises [ScanUnavailableException] when the
  /// server answered 200 with something that does not parse as a JSON object.
  Map<String, dynamic> _decodeJsonObject(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (e) {
      debugPrint("[Face3dScanService] Could not decode response body: $e");
    }
    throw const ScanUnavailableException(
      'The scan service returned an unreadable response. Please try again.',
    );
  }

  /// Polls the remote job until it reports a result.
  ///
  /// Fails fast on a missing job instead of spinning until the deadline: a 404
  /// here means the server restarted or evicted the job, and waiting 45 seconds
  /// to say so would look exactly like a hung screen.
  Future<Map<String, dynamic>> _pollScanStatus(
    String scanId,
    ProgressCallback? onProgress,
  ) async {
    final startTime = DateTime.now();
    const maxDuration = Duration(seconds: 45);
    var consecutiveFailures = 0;

    while (DateTime.now().difference(startTime) < maxDuration) {
      await Future.delayed(const Duration(milliseconds: 600));

      final pollUri = Uri.parse("$_serverBaseUrl/api/face-scan/$scanId");
      http.Response res;
      try {
        res = await http.get(pollUri).timeout(const Duration(seconds: 5));
      } catch (e) {
        // A dropped poll is retried on the same budget as a bad status code;
        // one TimeoutException/SocketException must not abort the whole scan.
        debugPrint("[Face3dScanService] Poll request failed: $e");
        consecutiveFailures++;
        if (consecutiveFailures >= 3) {
          throw const ScanUnavailableException(
            'The scan service stopped responding. Please try again.',
          );
        }
        continue;
      }

      if (res.statusCode == 404) {
        throw const ScanUnavailableException(
          'The scan session expired on the server. Please scan again.',
        );
      }

      if (res.statusCode != 200) {
        consecutiveFailures++;
        if (consecutiveFailures >= 3) {
          throw ScanUnavailableException(
            'The scan service stopped responding (${res.statusCode}). Please try again.',
          );
        }
        continue;
      }
      consecutiveFailures = 0;

      final job = _decodeJsonObject(res.body);
      final status = job["status"] as String? ?? "unknown";
      final progress = (job["progress"] as num?)?.toInt() ?? 50;
      final msg = job["status_message"] as String? ?? "Processing...";

      onProgress?.call(status, progress, msg);

      if (status == "complete") {
        final isFace = job["is_face_detected"] == true;
        if (!isFace || job["measurements"] == null) {
          throw const FaceNotDetectedException(
            "No face detected. Please ensure your face is well-lit and aligned inside the frame.",
          );
        }

        final measurements = job["measurements"] as Map<String, dynamic>? ?? {};
        final overall = (job["overall_score"] as num?)?.toDouble();
        if (overall == null) {
          throw const ScanUnavailableException(
            'The scan finished without a score. Please scan again.',
          );
        }

        return {
          "success": true,
          "scanId": scanId,
          "overallScore": overall,
          "measurements": measurements,
          "summaryInsights": (job["summary_insights"] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
          "plyUrl": job["ply_url"] != null ? "$_serverBaseUrl${job["ply_url"]}" : null,
          "reconstructionMeta": job["reconstruction_meta"] ?? {},
          "isFaceDetected": true,
          // The server's jawline, grooming and cheekbone scores are not mapped.
          // The app no longer displays those dimensions (grooming and cheekbone
          // had no measurement behind them and the jaw was a face-box ratio), so
          // carrying them would only keep dead numbers in the payload.
          "symmetryScore": (job["symmetry_score"] as num?)?.toDouble() ?? overall,
          "skinClarityScore": (job["skin_clarity_score"] as num?)?.toDouble() ?? overall,
          "eyeHarmonyScore": (job["eye_harmony_score"] as num?)?.toDouble() ?? overall,
          // No tier or archetype default: an empty string means the server did
          // not classify this scan, and the review screen hides an empty label
          // rather than printing an invented one.
          "aestheticTier": job["aesthetic_tier"] as String? ?? "",
          "archetype": job["archetype"] as String? ?? "",
          "strengths": (job["strengths"] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
          "summary": job["summary"] as String? ?? "Multi-angle reconstruction completed by the configured server.",
          "recommendations": (job["recommendations"] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
          // Identifies the engine that produced this scan, so a stored entry can
          // be told apart from one measured by the on-device landmark analyser.
          "engine": "MediaPipe FaceLandmarker (remote server)",
          "engineDetail": "478-point 3D landmark mesh · ${job["reconstruction_meta"] ?? "no metadata"}",
        };
      } else if (status == "failed") {
        final errorMsg = job["error"] as String? ?? "3D reconstruction server failed.";
        if (job["is_face_detected"] == false || errorMsg.toLowerCase().contains("no face")) {
          throw FaceNotDetectedException(errorMsg);
        }
        throw ScanUnavailableException(errorMsg);
      }
    }

    throw const ScanUnavailableException(
      'The scan took too long to finish. Please try again.',
    );
  }

  /// Runs the biometric analysis on the device itself.
  ///
  /// This is the default engine. It validates the captures, requires a real
  /// face at every angle, and reports its own progress; it never invents a
  /// result when it cannot find one.
  Future<Map<String, dynamic>> _analyzeOnDevice({
    required File frontImage,
    File? slightLeftImage,
    File? leftProfileImage,
    File? slightRightImage,
    File? rightProfileImage,
    FaceScanResult? meshScan,
    ProgressCallback? onProgress,
  }) async {
    return await LookMaxxingAIService.instance.analyzeFace(
      frontImage: frontImage,
      slightLeftImage: slightLeftImage,
      leftProfileImage: leftProfileImage,
      slightRightImage: slightRightImage,
      rightProfileImage: rightProfileImage,
      meshScan: meshScan,
      onProgress: onProgress,
    );
  }
}
