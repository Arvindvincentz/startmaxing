// test/features/looksmaxing/fixtures/synthetic_face_frames.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';

/// A deterministic stand-in face for the geometry tests.
///
/// The tests that matter here are about the maths — does alignment recover a
/// rotation, does fusion stay stable when the same face is captured twice, does
/// a corrupt frame get rejected, does a frontal-only capture refuse to measure
/// the jaw — and none of those need a photograph or a device. What they need is
/// a landmark set with the real topology, plausible proportions, a known pose,
/// and a **surface that behaves like a face's**.
///
/// Three properties do the work:
///
/// 1. **The shape is a function of position on a layout sheet.** Vertices sit on
///    `x = H(y)·sin θ`, `z = −H(y)·cos θ` with `θ = u·π/2`, plus a shallow relief
///    for the nose, brow, lips, chin, eye sockets and cheeks. The sheet therefore
///    wraps: near the midline it faces the camera, and towards the silhouette it
///    turns away until, at `|u| ≈ 0.75`, a frontal camera can no longer see it.
///    That is what makes "the jaw needs a turn" a property of the geometry rather
///    than a rule the fixture asserts, and it is why the reconstructor's
///    visibility test has something real to bite on.
/// 2. **The layout is coherent.** Every anatomical index is placed at the face
///    position its name means, and filled into a grid cell there. Because the
///    mesh is triangulated over *cells*, a vertex's triangles are its neighbours
///    on the face — so the per-vertex normals the reconstructor derives are the
///    vertex's own local orientation, exactly as they would be on a real capture.
/// 3. **The proportions are adult ones**, in interocular units: 1.0 between the
///    pupils, 2.19 between the cheekbones, 2.54 from hairline to chin, the eye
///    line and the nasal base at a third and two thirds of the face height.
///
/// It is deliberately not a face *model*: no production code sees any of it, and
/// it makes no claim about the real MediaPipe mesh beyond the index meanings the
/// app already documents in [FaceLandmarkTopology].
class SyntheticFace {
  SyntheticFace._(this.points, this.interocular);

  /// Columns and rows of the layout grid. Neither is arbitrary: an odd count
  /// puts a cell exactly on the midline (`u = 0`), and the mirror of column `c`
  /// is column `columns − 1 − c`, which is what lets paired landmarks be placed
  /// exactly symmetrically.
  static const int columns = 27;
  static const int rows = 19;

  /// Half the sheet's height, in interocular units: hairline to chin is
  /// 2.54 units, the adult average against a 63 mm pupil distance.
  static const double sheetHalfHeight = 1.27;

  /// The canonical shape, in interocular units: x lateral (image-left
  /// negative), y down, z away from the camera.
  final Float64List points;

  /// Distance between the two iris centres, in the same units. Every capture
  /// frame is normalised by this, which is why the geometry is scale-free.
  final double interocular;

  static SyntheticFace? _cache;

  /// Builds the reference face.
  static SyntheticFace build() {
    final cached = _cache;
    if (cached != null) return cached;

    final cells = _cellOwners();
    final points = Float64List(FaceLandmarkTopology.landmarkCount * 3);

    for (int cell = 0; cell < cells.length; cell++) {
      final index = cells[cell];
      if (index < 0) continue;
      _writeCell(points, index, cell % columns, cell ~/ columns);
    }

    // The iris points are reported by the model alongside the sheet but are not
    // part of it: they carry no triangles of their own, and the reconstructor
    // orients them from the eyelid landmarks beside them
    // (see [FaceLandmarkTopology.normalProxyByIndex]). They are still the app's
    // interocular reference, so they must sit exactly one unit apart.
    const leftCentreX = -0.5;
    const rightCentreX = 0.5;
    const irisY = -0.45;
    const ring = <(int, double, double)>[
      (468, 0.0, 0.0), // the centre itself
      (469, 0.0, -0.10),
      (470, 0.10, 0.0),
      (471, 0.0, 0.10),
      (472, -0.10, 0.0),
    ];
    for (final point in ring) {
      _writeAt(points, point.$1, leftCentreX + point.$2, irisY + point.$3);
      _writeAt(points, point.$1 + 5, rightCentreX - point.$2, irisY + point.$3);
    }

    final face = SyntheticFace._(
      points,
      _distance(points, 468, 473),
    );
    _cache = face;
    return face;
  }

