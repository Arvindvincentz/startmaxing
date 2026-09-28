// test/features/looksmaxing/face_depth_preprocess_test.dart
//
// The depth model's numeric conventions, pinned: RGBA in, 1x3x518x518 NCHW
// out, ImageNet-normalised, letterboxed with ImageNet-grey margins so padding
// never reads as an edge. These are pure functions — no runtime involved.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/depth_anything_runner.dart';

DepthInputImage _image({required int width, required int height}) {
  final pixels = Uint8List(width * height * 4);
  for (int i = 0; i < width * height; i++) {
    // Distinct per pixel, so a misplaced sample cannot silently match.
    pixels[i * 4] = (i * 7) % 256;
    pixels[i * 4 + 1] = (i * 13) % 256;
    pixels[i * 4 + 2] = (i * 29) % 256;
    pixels[i * 4 + 3] = 255;
  }
  return DepthInputImage(pixels: pixels, width: width, height: height);
}

void main() {
  group(DepthAnythingRunner.preprocess, () {
    test('normalises with ImageNet statistics in NCHW layout', () {
      final image = _image(width: 518, height: 518);
      final values = DepthAnythingRunner.preprocess(image);
      expect(values.length, 3 * 518 * 518);

      // Pixel (0,0): the red channel sits at plane 0, green at 518^2, blue at
      // 2*518^2 — channel-major, not pixel-major.
      final expectedR = (0 / 255.0 - DepthAnythingRunner.meanR) /
          DepthAnythingRunner.stdR;
      final expectedG = (0 / 255.0 - DepthAnythingRunner.meanG) /
          DepthAnythingRunner.stdG;
      final expectedB = (0 / 255.0 - DepthAnythingRunner.meanB) /
          DepthAnythingRunner.stdB;
      expect(values[0], closeTo(expectedR, 1e-6));
      expect(values[518 * 518], closeTo(expectedG, 1e-6));
      expect(values[2 * 518 * 518], closeTo(expectedB, 1e-6));

      // Pixel (1, 0): next x within the same plane.
      final pixel1 = (0 * 518 + 1) * 4;
      expect(
        values[1],
        closeTo(
          (image.pixels[pixel1] / 255.0 - DepthAnythingRunner.meanR) /
              DepthAnythingRunner.stdR,
          1e-6,
        ),
      );
      // Pixel (0, 1): next y.
      final pixelRow1 = (1 * 518 + 0) * 4;
      expect(
        values[518],
        closeTo(
          (image.pixels[pixelRow1] / 255.0 - DepthAnythingRunner.meanR) /
              DepthAnythingRunner.stdR,
          1e-6,
        ),
      );
    });

    test('letterboxes a non-square image with neutral grey margins', () {
      // 4x2 scales by min(518/4, 518/2) = 129.5 → drawn 518x259, centred with
      // 129 empty rows above and below.
      final image = _image(width: 4, height: 2);
      final values = DepthAnythingRunner.preprocess(image);

      // Margin rows carry exactly the ImageNet grey, which normalises to 0.
      expect(values[0], closeTo(0.0, 1e-6));
      expect(values[518 * 518], closeTo(0.0, 1e-6));
      expect(values[2 * 518 * 518], closeTo(0.0, 1e-6));

      // Row 130 is inside the drawn area and maps to source row 0.
      final sourcePixel = (0 * 4 + 0) * 4;
      expect(
        values[130 * 518 + 0],
        closeTo(
          (image.pixels[sourcePixel] / 255.0 - DepthAnythingRunner.meanR) /
              DepthAnythingRunner.stdR,
          1e-6,
        ),
      );
      // Row 128 is still margin: the drawn band starts at row 129.
      expect(values[128 * 518 + 3], closeTo(0.0, 1e-6));
    });
  });
}
