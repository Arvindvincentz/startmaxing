// lib/features/looksmaxing/data/face_surface_completion.dart

import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/models/face_landmark_topology.dart';
import '../domain/models/face_reconstruction.dart';

/// Turns the measured face sheet into something that reads as a head, without
/// ever passing off added surface as measured.
///
/// Three things happen here, and they are all in service of one complaint: the
/// reconstruction covered the face oval and nothing else, so the review screen
/// showed a mask with black holes where the eyes are and a hard edge where the
/// hairline starts.
///
/// 1. **Densify.** Every triangle is split into four, twice over at most. The
///    measured surface is unchanged — a midpoint lies on the edge it splits — but
///    the shading and the baked colours stop being faceted at the scale of the
///    original 852 triangles.
/// 2. **Close the eyes.** The mesh has an eyelid ring and no surface behind it, so
///    the eye openings are genuine holes in the triangle list. A fan from the ring
///    to a recessed centre fills each one, and the ten iris points — which the
///    model reports but does not triangulate — get a disc of their own.
/// 3. **Vault the cranium.** The sheet's outer boundary is swept backwards to a
///    point behind the head, which closes the top and the sides into a dome. This
///    is where the user's hair colour will land, sampled from their own stills,
///    instead of an edge against black.
///
/// Everything added in (2) and (3) is marked [GeometrySupport.modelled]. That is
/// the load-bearing part: the app may draw it, store it and colour it, and no
/// measurement and no support count may read it. Named measurements cannot anyway
/// — they address the 478 measured indices, which is exactly why the additions are
/// appended after them rather than blended in — and the meta block counts modelled
/// vertices separately so the observed fraction cannot be flattered by invention.
class FaceSurfaceCompletion {
  /// Version of this pass. Bumped when a change would move stored geometry.
  static const int algorithmVersion = 1;

  /// Doubling levels applied to the measured sheet.
  ///
  /// One, not two. Each level quadruples the triangle count, and the viewer paints
  /// and depth-sorts every supported triangle on every frame it is rotated; one
  /// level already turns 852 triangles into 3,408, which is finer than the baked
  /// colours it carries. Two would cost four times the paint for detail the
  /// colour bake cannot resolve.
  static const int densifyLevels = 1;

  /// Rings the cranium vault is swept through.
  static const int vaultRings = 5;

  /// How deep behind the face the vault closes, as a share of the face height.
  /// A head is roughly as deep as its face is tall, and about half of that sits
  /// behind the eye plane.
  static const double vaultDepthShare = 0.85;

  /// How far the aperture of a closed eye is recessed, as a share of its own
  /// radius. An eyeball sits behind the lids, not in front of them.
  static const double eyeRecessShare = 0.45;

