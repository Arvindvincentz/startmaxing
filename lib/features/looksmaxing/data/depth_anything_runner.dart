// lib/features/looksmaxing/data/depth_anything_runner.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

/// One decoded photograph, in RGBA bytes, ready for the depth model.
///
/// The same shape the vertex-colour bake works from — a bounded decode of a
/// still, small enough that a couple of these in memory is unremarkable.
@immutable
class DepthInputImage {
  final Uint8List pixels;
  final int width;
  final int height;

  const DepthInputImage({
    required this.pixels,
    required this.width,
    required this.height,
  });
}

/// What one inference produced: the model's inverse depth, one value per
/// [DepthAnythingRunner.inputSize] cell, larger meaning closer.
@immutable
class DepthMap {
  final Float32List depth;
  final int size;

  const DepthMap({required this.depth, required this.size});
}

/// Runs Depth Anything V2 **Small** on-device through ONNX Runtime.
///
/// The model is the Apache-2.0 Small checkpoint (24.8M parameters) shipped in
/// the package's assets; nothing is downloaded at runtime and no frame ever
/// leaves the device. The session is meant to be created for one scan and
/// disposed: the fp16 weights sit in memory for seconds, not minutes, so the
/// steady-state app carries none of it.
///
/// Pre- and post-processing are exposed as pure statics so the numeric
/// conventions — ImageNet normalisation, NCHW layout, inverse-depth min-max
/// — can be tested without a runtime.
class DepthAnythingRunner {
  DepthAnythingRunner._();

  /// The model asset, and where it came from.
  static const String modelAsset =
      'assets/models/depth_anything_v2_small_fp16.onnx';

  /// Side the model consumes, in cells.
  static const int inputSize = 518;

  /// ImageNet statistics, the same normalisation the model was trained with.
  static const double meanR = 0.485, meanG = 0.456, meanB = 0.406;
  static const double stdR = 0.229, stdG = 0.224, stdB = 0.225;

  /// Provenance strings, matching the reconstruction meta's conventions.
  static const String engineId = 'depth-anything-v2-small';
  static const String textureSource = 'frontal capture photograph';

  /// The raw text of the most recent failure inside this runner, or null when
  /// the last step succeeded.
  ///
  /// Every step below swallows its exception and returns null, because a relief
  /// failure must never fail a scan. The device's log buffer floods within
  /// seconds, though, so the message is also kept here for the caller to put on
  /// the screen verbatim.
  static String? lastError;

  /// Creates a session from the bundled asset, or null when the runtime could
  /// not be started on this device. The caller treats null as "no relief
  /// today", never as a scan failure.
  static Future<OrtSession?> openSession() async {
    lastError = null;
    try {
      final runtime = OnnxRuntime();
      return await runtime.createSessionFromAsset(
        modelAsset,
        options: OrtSessionOptions(intraOpNumThreads: 4, useArena: true),
      );
    } catch (e) {
      lastError = '$e';
      debugPrint('[DepthAnythingRunner] Session could not be created: $e');
      return null;
    }
  }

