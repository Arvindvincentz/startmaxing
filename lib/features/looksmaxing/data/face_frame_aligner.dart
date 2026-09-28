// lib/features/looksmaxing/data/face_frame_aligner.dart

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// The rigid transform that best maps one frame's landmarks onto another's,
/// with the disagreement that remained.
@immutable
class FrameAlignment {
  /// Row-major 3x3 rotation matrix.
  final Float64List rotation;

  /// Translation applied after rotation.
  final double tx;
  final double ty;
  final double tz;

  /// RMS landmark distance after alignment, over every point that kept a
  /// non-zero weight, in the units of the inputs (scale-free face units for a
  /// reconstruction).
  final double residualRms;

  /// How many of the submitted points kept a weight of at least 0.5. A frame
  /// that only matches on a handful of points is not a frame that agreed.
  final int inlierCount;
  final int pointCount;

  /// Mean Huber weight over the subset, in (0, 1]. Reported so a weakly
  /// agreeing frame can be down-weighted instead of trusted equally.
  final double meanWeight;

  const FrameAlignment({
    required this.rotation,
    required this.tx,
    required this.ty,
    required this.tz,
    required this.residualRms,
    required this.inlierCount,
    required this.pointCount,
    required this.meanWeight,
  });

  bool get hasEnoughInliers => inlierCount >= 6;

  /// Applies this transform to a flat triplet array, writing into [out].
  void applyTo(Float64List source, Float64List out, {int count = 0}) {
    final n = count > 0 ? count : source.length ~/ 3;
    for (int i = 0; i < n; i++) {
      final x = source[i * 3];
      final y = source[(i * 3) + 1];
      final z = source[(i * 3) + 2];
      out[i * 3] = (rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z) + tx;
      out[(i * 3) + 1] =
          (rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z) + ty;
      out[(i * 3) + 2] =
          (rotation[6] * x) + (rotation[7] * y) + (rotation[8] * z) + tz;
    }
  }

  /// The direction from the face towards the camera, in the target's
  /// coordinates.
  ///
  /// A frame's own +z axis, expressed in the target frame, points away from the
  /// camera: MediaPipe measures z from the camera and a smaller value is closer
  /// to it, so the camera sits on the -z side of the face. Negating the third
  /// column of the rotation therefore gives the camera direction.
  ///
  /// Used to weight a vertex by whether the frame could actually see it — the
  /// mechanism that makes a yaw-spanning capture a reconstruction rather than a
  /// pile of near-frontal views.
  (double, double, double) get cameraDirection {
    final dx = -rotation[2];
    final dy = -rotation[5];
    final dz = -rotation[8];
    final norm = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
    if (norm < 1e-9) return (0.0, 0.0, -1.0);
    return (dx / norm, dy / norm, dz / norm);
  }

  /// The transformed position of one landmark.
  (double, double, double) transformPoint(
    Float64List source,
    int index,
  ) {
    final x = source[index * 3];
    final y = source[(index * 3) + 1];
    final z = source[(index * 3) + 2];
    return (
      (rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z) + tx,
      (rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z) + ty,
      (rotation[6] * x) + (rotation[7] * y) + (rotation[8] * z) + tz,
    );
  }
}

/// Solves rigid alignment between two landmark sets that share an index space.
///
/// Pure maths: no plugin, no device, no file. The correspondence is the landmark
/// index itself — both frames come from the same model, so point *i* in one is
/// point *i* in the other. That correspondence is what makes fusion possible at
/// all, and it is the reason this app runs a mesh model rather than a face
/// detector: a detector's bounding box carries no correspondence between frames.
///
/// The solve is Horn's closed-form quaternion method, reweighted a few times so a
/// handful of bad landmarks (an eyelid, a lip corner, a point mis-tracked in a
/// blurry frame) cannot drag the whole transform. Horn yields a proper rotation
/// by construction, so a reflection — which would mirror the face and silently
/// flip every asymmetry measurement — cannot come out of it.
class FaceFrameAligner {
  FaceFrameAligner._();

