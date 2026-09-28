// test/features/looksmaxing/face_texture_mapper_test.dart

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_texture_mapper.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_scan_result.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/face_mesh_viewer.dart';
import 'package:train_libre/services/vision/face_mesh_pipeline.dart';

import 'fixtures/synthetic_face_frames.dart';

FaceReconstruction _fuse() {
  final face = SyntheticFace.build();
  final frames = <FaceCaptureFrame>[
    for (final yaw in const [0.0, -14.0, 14.0, -34.0, 34.0])
      makeFrame(
        face: face,
        yawDeg: yaw,
        pitchDeg: 0.0,
        rollDeg: 0.0,
        frameId: (yaw + 50).round(),
      ),
  ];
  final mesh = FaceMeshReconstructor.reconstruct(
    frames: frames,
    triangleIndices: SyntheticFace.topology(),
  );
  expect(mesh, isNotNull);
  return mesh!;
}

/// Landmarks as the model reports them in a photograph: normalised, and matching
/// the mesh vertex count.
List<MeshLandmark> _photoLandmarks(int count, {double shift = 0.0}) => [
  for (int i = 0; i < count; i++)
    MeshLandmark(
      ((i % 23) / 23.0) + shift,
      ((i % 17) / 17.0) + shift,
      0.0,
    ),
];

void main() {
  group('mapping a photograph onto the surface', () {
    test('the coordinates are the photograph\'s own landmarks', () {
      final mesh = _fuse();
      final landmarks = _photoLandmarks(mesh.vertexCount);

      final coordinates = FaceTextureMapper.fromLandmarks(
        mesh: mesh,
        landmarks: landmarks,
      );

      expect(coordinates, isNotNull);
      expect(coordinates!.length, mesh.vertexCount * 2);
      for (int i = 0; i < mesh.vertexCount; i++) {
        expect(coordinates[i * 2], closeTo(landmarks[i].x, 1e-12));
        expect(coordinates[(i * 2) + 1], closeTo(landmarks[i].y, 1e-12));
      }
    });

    test('a photograph with too few landmarks yields nothing', () {
      final mesh = _fuse();

      expect(
        FaceTextureMapper.fromLandmarks(mesh: mesh, landmarks: null),
        isNull,
      );
      expect(
        FaceTextureMapper.fromLandmarks(
          mesh: mesh,
          landmarks: _photoLandmarks(mesh.vertexCount - 1),
        ),
        isNull,
      );
    });

    test('the texture is attached without touching the geometry', () {
      final mesh = _fuse();
      final textured = FaceTextureMapper.attach(
        mesh: mesh,
        landmarks: _photoLandmarks(mesh.vertexCount),
      );

      expect(textured, isNotNull);
      expect(textured!.hasTextureCoordinates, isTrue);
      expect(textured.textureSource, FaceTextureMapper.frontalSource);

      // Same surface, same support, same numbers: only the picture is new.
      expect(textured.positions, mesh.positions);
      expect(textured.support, mesh.support);
      expect(textured.meta.framesUsed, mesh.meta.framesUsed);
      expect(textured.scale.isAbsolute, mesh.scale.isAbsolute);
    });

    test('a surface with no texture says so, and the viewer falls back', () {
      final plain = _fuse();

      expect(plain.hasTextureCoordinates, isFalse);
      expect(plain.textureU(0), isNull);
      expect(plain.textureV(0), isNull);
    });

    test('a coordinate list that does not cover the mesh is refused', () {
      final mesh = _fuse();

      expect(
        () => mesh.withTexture(coordinates: Float64List(4), source: 'too short'),
        throwsArgumentError,
      );
    });
  });

  group('storing a textured surface', () {
    test('coordinates survive the round trip', () {
      final mesh = _fuse();
      final textured = FaceTextureMapper.attach(
        mesh: mesh,
        landmarks: _photoLandmarks(mesh.vertexCount),
      )!;

      final stored = FaceScanResult.fromReconstruction(
        textured,
        framesKept: 5,
        binsCovered: 5,
        yawSpanDeg: 68.0,
      ).toJson();

      final restored = FaceScanResult.fromJson(stored);
      final restoredMesh = restored.reconstruction!;

      expect(restoredMesh.hasTextureCoordinates, isTrue);
      expect(restoredMesh.textureSource, FaceTextureMapper.frontalSource);
      expect(restoredMesh.textureU(200), closeTo(textured.textureU(200)!, 1e-5));
      expect(restoredMesh.textureV(200), closeTo(textured.textureV(200)!, 1e-5));
    });

    test('a scan with no texture stores none, rather than zeroes', () {
      final mesh = _fuse();
      final stored = FaceScanResult.fromReconstruction(
        mesh,
        framesKept: 5,
        binsCovered: 5,
        yawSpanDeg: 68.0,
      ).toJson();

      expect(stored['reconstruction'], isA<Map<String, dynamic>>());
      final reconstruction = stored['reconstruction'] as Map<String, dynamic>;
      expect(reconstruction.containsKey('texture_coordinates'), isFalse);
      expect(
        FaceScanResult.fromJson(stored).reconstruction!.hasTextureCoordinates,
        isFalse,
      );
    });

    test('rescaling a surface keeps its texture', () {
      final mesh = _fuse();
      final textured = FaceTextureMapper.attach(
        mesh: mesh,
        landmarks: _photoLandmarks(mesh.vertexCount),
      )!;

      final scaled = textured.withScale(
        const FaceScale(
          isAbsolute: true,
          millimetresPerUnit: 62.0,
          sampleCount: 10,
          spreadMm: 5.0,
          source: 'lidar-absolute',
          note: 'test scale',
        ),
      );

      expect(scaled.hasTextureCoordinates, isTrue);
      expect(scaled.textureU(12), closeTo(textured.textureU(12)!, 1e-12));
      expect(scaled.millimetresFor(1.0), closeTo(62.0, 1e-9));
    });
  });

  group('which side of a triangle the photograph can colour', () {
    test('an outward normal pointing at the viewer faces it', () {
      expect(
        MeshViewGeometry.facesViewer(
          nx: 0.0,
          ny: 0.0,
          nz: 1.0,
          centroidX: 0.0,
          centroidY: 0.0,
          centroidZ: 2.0,
        ),
        isTrue,
      );
    });

    test('the far side of the surface does not', () {
      // A triangle behind the mesh's centre whose outward side points further
      // away: the frontal photograph never saw it.
      expect(
        MeshViewGeometry.facesViewer(
          nx: 0.0,
          ny: 0.0,
          nz: -1.0,
          centroidX: 0.0,
          centroidY: 0.0,
          centroidZ: -2.0,
        ),
        isFalse,
      );
    });

    test('the winding convention does not decide it', () {
      // The same triangle with the opposite normal, whose outward direction now
      // arrives from the other side. Both spellings must read as facing.
      expect(
        MeshViewGeometry.facesViewer(
          nx: 0.0,
          ny: 0.0,
          nz: -1.0,
          centroidX: 0.0,
          centroidY: 0.0,
          centroidZ: 3.0,
        ),
        isTrue,
      );
    });

    test('a side-on triangle is drawn rather than dropped', () {
      expect(
        MeshViewGeometry.facesViewer(
          nx: 1.0,
          ny: 0.0,
          nz: 0.0,
          centroidX: 0.0,
          centroidY: 0.0,
          centroidZ: 1.0,
        ),
        isTrue,
      );
    });
  });
}