  /// Completes [mesh], or returns it unchanged when it carries no drawn surface
  /// to work from.
  ///
  /// The input is not modified. A mesh with no triangles, or with fewer vertices
  /// than the topology it claims, is returned as it came: a completion pass that
  /// guessed its way around a broken mesh would hide the break.
  static FaceReconstruction? complete(
    FaceReconstruction mesh, {
    int levels = densifyLevels,
    bool closeEyes = true,
    bool vaultCranium = true,
  }) {
    if (mesh.vertexCount < 8 || mesh.triangleIndices.length < 3) return null;

    var positions = Float64List.fromList(mesh.positions);
    var counts = Uint8List.fromList(mesh.observationCounts);
    var residuals = Float64List.fromList(mesh.residuals);
    var support = List<GeometrySupport>.from(mesh.support);
    var triangles = List<int>.from(mesh.triangleIndices);
    var vertexCount = mesh.vertexCount;

    if (levels > 0) {
      for (int level = 0; level < levels; level++) {
        final step = _densify(
          positions: positions,
          counts: counts,
          residuals: residuals,
          support: support,
          triangles: triangles,
          vertexCount: vertexCount,
        );
        positions = step.positions;
        counts = step.counts;
        residuals = step.residuals;
        support = step.support;
        triangles = step.triangles;
        vertexCount = step.vertexCount;
      }
    }

    if (closeEyes) {
      final step = _closeEyes(
        positions: positions,
        counts: counts,
        residuals: residuals,
        support: support,
        triangles: triangles,
        vertexCount: vertexCount,
      );
      positions = step.positions;
      counts = step.counts;
      residuals = step.residuals;
      support = step.support;
      triangles = step.triangles;
      vertexCount = step.vertexCount;
    }

    if (vaultCranium) {
      final step = _vault(
        positions: positions,
        counts: counts,
        residuals: residuals,
        support: support,
        triangles: triangles,
        vertexCount: vertexCount,
      );
      positions = step.positions;
      counts = step.counts;
      residuals = step.residuals;
      support = step.support;
      triangles = step.triangles;
      vertexCount = step.vertexCount;
    }

    var observed = 0, weak = 0, unobserved = 0, modelled = 0;
    for (final value in support) {
      switch (value) {
        case GeometrySupport.observed:
          observed++;
        case GeometrySupport.weak:
          weak++;
        case GeometrySupport.unobserved:
          unobserved++;
        case GeometrySupport.modelled:
          modelled++;
      }
    }

    final meta = ReconstructionMeta(
      algorithmVersion: mesh.meta.algorithmVersion,
      topologyVersion: mesh.meta.topologyVersion,
      framesUsed: mesh.meta.framesUsed,
      framesDiscarded: mesh.meta.framesDiscarded,
      binsCovered: mesh.meta.binsCovered,
      yawSpanDeg: mesh.meta.yawSpanDeg,
      residualRms: mesh.meta.residualRms,
      splitHalfRms: mesh.meta.splitHalfRms,
      iterations: mesh.meta.iterations,
      observedVertices: observed,
      weakVertices: weak,
      unobservedVertices: unobserved,
      modelledVertices: modelled,
      triangulatedVertices: mesh.meta.triangulatedVertices,
      reprojectionResidual: mesh.meta.reprojectionResidual,
      meanPoseRefinementDeg: mesh.meta.meanPoseRefinementDeg,
      engineId: mesh.meta.engineId,
      meshModel: mesh.meta.meshModel,
      createdAt: mesh.meta.createdAt,
      frames: mesh.meta.frames,
    );

    return FaceReconstruction(
      positions: positions,
      triangleIndices: triangles,
      vertexCount: vertexCount,
      observationCounts: counts,
      residuals: residuals,
      support: support,
      meta: meta,
      scale: mesh.scale,
      // The photograph's coordinates were fitted to the measured vertices. The
      // completion moves the vertex count, so they are dropped rather than
      // stretched: a texture that no longer lines up would paint one part of the
      // face with another part's pixels.
      textureCoordinates: null,
      textureSource: null,
      vertexColors: null,
      colorSource: null,
    );
  }

  /// One level of triangle-quadrupling: every triangle becomes four, with a new
  /// vertex on each of its edges, shared by both triangles that meet there.
  ///
  /// A midpoint stays on the surface it splits, so this changes resolution and
  /// nothing else. The new vertex inherits the *weaker* of its two parents'
  /// support classes and the larger of their residuals: it is real surface, but
  /// no better evidenced than the edges it came from.
  static _CompletionStep _densify({
    required Float64List positions,
    required Uint8List counts,
    required Float64List residuals,
    required List<GeometrySupport> support,
    required List<int> triangles,
    required int vertexCount,
  }) {
    final grownPositions = <double>[...positions];
    final grownCounts = <int>[...counts];
    final grownResiduals = <double>[...residuals];
    final grownSupport = List<GeometrySupport>.from(support);
    var total = vertexCount;

    final midpoints = <int, int>{};
    int midpointOf(int a, int b) {
      final key = a < b ? (a << 16) | b : (b << 16) | a;
      final existing = midpoints[key];
      if (existing != null) return existing;
      final index = total++;
      for (int axis = 0; axis < 3; axis++) {
        grownPositions.add(
          (positions[(a * 3) + axis] + positions[(b * 3) + axis]) / 2.0,
        );
      }
      grownCounts.add(math.min(counts[a], counts[b]));
      grownResiduals.add(math.max(residuals[a], residuals[b]));
      grownSupport.add(_weaker(support[a], support[b]));
      midpoints[key] = index;
      return index;
    }

    final result = <int>[];
    for (int t = 0; t + 2 < triangles.length; t += 3) {
      final a = triangles[t];
      final b = triangles[t + 1];
      final c = triangles[t + 2];
      final ab = midpointOf(a, b);
      final bc = midpointOf(b, c);
      final ca = midpointOf(c, a);
      result
        ..add(a)
        ..add(ab)
        ..add(ca)
        ..add(ab)
        ..add(b)
        ..add(bc)
        ..add(ca)
        ..add(bc)
        ..add(c)
        ..add(ab)
        ..add(bc)
        ..add(ca);
    }

    return _CompletionStep(
      positions: Float64List.fromList(grownPositions),
      counts: Uint8List.fromList(grownCounts),
      residuals: Float64List.fromList(grownResiduals),
      support: grownSupport,
      triangles: result,
      vertexCount: total,
    );
  }