  /// Solves `target ≈ rotation * source + translation` over [subset].
  ///
  /// Returns null when there is nothing to solve: fewer than three usable
  /// points, or a configuration whose cross-covariance is numerically
  /// degenerate.
  static FrameAlignment? solve({
    required Float64List source,
    required Float64List target,
    required List<int> subset,
    Float64List? baseWeights,
    int reweightIterations = 4,
    double huberK = 1.345,
  }) {
    if (subset.length < 3) return null;

    final base = List<double>.filled(subset.length, 1.0);
    if (baseWeights != null) {
      for (int i = 0; i < subset.length; i++) {
        final index = subset[i];
        if (index >= 0 && index < baseWeights.length) {
          base[i] = baseWeights[index].clamp(0.0, 1.0);
        }
      }
    }

    var working = List<double>.of(base);
    FrameAlignment? alignment;

    for (int iteration = 0; iteration <= reweightIterations; iteration++) {
      final solved = _solveOnce(
        source: source,
        target: target,
        subset: subset,
        weights: working,
      );
      if (solved == null) return null;
      alignment = solved;

      if (iteration == reweightIterations) break;

      // Huber reweighting around the current residuals: a point that disagrees
      // loses influence smoothly instead of being discarded outright, which
      // keeps one outlier from emptying the set.
      final sigma = math.max(solved.residualRms, 1e-6);
      for (int i = 0; i < subset.length; i++) {
        final index = subset[i];
        final predicted = solved.transformPoint(source, index);
        final error = math.sqrt(
          math.pow(predicted.$1 - target[index * 3], 2) +
              math.pow(predicted.$2 - target[(index * 3) + 1], 2) +
              math.pow(predicted.$3 - target[(index * 3) + 2], 2),
        );
        working[i] =
            base[i] *
            math.min(1.0, (huberK * sigma) / math.max(error, 1e-9));
      }
    }

    return alignment;
  }

  /// One Horn solve with the supplied per-point weights.
  static FrameAlignment? _solveOnce({
    required Float64List source,
    required Float64List target,
    required List<int> subset,
    required List<double> weights,
  }) {
    var weightSum = 0.0;
    var sourceSumX = 0.0, sourceSumY = 0.0, sourceSumZ = 0.0;
    var targetSumX = 0.0, targetSumY = 0.0, targetSumZ = 0.0;

    for (int i = 0; i < subset.length; i++) {
      final index = subset[i];
      final w = weights[i];
      if (w <= 0.0) continue;
      weightSum += w;
      sourceSumX += w * source[index * 3];
      sourceSumY += w * source[(index * 3) + 1];
      sourceSumZ += w * source[(index * 3) + 2];
      targetSumX += w * target[index * 3];
      targetSumY += w * target[(index * 3) + 1];
      targetSumZ += w * target[(index * 3) + 2];
    }

    if (weightSum < 1e-9) return null;

    final sourceCentroidX = sourceSumX / weightSum;
    final sourceCentroidY = sourceSumY / weightSum;
    final sourceCentroidZ = sourceSumZ / weightSum;
    final targetCentroidX = targetSumX / weightSum;
    final targetCentroidY = targetSumY / weightSum;
    final targetCentroidZ = targetSumZ / weightSum;

    // Cross-covariance M = Σ w · source_c · target_cᵀ.
    final m = Float64List(9);
    for (int i = 0; i < subset.length; i++) {
      final index = subset[i];
      final w = weights[i];
      if (w <= 0.0) continue;
      final sx = source[index * 3] - sourceCentroidX;
      final sy = source[(index * 3) + 1] - sourceCentroidY;
      final sz = source[(index * 3) + 2] - sourceCentroidZ;
      final tx = target[index * 3] - targetCentroidX;
      final ty = target[(index * 3) + 1] - targetCentroidY;
      final tz = target[(index * 3) + 2] - targetCentroidZ;
      m[0] += w * sx * tx;
      m[1] += w * sx * ty;
      m[2] += w * sx * tz;
      m[3] += w * sy * tx;
      m[4] += w * sy * ty;
      m[5] += w * sy * tz;
      m[6] += w * sz * tx;
      m[7] += w * sz * ty;
      m[8] += w * sz * tz;
    }

    final quaternion = _hornQuaternion(m);
    if (quaternion == null) return null;

    final rotation = _rotationFromQuaternion(quaternion);
    final tx =
        targetCentroidX -
        ((rotation[0] * sourceCentroidX) +
            (rotation[1] * sourceCentroidY) +
            (rotation[2] * sourceCentroidZ));
    final ty =
        targetCentroidY -
        ((rotation[3] * sourceCentroidX) +
            (rotation[4] * sourceCentroidY) +
            (rotation[5] * sourceCentroidZ));
    final tz =
        targetCentroidZ -
        ((rotation[6] * sourceCentroidX) +
            (rotation[7] * sourceCentroidY) +
            (rotation[8] * sourceCentroidZ));

    var squaredErrorSum = 0.0;
    var errorCount = 0;
    var inliers = 0;
    var meanWeight = 0.0;
    for (int i = 0; i < subset.length; i++) {
      final index = subset[i];
      final w = weights[i];
      if (w <= 0.0) continue;
      final sx = source[index * 3];
      final sy = source[(index * 3) + 1];
      final sz = source[(index * 3) + 2];
      final px = (rotation[0] * sx) + (rotation[1] * sy) + (rotation[2] * sz) + tx;
      final py = (rotation[3] * sx) + (rotation[4] * sy) + (rotation[5] * sz) + ty;
      final pz = (rotation[6] * sx) + (rotation[7] * sy) + (rotation[8] * sz) + tz;
      final dx = px - target[index * 3];
      final dy = py - target[(index * 3) + 1];
      final dz = pz - target[(index * 3) + 2];
      squaredErrorSum += (dx * dx) + (dy * dy) + (dz * dz);
      errorCount++;
      if (w >= 0.5) inliers++;
      meanWeight += w;
    }

    if (errorCount == 0) return null;

    return FrameAlignment(
      rotation: rotation,
      tx: tx,
      ty: ty,
      tz: tz,
      residualRms: math.sqrt(squaredErrorSum / errorCount),
      inlierCount: inliers,
      pointCount: subset.length,
      meanWeight: meanWeight / errorCount,
    );
  }