  /// Triangles over the layout grid: two per cell, with the quad's shared
  /// diagonal. A triangle is only emitted when all three of its corners are
  /// occupied, so the mesh's boundary follows the filled cells rather than the
  /// grid's rectangle.
  static List<int> topology() {
    final cells = _cellOwners();
    final triangles = <int>[];
    for (int row = 0; row < rows - 1; row++) {
      for (int col = 0; col < columns - 1; col++) {
        final a = cells[(row * columns) + col];
        final b = cells[(row * columns) + col + 1];
        final c = cells[((row + 1) * columns) + col];
        final d = cells[((row + 1) * columns) + col + 1];
        if (a >= 0 && b >= 0 && d >= 0) {
          triangles
            ..add(a)
            ..add(b)
            ..add(d);
        }
        if (a >= 0 && d >= 0 && c >= 0) {
          triangles
            ..add(a)
            ..add(d)
            ..add(c);
        }
      }
    }
    return triangles;
  }

  // ---------------------------------------------------------------------------
  // Surface
  // ---------------------------------------------------------------------------

  /// Half-width of the sheet at height [y], in interocular units. The face is
  /// widest across the cheekbones and narrows towards the chin, so the sheet's
  /// silhouette is a face's rather than a box's.
  static double _halfWidth(double y) {
    const table = <(double, double)>[
      (-1.27, 0.92),
      (-1.10, 1.05),
      (-0.90, 1.15),
      (-0.60, 1.25),
      (-0.30, 1.30),
      (0.00, 1.32),
      (0.30, 1.26),
      (0.55, 1.15),
      (0.80, 1.00),
      (1.00, 0.86),
      (1.15, 0.72),
      (1.27, 0.56),
    ];
    if (y <= table.first.$1) return table.first.$2;
    if (y >= table.last.$1) return table.last.$2;
    for (int i = 0; i < table.length - 1; i++) {
      final (y0, h0) = table[i];
      final (y1, h1) = table[i + 1];
      if (y < y0 || y > y1) continue;
      final t = (y - y0) / (y1 - y0);
      return h0 + (t * (h1 - h0));
    }
    return table.last.$2;
  }

  /// Surface relief: negative is towards the camera. Every term is even in x, so
  /// a point and its mirror image sit at exactly the same depth — which is what
  /// makes the fixture's asymmetry a property of what the pipeline does rather
  /// than of the shape it is given.
  static double _relief(double x, double y) {
    var z = 0.0;
    // Nasal dorsum and tip.
    z -= 0.30 * _gauss(x / 0.20, (y - 0.06) / 0.33);
    // Supraorbital ridge.
    z -= 0.05 * _gauss(x / 0.44, (y + 0.80) / 0.18);
    // Lips.
    z -= 0.06 * _gauss(x / 0.32, (y - 0.74) / 0.16);
    // Chin.
    z -= 0.10 * _gauss(x / 0.26, (y - 1.10) / 0.24);
    // Eye sockets, set back either side of the nasal bridge.
    z += 0.05 * _gauss((x - 0.45) / 0.30, (y + 0.50) / 0.18);
    z += 0.05 * _gauss((x + 0.45) / 0.30, (y + 0.50) / 0.18);
    // Cheek masses.
    z -= 0.06 * _gauss((x - 0.66) / 0.34, (y - 0.20) / 0.34);
    z -= 0.06 * _gauss((x + 0.66) / 0.34, (y - 0.20) / 0.34);
    return z;
  }

  static double _gauss(double a, double b) => math.exp(-(a * a) - (b * b));

  /// Writes the surface point for a grid cell. The cell's `u` is the layout's
  /// lateral parameter, so `θ = u·π/2` runs the surface from the midline round
  /// to the silhouette.
  static void _writeCell(Float64List out, int index, int col, int row) {
    final u = ((2.0 * col) / (columns - 1)) - 1.0;
    final v = ((2.0 * row) / (rows - 1)) - 1.0;
    final y = v * sheetHalfHeight;
    final h = _halfWidth(y);
    _writeAt(out, index, h * math.sin(u * math.pi / 2), y);
  }

