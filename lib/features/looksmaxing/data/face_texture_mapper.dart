// lib/features/looksmaxing/data/face_texture_mapper.dart

import 'dart:typed_data';

import '../../../services/vision/face_mesh_pipeline.dart';
import '../domain/models/face_reconstruction.dart';

/// Puts a photograph onto reconstructed geometry.
///
/// The distinction this class exists to keep: the *shape* comes from the fused
/// frames and nothing here changes it. A photograph supplies only where each
/// vertex sits on it, so the viewer can project that photograph's own pixels
/// across the surface. There is no fitting, no blending and no guessed mapping —
/// the coordinates are the ones the mesh model reports for that photograph, which
/// is the same model, the same vertex order and therefore the same points.
///
/// A photograph that holds no face, or one whose landmarks do not cover the mesh,
/// yields nothing at all: the surface is then shown as geometry, in one colour,
/// rather than painted with somebody's idea of what the face should look like.
class FaceTextureMapper {
  /// How the frontal photograph is described wherever the texture is shown or
  /// stored.
  static const String frontalSource = 'the frontal capture';

  /// Attaches [landmarks] — measured by the mesh model *in the photograph* — to
  /// [mesh], or returns null when they cannot cover it.
  ///
  /// Coordinates are normalised 0..1 across the photograph, which is what the
  /// model returns and what the viewer needs.
  static FaceReconstruction? attach({
    required FaceReconstruction mesh,
    required List<MeshLandmark>? landmarks,
    String source = frontalSource,
  }) {
    final fitted = fromLandmarks(mesh: mesh, landmarks: landmarks);
    if (fitted == null) return null;
    return mesh.withTexture(coordinates: fitted, source: source);
  }

  /// The coordinate array alone, or null when the landmarks cannot cover the
  /// mesh.
  static Float64List? fromLandmarks({
    required FaceReconstruction mesh,
    required List<MeshLandmark>? landmarks,
  }) {
    final count = mesh.vertexCount;
    if (landmarks == null || landmarks.length < count) return null;

    final coordinates = Float64List(count * 2);
    for (int i = 0; i < count; i++) {
      final landmark = landmarks[i];
      // A landmark outside the photograph's frame would sample outside it, which
      // the viewer clamps to the edge; refusing the whole mapping instead would
      // throw away a good texture over one stray point.
      coordinates[i * 2] = landmark.x;
      coordinates[(i * 2) + 1] = landmark.y;
    }
    return coordinates;
  }
}