  /// Largest-eigenvector quaternion of Horn's 4x4 matrix, or null when the
  /// configuration is degenerate.
  static Float64List? _hornQuaternion(Float64List m) {
    final sxx = m[0], sxy = m[1], sxz = m[2];
    final syx = m[3], syy = m[4], syz = m[5];
    final szx = m[6], szy = m[7], szz = m[8];

    final n = Float64List(16);
    n[0] = sxx + syy + szz;
    n[1] = syz - szy;
    n[2] = szx - sxz;
    n[3] = sxy - syx;
    n[4] = n[1];
    n[5] = sxx - syy - szz;
    n[6] = sxy + syx;
    n[7] = szx + sxz;
    n[8] = n[2];
    n[9] = n[6];
    n[10] = -sxx + syy - szz;
    n[11] = syz + szy;
    n[12] = n[3];
    n[13] = n[7];
    n[14] = n[11];
    n[15] = -sxx - syy + szz;

    final eigen = eigenSymmetric(n, size: 4);
    if (eigen == null) return null;

    var bestIndex = 0;
    var bestValue = eigen.values[0];
    var secondValue = -double.infinity;
    for (int i = 1; i < 4; i++) {
      if (eigen.values[i] > bestValue) {
        secondValue = bestValue;
        bestValue = eigen.values[i];
        bestIndex = i;
      } else if (eigen.values[i] > secondValue) {
        secondValue = eigen.values[i];
      }
    }
    if (bestValue <= 1e-12) return null;

    // Degeneracy check. When the point set is collinear every rotation about its
    // line fits equally well, and when it is planar every rotation about the
    // plane's normal does — in both cases the error surface is flat and the two
    // leading eigenvalues coincide. Solving anyway would return an arbitrary
    // rotation that looks as confident as a real one, which is worse than
    // reporting that the frame could not be placed.
    final spread = bestValue - secondValue;
    if (spread <= 1e-9 * bestValue.abs()) return null;

    // Eigenvectors are the columns of the returned matrix.
    final q = Float64List(4);
    for (int row = 0; row < 4; row++) {
      q[row] = eigen.vectors[(row * 4) + bestIndex];
    }
    final norm =
        math.sqrt((q[0] * q[0]) + (q[1] * q[1]) + (q[2] * q[2]) + (q[3] * q[3]));
    if (norm < 1e-12) return null;
    for (int i = 0; i < 4; i++) {
      q[i] /= norm;
    }
    return q;
  }