  /// Writes the surface point at a given lateral position and height.
  static void _writeAt(Float64List out, int index, double x, double y) {
    final h = _halfWidth(y);
    final clamped = (x / h).clamp(-1.0, 1.0);
    final theta = math.asin(clamped);
    out[index * 3] = h * math.sin(theta);
    out[(index * 3) + 1] = y;
    out[(index * 3) + 2] =
        (-h * math.cos(theta)) + _relief(out[index * 3], y);
  }

  /// The grid cell a face position falls in.
  static (int, int) _cellFor(double x, double y) {
    final u = math.asin((x / _halfWidth(y)).clamp(-1.0, 1.0)) / (math.pi / 2);
    final v = (y / sheetHalfHeight).clamp(-1.0, 1.0);
    return (
      ((u + 1) * 0.5 * (columns - 1)).round().clamp(0, columns - 1),
      ((v + 1) * 0.5 * (rows - 1)).round().clamp(0, rows - 1),
    );
  }

  static double _distance(Float64List points, int a, int b) {
    final dx = points[a * 3] - points[b * 3];
    final dy = points[(a * 3) + 1] - points[(b * 3) + 1];
    final dz = points[(a * 3) + 2] - points[(b * 3) + 2];
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }

  // ---------------------------------------------------------------------------
  // Layout: which vertex lives in which grid cell
  // ---------------------------------------------------------------------------

  static List<int>? _cellCache;

  /// Cell → vertex index, or −1 where no vertex sits.
  static List<int> _cellOwners() => _cellCache ??= _assignCells();