  /// Decodes [file] at a bounded size and returns its RGBA pixels.
  ///
  /// Pure Flutter image plumbing — the same bound and format the colour bake
  /// decodes at — kept here so the caller needs no image code of its own.
  static Future<DepthInputImage?> decodeImage(
    File file, {
    int maxDimension = 1280,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final bytes = await file.readAsBytes();
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = longest > maxDimension ? maxDimension / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width;
      final height = image.height;
      image.dispose();
      if (data == null) return null;
      return DepthInputImage(
        pixels: Uint8List.sublistView(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        ),
        width: width,
        height: height,
      );
    } catch (e) {
      lastError = '$e';
      debugPrint('[DepthAnythingRunner] Decode failed: $e');
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// Runs the model on [image] and returns its inverse depth.
  ///
  /// Null when inference failed — a session from [openSession] that has been
  /// closed, a device that could not allocate the arena — which the caller
  /// treats as "no relief", the same way it treats a missed face.
  static Future<DepthMap?> run(
    OrtSession session,
    DepthInputImage image,
  ) async {
    try {
      final input = preprocess(image);
      final inputTensor = await OrtValue.fromList(
        input,
        [1, 3, inputSize, inputSize],
      );
      final Map<String, OrtValue> outputs;
      try {
        outputs = await session.run({
          session.inputNames.first: inputTensor,
        });
      } finally {
        await inputTensor.dispose();
      }
      final outputKey = session.outputNames.firstWhere(
        outputs.containsKey,
        orElse: () => outputs.keys.first,
      );
      final output = outputs[outputKey];
      if (output == null) {
        lastError = 'the model returned no output tensor';
        return null;
      }
      try {
        // The fp16 checkpoint's output tensor is float16, which the platform
        // channel may not carry as Dart numbers; asking the runtime to convert
        // to float32 first keeps every device on the same path.
        final readable = output.dataType == OrtDataType.float32
            ? output
            : await output.to(OrtDataType.float32);
        final flat = await readable.asFlattenedList();
        final expected = inputSize * inputSize;
        if (flat.length < expected) {
          lastError = 'output too small: ${flat.length} values for $expected';
          debugPrint(
            '[DepthAnythingRunner] Output too small: ${flat.length} for '
            '$expected.',
          );
          return null;
        }
        final depth = Float32List(expected);
        for (int i = 0; i < expected; i++) {
          final value = flat[i];
          depth[i] = value is num ? value.toDouble() : 0.0;
        }
        return DepthMap(depth: depth, size: inputSize);
      } finally {
        for (final value in outputs.values) {
          await value.dispose();
        }
      }
    } catch (e) {
      lastError = '$e';
      debugPrint('[DepthAnythingRunner] Inference failed: $e');
      return null;
    }
  }

  /// RGBA bytes → 1×3×518×518 NCHW float32, ImageNet-normalised, squashed to
  /// the square input with the model's own letterbox convention.
  @visibleForTesting
  static Float32List preprocess(DepthInputImage image) {
    final values = Float32List(3 * inputSize * inputSize);
    // Aspect-preserving scale into the square, centred — the letterbox the
    // community conversions bake in, which keeps the face's own proportions.
    final scale = math.min(inputSize / image.width, inputSize / image.height);
    final drawW = (image.width * scale).round().clamp(1, inputSize);
    final drawH = (image.height * scale).round().clamp(1, inputSize);
    final offsetX = (inputSize - drawW) ~/ 2;
    final offsetY = (inputSize - drawH) ~/ 2;

    final planeR = values;
    final planeG = Float32List.sublistView(values, inputSize * inputSize);
    final planeB = Float32List.sublistView(values, 2 * inputSize * inputSize);

    for (int y = 0; y < inputSize; y++) {
      // The letterbox margins sample as ImageNet grey, not black, so a padded
      // border reads as neutral background rather than as an edge.
      final sampleY = ((y - offsetY + 0.5) / scale).floor();
      final inY = sampleY >= 0 && sampleY < image.height;
      for (int x = 0; x < inputSize; x++) {
        final index = y * inputSize + x;
        final sampleX = ((x - offsetX + 0.5) / scale).floor();
        if (!inY || sampleX < 0 || sampleX >= image.width) {
          planeR[index] = (0.485 - meanR) / stdR;
          planeG[index] = (0.456 - meanG) / stdG;
          planeB[index] = (0.406 - meanB) / stdB;
          continue;
        }
        final pixel = (sampleY * image.width + sampleX) * 4;
        planeR[index] = (image.pixels[pixel] / 255.0 - meanR) / stdR;
        planeG[index] = (image.pixels[pixel + 1] / 255.0 - meanG) / stdG;
        planeB[index] = (image.pixels[pixel + 2] / 255.0 - meanB) / stdB;
      }
    }
    return values;
  }
}