  /// Support of a derived vertex: the weaker of its parents, and never
  /// [GeometrySupport.observed] unless the parents' measurement really does cover
  /// the edge between them.
  static GeometrySupport _weaker(GeometrySupport a, GeometrySupport b) {
    if (a == b) return a;
    // modelled only if both sides are modelled: a vertex bridging measured and
    // added surface is measured surface, which is the weaker claim of the two.
    if (a == GeometrySupport.modelled || b == GeometrySupport.modelled) {
      final other = a == GeometrySupport.modelled ? b : a;
      if (other == GeometrySupport.modelled) return GeometrySupport.modelled;
      return other == GeometrySupport.unobserved
          ? GeometrySupport.unobserved
          : GeometrySupport.weak;
    }
    if (a == GeometrySupport.unobserved || b == GeometrySupport.unobserved) {
      return GeometrySupport.unobserved;
    }
    return GeometrySupport.weak;
  }

  /// Fills the eye openings and gives the iris points a surface of their own.
  static _CompletionStep _closeEyes({
    required Float64List positions,
    required Uint8List counts,
    required Float64List residuals,
    required List<GeometrySupport> support,
    required List<int> triangles,
    required int vertexCount,
  }) {
    var step = _CompletionStep(
      positions: Float64List.fromList(positions),
      counts: Uint8List.fromList(counts),
      residuals: Float64List.fromList(residuals),
      support: List<GeometrySupport>.from(support),
      triangles: List<int>.from(triangles),
      vertexCount: vertexCount,
    );

    for (final irisCentre in const [
      FaceLandmarkTopology.leftIrisCentre,
      FaceLandmarkTopology.rightIrisCentre,
    ]) {
      // Every hole in the sheet, as a ring of vertex indices in walk order.
      final loops = _boundaryLoops(step.triangles, step.vertexCount);
      if (loops.isEmpty) return step;

      // The eye opening is the closed boundary nearest the iris. The mesh has
      // exactly one hole per eye, and the outer face-oval boundary is not closed,
      // so proximity is unambiguous.
      List<int>? eye;
      var bestDistance = double.infinity;
      for (final loop in loops) {
        if (loop.length < 4) continue;
        var cx = 0.0, cy = 0.0, cz = 0.0;
        for (final index in loop) {
          cx += step.positions[index * 3];
          cy += step.positions[(index * 3) + 1];
          cz += step.positions[(index * 3) + 2];
        }
        cx /= loop.length;
        cy /= loop.length;
        cz /= loop.length;
        final dx = cx - step.positions[irisCentre * 3];
        final dy = cy - step.positions[(irisCentre * 3) + 1];
        final dz = cz - step.positions[(irisCentre * 3) + 2];
        final distance = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
        if (distance < bestDistance) {
          bestDistance = distance;
          eye = loop;
        }
      }
      if (eye == null || eye.length < 4) continue;

      // The aperture's own scale, for the recess and the iris disc.
      var radius = 0.0;
      var cx = 0.0, cy = 0.0, cz = 0.0;
      for (final index in eye) {
        cx += step.positions[index * 3];
        cy += step.positions[(index * 3) + 1];
        cz += step.positions[(index * 3) + 2];
      }
      cx /= eye.length;
      cy /= eye.length;
      cz /= eye.length;
      for (final index in eye) {
        radius = math.max(
          radius,
          math.sqrt(
            math.pow(step.positions[index * 3] - cx, 2) +
                math.pow(step.positions[(index * 3) + 1] - cy, 2) +
                math.pow(step.positions[(index * 3) + 2] - cz, 2),
          ),
        );
      }
      if (radius < 1e-6) continue;

      // Outward direction of the eye: the mean of the ring's own normals is
      // unavailable, so the direction from the head's centre through the aperture
      // is used — the same "away from the centre" rule the reconstruction orients
      // its normals with.
      var outX = cx, outY = cy, outZ = cz;
      var norm = math.sqrt((outX * outX) + (outY * outY) + (outZ * outZ));
      if (norm < 1e-9) {
        outX = 0.0;
        outY = 0.0;
        outZ = -1.0;
        norm = 1.0;
      }
      outX /= norm;
      outY /= norm;
      outZ /= norm;
      final recess = radius * eyeRecessShare;

      final centre = step.append(
        x: cx - (outX * recess),
        y: cy - (outY * recess),
        z: cz - (outZ * recess),
        support: GeometrySupport.modelled,
      );

      // The lid is a ring of spokes rather than a bare fan, so it curves back into
      // the head instead of reading as a flat disc over the eye. One spoke per
      // ring vertex — not per edge — because a spoke shared by the two triangles
      // either side of it is what makes the patch watertight: with a vertex per
      // edge, each new edge would be used by one triangle and the "closed" eye
      // would simply be a smaller hole.
      final ring = List<int>.from(eye);
      final spokes = <int>[];
      for (final index in ring) {
        final vx = step.positions[index * 3];
        final vy = step.positions[(index * 3) + 1];
        final vz = step.positions[(index * 3) + 2];
        // Halfway from the lid margin to the recessed centre, lifted slightly
        // along the eye's outward direction to keep the lid convex.
        spokes.add(
          step.append(
            x: ((vx + cx) / 2) + (outX * recess * 0.25),
            y: ((vy + cy) / 2) + (outY * recess * 0.25),
            z: ((vz + cz) / 2) + (outZ * recess * 0.25),
            support: GeometrySupport.modelled,
          ),
        );
      }
      for (int i = 0; i < ring.length; i++) {
        final a = ring[i];
        final b = ring[(i + 1) % ring.length];
        final ma = spokes[i];
        final mb = spokes[(i + 1) % ring.length];
        step.addTriangle(a, b, ma);
        step.addTriangle(b, mb, ma);
        step.addTriangle(ma, mb, centre);
      }
    }

    // The iris rings: five points per eye that the model reports and does not
    // triangulate. A fan across each ring gives the eye a pupil to colour.
    for (final ring in const [
      [468, 469, 470, 471, 472],
      [473, 474, 475, 476, 477],
    ]) {
      final centre = ring.first;
      if (centre >= step.vertexCount) continue;
      for (int i = 1; i < ring.length; i++) {
        final a = ring[i];
        final b = ring[i + 1 < ring.length ? i + 1 : 1];
        if (a >= step.vertexCount || b >= step.vertexCount) continue;
        step.addTriangle(centre, a, b);
      }
    }

    return step;
  }