  /// Rotation matrix from a unit quaternion, row-major, taking a source point to
  /// a target point — the direction Horn's quaternion is defined in.
  static Float64List _rotationFromQuaternion(Float64List q) {
    final w = q[0], x = q[1], y = q[2], z = q[3];
    final r = Float64List(9);
    r[0] = 1 - (2 * ((y * y) + (z * z)));
    r[1] = 2 * ((x * y) - (w * z));
    r[2] = 2 * ((x * z) + (w * y));
    r[3] = 2 * ((x * y) + (w * z));
    r[4] = 1 - (2 * ((x * x) + (z * z)));
    r[5] = 2 * ((y * z) - (w * x));
    r[6] = 2 * ((x * z) - (w * y));
    r[7] = 2 * ((y * z) + (w * x));
    r[8] = 1 - (2 * ((x * x) + (y * y)));
    return r;
  }

  /// Eigenvalues and eigenvectors of a symmetric matrix by cyclic Jacobi
  /// rotations.
  ///
  /// [matrix] is row-major and square of the given [size]. Eigenvalues come back
  /// in [EigenResult.values] and eigenvectors as the **columns** of
  /// [EigenResult.vectors]. Null when the matrix is not symmetric to working
  /// precision, which would mean the caller built it wrongly.
  static EigenResult? eigenSymmetric(Float64List matrix, {required int size}) {
    if (matrix.length < size * size) return null;

    final a = Float64List.fromList(matrix.sublist(0, size * size));
    final v = Float64List(size * size);
    for (int i = 0; i < size; i++) {
      v[(i * size) + i] = 1.0;
    }

    for (int row = 0; row < size; row++) {
      for (int col = row + 1; col < size; col++) {
        final upper = a[(row * size) + col];
        final lower = a[(col * size) + row];
        if ((upper - lower).abs() > 1e-6 * (1 + upper.abs() + lower.abs())) {
          return null;
        }
      }
    }

    const maxSweeps = 60;
    for (int sweep = 0; sweep < maxSweeps; sweep++) {
      var offDiagonal = 0.0;
      for (int p = 0; p < size; p++) {
        for (int q = p + 1; q < size; q++) {
          offDiagonal += a[(p * size) + q] * a[(p * size) + q];
        }
      }
      if (offDiagonal < 1e-24) break;

      for (int p = 0; p < size; p++) {
        for (int q = p + 1; q < size; q++) {
          final apq = a[(p * size) + q];
          if (apq.abs() < 1e-18) continue;
          final app = a[(p * size) + p];
          final aqq = a[(q * size) + q];
          final theta = (aqq - app) / (2 * apq);
          final t = theta >= 0
              ? 1.0 / (theta + math.sqrt(1 + (theta * theta)))
              : -1.0 / (-theta + math.sqrt(1 + (theta * theta)));
          final c = 1.0 / math.sqrt(1 + (t * t));
          final s = t * c;

          for (int k = 0; k < size; k++) {
            final akp = a[(k * size) + p];
            final akq = a[(k * size) + q];
            a[(k * size) + p] = (c * akp) - (s * akq);
            a[(k * size) + q] = (s * akp) + (c * akq);
          }
          for (int k = 0; k < size; k++) {
            final apk = a[(p * size) + k];
            final aqk = a[(q * size) + k];
            a[(p * size) + k] = (c * apk) - (s * aqk);
            a[(q * size) + k] = (s * apk) + (c * aqk);
          }
          for (int k = 0; k < size; k++) {
            final vkp = v[(k * size) + p];
            final vkq = v[(k * size) + q];
            v[(k * size) + p] = (c * vkp) - (s * vkq);
            v[(k * size) + q] = (s * vkp) + (c * vkq);
          }
        }
      }
    }

    final values = Float64List(size);
    for (int i = 0; i < size; i++) {
      values[i] = a[(i * size) + i];
    }
    return EigenResult(values: values, vectors: v);
  }
}

/// Eigen-decomposition result.
class EigenResult {
  final Float64List values;

  /// Row-major matrix whose **columns** are the eigenvectors.
  final Float64List vectors;

  const EigenResult({required this.values, required this.vectors});
}