  static List<int> _assignCells() {
    final owner = List<int>.filled(columns * rows, -1);

    /// The free cell closest to (col, row), searched in rings so the answer does
    /// not depend on iteration order. Landmarks a cell or two apart end up in
    /// adjacent cells, which is where the model's own vertices would be.
    (int, int)? nearestFree(int col, int row) {
      for (int radius = 0; radius <= 6; radius++) {
        (int, int)? best;
        var bestDistance = double.infinity;
        for (int dc = -radius; dc <= radius; dc++) {
          for (int dr = -radius; dr <= radius; dr++) {
            if (math.max(dc.abs(), dr.abs()) != radius) continue;
            final c = col + dc;
            final r = row + dr;
            if (c < 0 || c >= columns || r < 0 || r >= rows) continue;
            if (owner[(r * columns) + c] != -1) continue;
            final distance = ((dc * dc) + (dr * dr)).toDouble();
            if (distance < bestDistance) {
              bestDistance = distance;
              best = (c, r);
            }
          }
        }
        if (best != null) return best;
      }
      return null;
    }

    /// Takes the closest free cell whose mirror image is free too, so a paired
    /// landmark and its opposite number sit at mirrored positions exactly.
    (int, int)? nearestFreePair(int col, int row) {
      for (int radius = 0; radius <= 8; radius++) {
        (int, int)? best;
        var bestDistance = double.infinity;
        for (int dc = -radius; dc <= radius; dc++) {
          for (int dr = -radius; dr <= radius; dr++) {
            if (math.max(dc.abs(), dr.abs()) != radius) continue;
            final c = col + dc;
            final r = row + dr;
            final mirror = (columns - 1) - c;
            if (c < 0 || c >= columns || r < 0 || r >= rows) continue;
            if (c >= mirror) continue; // keep the left-hand cell as the first
            if (owner[(r * columns) + c] != -1) continue;
            if (owner[(r * columns) + mirror] != -1) continue;
            final distance = ((dc * dc) + (dr * dr)).toDouble();
            if (distance < bestDistance) {
              bestDistance = distance;
              best = (c, r);
            }
          }
        }
        if (best != null) return best;
      }
      return null;
    }

    void single(int index, double x, double y) {
      final (col, row) = _cellFor(x, y);
      final cell = nearestFree(col, row);
      if (cell == null) {
        throw StateError('no free cell for landmark $index');
      }
      owner[(cell.$2 * columns) + cell.$1] = index;
    }

    void pair(int indexA, int indexB, double x, double y) {
      final (col, row) = _cellFor(x, y);
      final cell = nearestFreePair(col, row);
      if (cell == null) {
        throw StateError('no free mirrored cell pair for $indexA/$indexB');
      }
      owner[(cell.$2 * columns) + cell.$1] = indexA;
      owner[(cell.$2 * columns) + ((columns - 1) - cell.$1)] = indexB;
    }

    // --- Midline -------------------------------------------------------------
    // Placed first, so the landmarks the facial axis is built from get the cells
    // nearest the midline.
    const midline = <int, (double, double)>{
      FaceLandmarkTopology.trichion: (0.0, -1.27),
      FaceLandmarkTopology.gnathion: (0.0, 1.27),
      FaceLandmarkTopology.pronasale: (0.0, 0.06),
      FaceLandmarkTopology.subnasale: (0.0, 0.42),
      FaceLandmarkTopology.glabella: (0.0, -0.83),
      FaceLandmarkTopology.nasion: (0.0, -0.52),
      FaceLandmarkTopology.pogonion: (0.0, 1.12),
      FaceLandmarkTopology.upperInnerLip: (0.0, 0.70),
      FaceLandmarkTopology.lowerInnerLip: (0.0, 0.78),
      151: (0.0, -0.72),
      6: (0.0, -0.35),
      17: (0.0, 0.94),
      148: (0.0, 1.04),
      176: (0.0, 1.20),
    };
    for (final entry in midline.entries) {
      single(entry.key, entry.value.$1, entry.value.$2);
    }

    // --- Everything that comes in pairs --------------------------------------
    // The x given is the image-left landmark's; its opposite number is mirrored.
    const pairs = <(int, int, double, double)>[
      // Eyes: outer and inner corners, and the eyelid landmarks the iris points
      // borrow their orientation from.
      (33, 263, -0.715, -0.45),
      (133, 362, -0.24, -0.50),
      (159, 386, -0.50, -0.60),
      // Brows.
      (105, 334, -0.28, -0.80),
      (46, 276, -0.55, -0.83),
      (108, 337, -0.55, -1.10),
      // Nose.
      (197, 195, -0.10, -0.30),
      // Cheekbones, temples, cheeks.
      (234, 454, -1.095, -0.10),
      (58, 288, -0.95, -0.20),
      (129, 358, -0.30, -0.15),
      (93, 323, -0.62, 0.20),
      // Ear region and jaw. The gonion is at the silhouette, so a frontal
      // capture cannot see it and a turned one can.
      (127, 356, -1.15, 0.15),
      (136, 365, -1.05, 0.45),
      (132, 361, -1.16, 0.50),
      (172, 397, -0.94, 0.84),
      (150, 379, -0.50, 0.97),
      (149, 378, -0.72, 1.05),
      (377, 400, -0.62, 1.16),
      // Mouth ring.
      (61, 291, -0.40, 0.74),
      (84, 314, -0.16, 0.66),
      (78, 308, -0.26, 0.68),
      (87, 317, -0.16, 0.82),
      (82, 312, -0.28, 0.84),
      (178, 402, -0.10, 0.74),
    ];
    for (final entry in pairs) {
      pair(entry.$1, entry.$2, entry.$3, entry.$4);
    }

    // --- Everyone else -------------------------------------------------------
    // The remaining vertices have no name the app depends on, so they fill the
    // free cells from the middle outwards: the holes end up at the corners of
    // the sheet, where the model's own mesh does not reach either.
    const iris = <int>{468, 469, 470, 471, 472, 473, 474, 475, 476, 477};
    final remaining = [
      for (int index = 0; index < FaceLandmarkTopology.landmarkCount; index++)
        if (!iris.contains(index) && !_isPlaced(owner, index)) index,
    ];

    final free = <(double, int, int)>[];
    for (int row = 0; row < rows; row++) {
      for (int col = 0; col < columns; col++) {
        if (owner[(row * columns) + col] != -1) continue;
        final dc = (col - ((columns - 1) / 2)) / ((columns - 1) / 2);
        final dr = (row - ((rows - 1) / 2)) / ((rows - 1) / 2);
        free.add((math.sqrt((dc * dc) + (dr * dr)), col, row));
      }
    }
    free.sort((a, b) {
      final byDistance = a.$1.compareTo(b.$1);
      if (byDistance != 0) return byDistance;
      final byRow = a.$3.compareTo(b.$3);
      if (byRow != 0) return byRow;
      return a.$2.compareTo(b.$2);
    });

    for (int i = 0; i < remaining.length && i < free.length; i++) {
      owner[(free[i].$3 * columns) + free[i].$2] = remaining[i];
    }

    return owner;
  }