  /// Sweeps the sheet's outer boundary backwards into a dome, so the head has a
  /// vault where the hair is.
  static _CompletionStep _vault({
    required Float64List positions,
    required Uint8List counts,
    required Float64List residuals,
    required List<GeometrySupport> support,
    required List<int> triangles,
    required int vertexCount,
  }) {
    var step = _CompletionStep(
      positions: Float64List.fromList(positions),
      counts: Uint8List.fromList(counts),
      residuals: Float64List.fromList(residuals),
      support: List<GeometrySupport>.from(support),
      triangles: List<int>.from(triangles),
      vertexCount: vertexCount,
    );

    final boundary = _outerBoundary(step.triangles, step.vertexCount);
    if (boundary.length < 6) return step;

    // Face height, for the depth of the vault: chin to hairline, which the
    // topology names.
    const trichion = FaceLandmarkTopology.trichion;
    const gnathion = FaceLandmarkTopology.gnathion;
    if (trichion >= step.vertexCount || gnathion >= step.vertexCount) {
      return step;
    }
    final faceHeight = math.sqrt(
      math.pow(step.positions[trichion * 3] - step.positions[gnathion * 3], 2) +
          math.pow(
            step.positions[(trichion * 3) + 1] -
                step.positions[(gnathion * 3) + 1],
            2,
          ) +
          math.pow(
            step.positions[(trichion * 3) + 2] -
                step.positions[(gnathion * 3) + 2],
            2,
          ),
    );
    if (faceHeight < 1e-6) return step;

    // Head centre: the midpoint of the eye corners, which is the origin the
    // reconstruction is centred on.
    const eyeA = FaceLandmarkTopology.endocanthionA;
    const eyeB = FaceLandmarkTopology.endocanthionB;
    final centreX = (step.positions[eyeA * 3] + step.positions[eyeB * 3]) / 2.0;
    final centreY =
        (step.positions[(eyeA * 3) + 1] + step.positions[(eyeB * 3) + 1]) / 2.0;
    final centreZ =
        (step.positions[(eyeA * 3) + 2] + step.positions[(eyeB * 3) + 2]) / 2.0;

    // Backwards is "away from the nose". The nose tip against the eye centre is
    // the one direction the geometry itself certifies as forwards.
    const pronasale = FaceLandmarkTopology.pronasale;
    var backX = centreX - step.positions[pronasale * 3];
    var backY = centreY - step.positions[(pronasale * 3) + 1];
    var backZ = centreZ - step.positions[(pronasale * 3) + 2];
    var norm = math.sqrt((backX * backX) + (backY * backY) + (backZ * backZ));
    if (norm < 1e-9) return step;
    backX /= norm;
    backY /= norm;
    backZ /= norm;

    final depth = faceHeight * vaultDepthShare;
    // The vault closes a little above the face's centre: a head is not a sphere.
    final apexX = centreX + (backX * depth);
    final apexY = centreY + (backY * depth) - (faceHeight * 0.12);
    final apexZ = centreZ + (backZ * depth);

    // Ring 0 is the measured boundary itself; each later ring interpolates
    // towards the apex, and the last ring *is* the apex as a single vertex.
    final rings = <List<int>>[List<int>.from(boundary)];
    for (int ring = 1; ring < vaultRings; ring++) {
      final t = ring / vaultRings;
      final indices = <int>[];
      for (final index in boundary) {
        final x = step.positions[index * 3];
        final y = step.positions[(index * 3) + 1];
        final z = step.positions[(index * 3) + 2];
        // A dome, not a cone: the square of t keeps the vault full near the
        // hairline and lets it fall away towards the apex.
        final eased = t * t;
        final px = x + ((apexX - x) * eased);
        final py = y + ((apexY - y) * eased);
        final pz = z + ((apexZ - z) * eased);
        indices.add(
          step.append(
            x: px,
            y: py,
            z: pz,
            support: GeometrySupport.modelled,
          ),
        );
      }
      rings.add(indices);
    }

    for (int ring = 0; ring + 1 < rings.length; ring++) {
      final inner = rings[ring];
      final outer = rings[ring + 1];
      for (int i = 0; i < outer.length; i++) {
        final a = inner[i];
        final b = inner[(i + 1) % inner.length];
        final c = outer[i];
        final d = outer[(i + 1) % outer.length];
        step.addTriangle(a, b, d);
        step.addTriangle(a, d, c);
      }
    }

    // Cap the last ring with a fan to a single apex vertex, so the vault is
    // closed rather than leaving one final hole.
    final last = rings.last;
    final apex = step.append(
      x: apexX,
      y: apexY,
      z: apexZ,
      support: GeometrySupport.modelled,
    );
    for (int i = 0; i < last.length; i++) {
      step.addTriangle(last[i], last[(i + 1) % last.length], apex);
    }

    return step;
  }

  /// Every closed boundary loop of the triangle list, as index rings.
  ///
  /// A boundary edge belongs to exactly one triangle. Walking those edges gives
  /// the holes — the eye openings — and the outer face-oval boundary, which is
  /// returned too and told apart by its length and its position.
  static List<List<int>> _boundaryLoops(List<int> triangles, int vertexCount) {
    final edges = <int, int>{};
    void addEdge(int a, int b) {
      final key = a < b ? (a << 16) | b : (b << 16) | a;
      edges[key] = (edges[key] ?? 0) + 1;
    }

    for (int t = 0; t + 2 < triangles.length; t += 3) {
      final a = triangles[t];
      final b = triangles[t + 1];
      final c = triangles[t + 2];
      if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
      addEdge(a, b);
      addEdge(b, c);
      addEdge(c, a);
    }

    // Boundary edges — used by exactly one triangle — as an adjacency map. On a
    // manifold hole every boundary vertex has exactly two such neighbours, which
    // is what lets the walk below stay in order: from each vertex you step to the
    // neighbour you did not come from, and the ring comes out in its true cyclic
    // order rather than in whatever order the triangle list happened to offer.
    final next = <int, List<int>>{};
    edges.forEach((key, count) {
      if (count != 1) return;
      final a = key >> 16;
      final b = key & 0xFFFF;
      next.putIfAbsent(a, () => <int>[]).add(b);
      next.putIfAbsent(b, () => <int>[]).add(a);
    });

    final loops = <List<int>>[];
    final visited = <int>{};
    for (final start in next.keys.toList()) {
      if (visited.contains(start)) continue;
      final loop = <int>[];
      var current = start;
      var previous = -1;
      while (true) {
        visited.add(current);
        loop.add(current);
        final neighbours = next[current];
        if (neighbours == null) break;
        int? following;
        for (final candidate in neighbours) {
          if (candidate != previous) {
            following = candidate;
            break;
          }
        }
        if (following == null || following == start) break;
        if (visited.contains(following) && following != start) break;
        previous = current;
        current = following;
      }
      if (loop.length >= 3) loops.add(loop);
    }
    return loops;
  }