  static bool _isPlaced(List<int> owner, int index) {
    for (final value in owner) {
      if (value == index) return true;
    }
    return false;
  }
}

/// Writes a pose of the synthetic face into a capture frame.
///
/// The frame is produced the way a real frame is: points in the camera's
/// coordinates (x right, y down, z away from the camera), expressed in the
/// normalised 0..1 image space, with z in the model's relative depth units and a
/// scale reference attached.
FaceCaptureFrame makeFrame({
  required SyntheticFace face,
  required double yawDeg,
  required double pitchDeg,
  required double rollDeg,
  required int frameId,
  double scale = 1.0,
  double offsetX = 0.5,
  double offsetY = 0.5,
  double rotationNoiseDeg = 0.0,
  double pointNoise = 0.0,
  double? sharpness,
  double? interocularPx,
  double meanLuminance = 128.0,
  double clippedFraction = 0.01,
  double faceAreaFraction = 0.25,
  int seed = 7,
}) {
  final noise = math.Random(seed);
  // A little rotation noise models a real capture: the pose the frame reports is
  // not exactly the pose it was taken at, and the reconstruction must not depend
  // on the reported value.
  final yaw = _radians(yawDeg + ((noise.nextDouble() - 0.5) * rotationNoiseDeg));
  final pitch = _radians(pitchDeg);
  final roll = _radians(rollDeg);

  final cy = math.cos(yaw), sy = math.sin(yaw);
  final cp = math.cos(pitch), sp = math.sin(pitch);
  final cr = math.cos(roll), sr = math.sin(roll);

  final count = FaceLandmarkTopology.landmarkCount;
  final coordinates = Float64List(count * 3);

  // A face spanning about a third of the frame is representative of a guided
  // scan.
  const imageScale = 0.31;

  for (int i = 0; i < count; i++) {
    var x = face.points[i * 3];
    var y = face.points[(i * 3) + 1];
    var z = face.points[(i * 3) + 2];
    if (pointNoise > 0) {
      x += (noise.nextDouble() - 0.5) * pointNoise;
      y += (noise.nextDouble() - 0.5) * pointNoise;
      z += (noise.nextDouble() - 0.5) * pointNoise;
    }

    // Pitch about x.
    final y1 = (y * cp) - (z * sp);
    final z1 = (y * sp) + (z * cp);
    // Yaw about y.
    final x2 = (x * cy) + (z1 * sy);
    final z2 = (-x * sy) + (z1 * cy);
    // Roll about z.
    final x3 = (x2 * cr) - (y1 * sr);
    final y3 = (x2 * sr) + (y1 * cr);

    coordinates[i * 3] = offsetX + (x3 * imageScale * scale);
    coordinates[(i * 3) + 1] = offsetY + (y3 * imageScale * scale);
    coordinates[(i * 3) + 2] = z2 * imageScale * scale;
  }

  final set = FaceLandmarkSet(
    coordinates: coordinates,
    count: count,
    scaleReference: face.interocular * imageScale * scale,
  );

  return FaceCaptureFrame(
    frameId: frameId,
    timestampMs: frameId * 100,
    binIndex: FaceScanPoseBin.binFor(yawDeg) ?? FaceScanPoseBin.centre,
    yawDeg: yawDeg,
    pitchDeg: pitchDeg,
    rollDeg: rollDeg,
    detectionScore: 0.95,
    landmarks: set,
    quality: FaceFrameQuality(
      sharpness: sharpness ?? 100.0,
      meanLuminance: meanLuminance,
      clippedFraction: clippedFraction,
      interocularPx: interocularPx ?? 120.0,
      faceAreaFraction: faceAreaFraction,
      relativeDepthSpread: 0.02,
    ),
  );
}

double _radians(double degrees) => degrees * math.pi / 180.0;