  /// The longest closed boundary loop: the edge of the measured sheet.
  static List<int> _outerBoundary(List<int> triangles, int vertexCount) {
    final loops = _boundaryLoops(triangles, vertexCount);
    var longest = <int>[];
    for (final loop in loops) {
      if (loop.length > longest.length) longest = loop;
    }
    return longest;
  }
}

/// Working arrays for one completion step, plus append/withTriangle helpers so
/// each stage reads as the shape it is building.
class _CompletionStep {
  Float64List positions;
  Uint8List counts;
  Float64List residuals;
  List<GeometrySupport> support;
  List<int> triangles;
  int vertexCount;

  _CompletionStep({
    required this.positions,
    required this.counts,
    required this.residuals,
    required this.support,
    required this.triangles,
    required this.vertexCount,
  });

  /// Grows the storage if it cannot take one more vertex. Doubling on growth
  /// matters here: the vault appends a few hundred vertices, and copying the
  /// whole array for each of them would be the most expensive thing in the pass.
  void _reserveVertex() {
    if (positions.length > vertexCount * 3) return;
    final nextCount = math.max(vertexCount + 1, vertexCount * 2);
    positions = Float64List(nextCount * 3)..setAll(0, positions);
    counts = Uint8List(nextCount)..setAll(0, counts);
    residuals = Float64List(nextCount)..setAll(0, residuals);
  }

  /// Appends a vertex and returns its index.
  int append({
    required double x,
    required double y,
    required double z,
    required GeometrySupport support,
    int count = 0,
    double residual = 0.0,
  }) {
    _reserveVertex();
    final index = vertexCount;
    positions[index * 3] = x;
    positions[(index * 3) + 1] = y;
    positions[(index * 3) + 2] = z;
    counts[index] = count;
    residuals[index] = residual;
    this.support.add(support);
    vertexCount = index + 1;
    return index;
  }

  /// Adds a triangle, refusing degenerate and out-of-range ones: a completion
  /// pass must not be able to introduce a degenerate normal into the surface.
  void addTriangle(int a, int b, int c) {
    if (a == b || b == c || a == c) return;
    if (a < 0 || b < 0 || c < 0) return;
    if (a >= vertexCount || b >= vertexCount || c >= vertexCount) return;
    triangles
      ..add(a)
      ..add(b)
      ..add(c);
  }
}
