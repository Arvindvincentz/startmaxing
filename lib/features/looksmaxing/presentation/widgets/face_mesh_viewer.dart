// lib/features/looksmaxing/presentation/widgets/face_mesh_viewer.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../../services/haptic_feedback_service.dart';
import '../../domain/models/face_depth_relief.dart';
import '../../domain/models/face_reconstruction.dart';

/// Shows the reconstructed face as geometry the user can turn over.
///
/// This is the surface the capture actually produced, drawn from the fused
/// vertices and the model's own triangles. Three rules follow from the fact that
/// it is a measurement rather than a picture:
///
/// * a triangle is drawn only when **all three** of its corners were seen —
///   `FaceReconstruction.triangleIsSupported` decides, not this painter — so no
///   part of the face is ever rendered from a region the capture never reached;
/// * a vertex seen by a single view is drawn dimmer and counted separately, since
///   one view pins a point less well than two;
/// * the drag is a real rotation of the geometry, not a photograph on a sphere.
///   Nothing here is a 2D image standing in for a 3D effect.
class FaceMeshViewer extends StatefulWidget {
  const FaceMeshViewer({
    super.key,
    required this.reconstruction,
    this.textureFile,
    this.relief,
    this.initialYawDeg = 0.0,
    this.initialPitchDeg = 6.0,
    this.showQualityPanel = true,
  });

  final FaceReconstruction reconstruction;

  /// The photograph whose coordinates the reconstruction carries, so the surface
  /// can be shown in the capture's own colours. Null, or unreadable, or a surface
  /// with no texture coordinates, leaves the viewer drawing the plain mesh — the
  /// honest fallback, since a face painted with the wrong picture is worse than
  /// a face with no picture.
  final File? textureFile;

  /// The display-only photoreal relief built from the frontal photograph, when
  /// the on-device depth pass produced one. Null — a failed pass, a scan whose
  /// screen never offered the depth model — leaves the viewer with the
  /// reconstruction's own modes and nothing else claimed.
  final FaceDepthRelief? relief;

  /// Starting view. A three-quarter view shows at once that this is geometry
  /// rather than a frontal photograph.
  final double initialYawDeg;
  final double initialPitchDeg;

  final bool showQualityPanel;

  @override
  State<FaceMeshViewer> createState() => _FaceMeshViewerState();
}

/// How the surface is drawn.
enum FaceMeshViewMode {
  /// The photoreal view: the capture's own photograph mapped onto a depth
  /// relief the on-device model inferred from that photograph. This is the
  /// face itself — skin, hair — and it is a picture, not a measurement.
  photo,

  /// Colours sampled from the capture's own photographs, baked per vertex —
  /// each part of the face in the colours of the frames that saw it.
  baked,

  /// The geometry alone, shaded by its relief and by how well each part of it
  /// was seen.
  mesh,
}

class _FaceMeshViewerState extends State<FaceMeshViewer> {
  late double _yawDeg = widget.initialYawDeg;
  late double _pitchDeg = widget.initialPitchDeg;
  double _zoom = 1.0;
  double _startZoom = 1.0;

  FaceMeshViewMode _mode = FaceMeshViewMode.mesh;

  /// The frontal photograph decoded for the photo (relief) mode, when a relief
  /// and its file were supplied. Disposed on replacement and on teardown.
  ui.Image? _textureImage;
  bool _textureLoading = false;

  @override
  void initState() {
    super.initState();
    // The photoreal relief leads when it exists: it is the view that shows
    // the face itself. A scan without one opens on the baked colours when
    // they were sampled, and on the plain mesh otherwise — never pretending.
    if (widget.relief != null) {
      _mode = FaceMeshViewMode.photo;
      _loadTexture();
    } else if (widget.reconstruction.hasVertexColors) {
      _mode = FaceMeshViewMode.baked;
    }
  }

  @override
  void didUpdateWidget(FaceMeshViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.relief != oldWidget.relief) {
      _textureImage?.dispose();
      _textureImage = null;
      if (widget.relief != null) {
        _mode = FaceMeshViewMode.photo;
        _loadTexture();
      } else if (widget.reconstruction.hasVertexColors) {
        _mode = FaceMeshViewMode.baked;
      } else {
        _mode = FaceMeshViewMode.mesh;
      }
    }
  }

  @override
  void dispose() {
    _textureImage?.dispose();
    super.dispose();
  }

  /// Whether the photoreal relief view is offered. The chip appears whenever
  /// the relief exists — the photograph may still be decoding, and a decode
  /// failure must not look identical to "no relief was built": the painter
  /// falls back to a flat-shaded surface instead of hiding the mode.
  bool get _canPhoto => widget.relief != null;

  /// Whether the surface carries colours sampled from the capture itself.
  bool get _canBake => widget.reconstruction.hasVertexColors;

  /// Decodes the frontal photograph at a bounded size for the relief's
  /// texture. A failure is silent by design: the photo chip simply is not
  /// offered, and the scan's other views stand.
  Future<void> _loadTexture() async {
    if (_textureLoading || widget.textureFile == null) return;
    _textureLoading = true;
    try {
      final bytes = await widget.textureFile!.readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = longest > 1024 ? 1024 / longest : 1.0;
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _textureImage = image);
    } catch (e) {
      debugPrint('[FaceMeshViewer] Relief texture decode failed: $e');
    } finally {
      _textureLoading = false;
    }
  }

  static const Color _surface = Color(0xFFA78BFA);
  static const Color _surfaceWeak = Color(0xFF6D5E9E);

  /// Surface the completion pass added. A muted violet of its own, so a modelled
  /// cranium is never mistaken for measured skin — in either view mode.
  static const Color _surfaceModelled = Color(0xFF6A5C86);
  static const Color _background = Color(0xFF14171F);
  static const Color _border = Color(0xFF232836);

  /// A drag of this many pixels turns the mesh one degree.
  static const double _pixelsPerDegree = 3.0;

  void _resetView() {
    setState(() {
      _yawDeg = widget.initialYawDeg;
      _pitchDeg = widget.initialPitchDeg;
      _zoom = 1.0;
    });
  }

  void _setMode(FaceMeshViewMode mode) {
    if (_mode == mode) return;
    HapticFeedbackService.instance.selectionFeedback();
    setState(() => _mode = mode);
  }

  @override
  Widget build(BuildContext context) {
    final mesh = widget.reconstruction;
    final meta = mesh.meta;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: _background,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _border),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.box, size: 16, color: _surface),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Reconstructed surface',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _resetView,
                    icon: const Icon(LucideIcons.rotate_ccw, size: 16),
                    color: _surface,
                    tooltip: 'Reset view',
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _ViewModeToggle(
                mode: _mode,
                onChanged: _setMode,
                canBake: _canBake,
                canPhoto: _canPhoto,
              ),
              const SizedBox(height: 4),
              AspectRatio(
                aspectRatio: 0.85,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: (_) => _startZoom = _zoom,
                  onScaleUpdate: (details) {
                    setState(() {
                      _zoom = (_startZoom * details.scale).clamp(0.6, 2.6);
                      // One finger drags the mesh round; clamped strictly to 180° (-90° to +90°).
                      _yawDeg = (_yawDeg + details.focalPointDelta.dx / _pixelsPerDegree)
                          .clamp(-90.0, 90.0);
                      _pitchDeg = (_pitchDeg +
                              (details.focalPointDelta.dy / _pixelsPerDegree))
                          .clamp(-80.0, 80.0);
                    });
                  },
                  child: CustomPaint(
                    painter: _mode == FaceMeshViewMode.photo && widget.relief != null
                        ? _ReliefPainter(
                            relief: widget.relief!,
                            texture: _textureImage,
                            yawDeg: _yawDeg,
                            pitchDeg: _pitchDeg,
                            zoom: _zoom,
                          )
                        : _MeshPainter(
                            mesh: mesh,
                            yawDeg: _yawDeg,
                            pitchDeg: _pitchDeg,
                            zoom: _zoom,
                            observedColour: _surface,
                            weakColour: _surfaceWeak,
                            modelledColour: _surfaceModelled,
                            // Baked colours travel with the mesh itself; the
                            // plain mesh draws the geometry on its own, which
                            // is the view that shows the support shading and
                            // the holes.
                            texture: null,
                            useVertexColors: _mode == FaceMeshViewMode.baked,
                          ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(LucideIcons.move_3d, size: 14, color: Colors.white38),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _mode == FaceMeshViewMode.photo
                          ? 'Drag to rotate. Your own photograph lifted by '
                                'depth inferred on-device from that photo — '
                                'convincing head-on, flattening past about '
                                '45°. This view is a picture, not a '
                                'measurement.'
                          : _mode == FaceMeshViewMode.baked
                              ? 'Drag to rotate. The colours were sampled from the '
                                    'capture\'s own frames — each part of the face in '
                                    'the colours of the views that saw it, and the '
                                    'muted surface behind the hairline added to close '
                                    'the head. It turns in three dimensions because '
                                    'the geometry was triangulated across those views.'
                              : 'Drag to rotate. The mesh turns because the '
                                    'geometry turns; it is not a photograph.',
                      style: const TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // The measured geometry's own diagnostics. A relief-only scan — a
        // capture whose frames never fused but whose photoreal view exists —
        // has no support classes to count and no mesh metadata to show, and
        // drawing empty panels would imply a measurement that is not there.
        if (widget.showQualityPanel && mesh.vertexCount > 0) ...[
          const SizedBox(height: 12),
          ReconstructionQualityPanel(mesh: mesh),
        ],
        if (mesh.vertexCount > 0) ...[
          const SizedBox(height: 12),
          _SupportLegend(
            observed: meta.observedVertices,
            weak: meta.weakVertices,
            unobserved: meta.unobservedVertices,
            modelled: meta.modelledVertices,
            observedColour: _surface,
            weakColour: _surfaceWeak,
          ),
        ],
      ],
    );
  }
}

/// Counts what each shading in the viewer means.
class _SupportLegend extends StatelessWidget {
  const _SupportLegend({
    required this.observed,
    required this.weak,
    required this.unobserved,
    required this.observedColour,
    required this.weakColour,
    this.modelled = 0,
  });

  final int observed;
  final int weak;
  final int unobserved;

  /// Surface the completion pass added: drawn, never measured.
  final int modelled;

  final Color observedColour;
  final Color weakColour;

  @override
  Widget build(BuildContext context) {
    Widget entry(Color colour, String label, int count, String meaning) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 12,
          height: 12,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            color: colour,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '$label — $count vertices. $meaning',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        entry(
          observedColour,
          'Seen by two or more views',
          observed,
          'Measured. Angles and ratios are taken from these.',
        ),
        const SizedBox(height: 6),
        entry(
          weakColour,
          'Seen by one view',
          weak,
          'Drawn dimmer; a single view fixes a point less well.',
        ),
        const SizedBox(height: 6),
        entry(
          const Color(0xFF2A2F3D),
          'Never seen',
          unobserved,
          'Not drawn and not measured. Nothing here fills them in.',
        ),
        if (modelled > 0) ...[
          const SizedBox(height: 6),
          entry(
            const Color(0xFF6A5C86),
            'Added to close the head',
            modelled,
            'Modelled, never measured: the cranium behind the hairline, the ears '
                'and the surface inside the eyelids. Drawn muted.'
          ),
        ],
      ],
    );
  }
}

/// The reconstruction's own numbers, so a viewer never presents geometry
/// without saying how it was supported.
class ReconstructionQualityPanel extends StatelessWidget {
  const ReconstructionQualityPanel({super.key, required this.mesh});

  final FaceReconstruction mesh;

  @override
  Widget build(BuildContext context) {
    final meta = mesh.meta;
    final splitHalf = meta.splitHalfRms;

    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF14171F),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF232836)),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.activity, size: 16, color: Color(0xFFA78BFA)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'How this mesh was built',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          line('Frames fused', '${meta.framesUsed}'),
          if (meta.framesDiscarded > 0)
            line(
              'Frames the surface did not fit',
              '${meta.framesDiscarded}',
            ),
          line(
            'Poses covered',
            '${meta.binsCovered} spanning '
                '${meta.yawSpanDeg.toStringAsFixed(0)}° of turn',
          ),
          // The numbers that say *how* the surface was measured. A triangulated
          // scan reports the reprojection residual — whether the surface explains
          // the photographs — and a version-1 scan says plainly that it was
          // averaged instead, so the two can never be read as the same thing.
          if (meta.isTriangulated)
            line(
              'Depth triangulated',
              '${meta.triangulatedVertices} of ${mesh.vertexCount} vertices',
            )
          else
            line('Depth', 'averaged across views (version 1 geometry)'),
          if (meta.reprojectionResidual != null)
            line(
              'Reprojection residual',
              '${meta.reprojectionResidual!.toStringAsFixed(4)} interocular '
                  'units',
            ),
          if (meta.meanPoseRefinementDeg != null)
            line(
              'Pose solved from the images',
              '${meta.meanPoseRefinementDeg!.toStringAsFixed(1)}° from the '
                  'first estimate',
            ),
          line(
            'Alignment residual',
            '${meta.residualRms.toStringAsFixed(4)} interocular units',
          ),
          if (meta.modelledVertices > 0)
            line(
              'Surface added to close the head',
              '${meta.modelledVertices} vertices, modelled and never measured',
            ),
          line(
            'Split-half agreement',
            splitHalf == null
                ? 'not available (too few frames to split)'
                : '${splitHalf.toStringAsFixed(4)} interocular units',
          ),
          line(
            'Scale',
            mesh.scale.isAbsolute
                ? '${mesh.scale.source} · '
                      '${mesh.scale.millimetresPerUnit!.toStringAsFixed(1)} mm '
                      'per interocular unit'
                : mesh.scale.source,
          ),
          // The scale is the one number here that cannot be derived from the
          // images, so the panel says where it came from — and, when the answer
          // is that it did not come from anywhere, why not.
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              mesh.scale.note,
              style: const TextStyle(
                color: Colors.white38,
                fontSize: 10.5,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${meta.engineId} · ${meta.meshModel}',
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

/// Projects the mesh and paints its supported triangles.
///
/// Orthographic projection with a fixed light: enough to read the shape, and
/// nothing that would imply a camera model the app does not have. Triangles are
/// painted back to front so the surface occludes itself the way it should.
///
/// Depth convention: the capture stores the face front at negative z (the
/// landmark model's own sign), and [MeshViewGeometry.vertexToView] folds that
/// into the viewer's +z-towards-camera sense before anything downstream reads
/// a depth or a facing direction.
class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.mesh,
    required this.yawDeg,
    required this.pitchDeg,
    required this.zoom,
    required this.observedColour,
    required this.weakColour,
    this.modelledColour = const Color(0xFF6A5C86),
    this.texture,
    this.useVertexColors = false,
  });

  final FaceReconstruction mesh;
  final double yawDeg;
  final double pitchDeg;
  final double zoom;
  final Color observedColour;
  final Color weakColour;

  /// Colour for triangles whose every corner is modelled surface.
  final Color modelledColour;

  /// The capture photograph, when the surface is to be drawn in its colours.
  /// Null draws the geometry on its own.
  final ui.Image? texture;

  /// Whether to shade each triangle from its vertices' baked colours.
  ///
  /// Mutually exclusive with [texture]: a triangle carries either the capture's
  /// sampled colours or the frontal photograph's pixels, never both.
  final bool useVertexColors;

  @override
  void paint(Canvas canvas, Size size) {
    final count = mesh.vertexCount;
    if (count == 0 || mesh.positions.length < count * 3) return;

    final yaw = yawDeg * math.pi / 180.0;
    final pitch = pitchDeg * math.pi / 180.0;
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);

    // Rotate every vertex into view space, and remember the depth for both the
    // painting order and the back-face test.
    final viewX = Float64List(count);
    final viewY = Float64List(count);
    final viewZ = Float64List(count);

    var maxExtent = 1e-6;
    for (int i = 0; i < count; i++) {
      final (x1, y1, z2) = MeshViewGeometry.vertexToView(
        x: mesh.x(i),
        y: mesh.y(i),
        z: mesh.z(i),
        cosYaw: cy,
        sinYaw: sy,
        cosPitch: cp,
        sinPitch: sp,
      );
      viewX[i] = x1;
      viewY[i] = y1;
      viewZ[i] = z2;
      maxExtent = math.max(maxExtent, x1.abs());
      maxExtent = math.max(maxExtent, y1.abs());
    }

    final scale = (math.min(size.width, size.height) / 2.6) * zoom / maxExtent;
    final centreX = size.width / 2;
    final centreY = size.height / 2;

    double screenX(int index) => centreX + (viewX[index] * scale);
    double screenY(int index) => centreY + (viewY[index] * scale);

    // Light from the viewer's upper left, so the relief reads.
    const lightX = -0.35, lightY = -0.45, lightZ = -0.82;

    final image = texture;
    if (image != null && mesh.hasTextureCoordinates) {
      _paintTextured(
        canvas: canvas,
        size: size,
        viewX: viewX,
        viewY: viewY,
        viewZ: viewZ,
        scale: scale,
        image: image,
        lightX: lightX,
        lightY: lightY,
        lightZ: lightZ,
      );
      return;
    }

    if (useVertexColors && mesh.hasVertexColors) {
      // When not one baked triangle survived the filters — a bake that never
      // ran, or a view that caught none of it — the textured and mesh paths
      // below are still honest ways to draw this surface, and either beats an
      // empty canvas.
      if (_paintBaked(
        canvas: canvas,
        size: size,
        viewX: viewX,
        viewY: viewY,
        viewZ: viewZ,
        scale: scale,
        centreX: centreX,
        centreY: centreY,
      )) {
        return;
      }
    }

    // Every supported triangle is painted, back to front. The mesh is a single
    // sheet, so depth order alone gives the right occlusion and nothing here has
    // to assume which way the model winds its triangles — an assumption that a
    // viewer must not silently bake into what the surface looks like.
    final triangles = mesh.triangleCount;
    final order = <int>[];
    final depths = <double>[];
    for (int t = 0; t < triangles; t++) {
      if (!mesh.triangleIsSupported(t)) continue;
      final a = mesh.triangleIndices[t * 3];
      final b = mesh.triangleIndices[(t * 3) + 1];
      final c = mesh.triangleIndices[(t * 3) + 2];
      if (a >= count || b >= count || c >= count) continue;
      order.add(t);
      depths.add((viewZ[a] + viewZ[b] + viewZ[c]) / 3.0);
    }

    final indices = List<int>.generate(order.length, (i) => i)
      ..sort((a, b) => depths[a].compareTo(depths[b]));

    for (final position in indices) {
      final t = order[position];
      final a = mesh.triangleIndices[t * 3];
      final b = mesh.triangleIndices[(t * 3) + 1];
      final c = mesh.triangleIndices[(t * 3) + 2];

      final normal = _unitNormal(viewX, viewY, viewZ, a, b, c);
      if (normal == null) continue;
      final (nx, ny, nz) = normal;

      // |n·L| rather than n·L: the shading must not depend on the winding
      // convention either.
      final lambert = ((nx * lightX) + (ny * lightY) + (nz * lightZ)).abs();
      final shade = (0.35 + (0.65 * lambert.clamp(0.0, 1.0))).clamp(0.0, 1.0);

      // The dimmer shade is not decoration: it says which vertices only one
      // frame saw.
      final anyWeak = mesh.supportOf(a) == GeometrySupport.weak ||
          mesh.supportOf(b) == GeometrySupport.weak ||
          mesh.supportOf(c) == GeometrySupport.weak;
      // Modelled surface is drawn in its own colour rather than the measured
      // purple, and it is drawn flatly distinguishable whatever the mode.
      final allModelled =
          mesh.supportOf(a) == GeometrySupport.modelled &&
              mesh.supportOf(b) == GeometrySupport.modelled &&
              mesh.supportOf(c) == GeometrySupport.modelled;
      final base = allModelled
          ? modelledColour
          : (anyWeak ? weakColour : observedColour);

      final path = Path()
        ..moveTo(screenX(a), screenY(a))
        ..lineTo(screenX(b), screenY(b))
        ..lineTo(screenX(c), screenY(c))
        ..close();

      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = _shade(base, shade),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.35
          ..color = _shade(base, shade * 0.55),
      );
    }
  }

  /// The shade for one corner of a triangle: the vertex's own lambert term when
  /// the surface supplied one, otherwise the triangle's flat shade.
  static double _cornerShade(
    Float64List cornerShades,
    int vertex,
    double flatShade,
  ) {
    if (vertex >= cornerShades.length) return flatShade;
    final shade = cornerShades[vertex];
    return shade.isNaN ? flatShade : shade;
  }

  /// Draws the surface in the colours sampled from the capture's own frames.
  ///
  /// Each vertex's colour is the one the frames that actually saw it reported,
  /// so a turned cheek shows the cheek's own shading rather than one photo's
  /// guess about it. The same light applies as in the other modes, on top of
  /// the baked albedo.
  ///
  /// Every supported triangle is drawn, not only the ones with sampled colours:
  /// a corner nothing sampled keeps the capture's flat surface colour, dimmed,
  /// the way the textured mode paints a triangle the photograph could not
  /// colour. Dissolving the unsampled patches into the background would leave
  /// the face looking like floating scraps of skin — exactly the failure this
  /// view exists to avoid. The triangles are drawn in depth buckets, furthest
  /// first, so the sheet occludes itself as the mesh mode's painter order does.
  ///
  /// Returns false when not one triangle was drawn, so the caller can fall
  /// through to another mode rather than show an empty canvas.
  bool _paintBaked({
    required Canvas canvas,
    required Size size,
    required Float64List viewX,
    required Float64List viewY,
    required Float64List viewZ,
    required double scale,
    required double centreX,
    required double centreY,
  }) {
    final count = mesh.vertexCount;

    var meshCentreX = 0.0, meshCentreY = 0.0, meshCentreZ = 0.0;
    for (int i = 0; i < count; i++) {
      meshCentreX += viewX[i];
      meshCentreY += viewY[i];
      meshCentreZ += viewZ[i];
    }
    meshCentreX /= count;
    meshCentreY /= count;
    meshCentreZ /= count;

    double screenX(int index) => centreX + (viewX[index] * scale);
    double screenY(int index) => centreY + (viewY[index] * scale);

    const lightX = -0.35, lightY = -0.45, lightZ = -0.82;

    // The supported, in-view triangles, with their mean depth for bucketing.
    final supported = <int>[];
    final facingList = <bool>[];
    final shades = <double>[];
    final depths = <double>[];

    for (int t = 0; t < mesh.triangleCount; t++) {
      if (!mesh.triangleIsSupported(t)) continue;
      final a = mesh.triangleIndices[t * 3];
      final b = mesh.triangleIndices[(t * 3) + 1];
      final c = mesh.triangleIndices[(t * 3) + 2];
      if (a >= count || b >= count || c >= count) continue;

      final normal = _unitNormal(viewX, viewY, viewZ, a, b, c);
      if (normal == null) continue;
      final (nx, ny, nz) = normal;

      final centroidX =
          ((viewX[a] + viewX[b] + viewX[c]) / 3.0) - meshCentreX;
      final centroidY =
          ((viewY[a] + viewY[b] + viewY[c]) / 3.0) - meshCentreY;
      final centroidZ =
          ((viewZ[a] + viewZ[b] + viewZ[c]) / 3.0) - meshCentreZ;
      final facing = MeshViewGeometry.facesViewer(
        nx: nx,
        ny: ny,
        nz: nz,
        centroidX: centroidX,
        centroidY: centroidY,
        centroidZ: centroidZ,
      );

      final lambert = ((nx * lightX) + (ny * lightY) + (nz * lightZ)).abs();
      supported.add(t);
      facingList.add(facing);
      shades.add((0.35 + (0.65 * lambert.clamp(0.0, 1.0))).clamp(0.0, 1.0));
      depths.add((viewZ[a] + viewZ[b] + viewZ[c]) / 3.0);
    }

    if (supported.isEmpty) return false;

    // One lambert term per vertex, so the light is smooth across the face.
    final cornerShades = MeshViewGeometry.vertexShades(
      viewX: viewX,
      viewY: viewY,
      viewZ: viewZ,
      triangles: mesh.triangleIndices,
      vertexCount: count,
      lightX: lightX,
      lightY: lightY,
      lightZ: lightZ,
    );

    // Furthest bucket first, as the textured mode draws.
    const bucketCount = 16;
    var minDepth = double.infinity;
    var maxDepth = -double.infinity;
    for (final depth in depths) {
      minDepth = math.min(minDepth, depth);
      maxDepth = math.max(maxDepth, depth);
    }
    final span = math.max(maxDepth - minDepth, 1e-9);
    final buckets = List<List<int>>.generate(bucketCount, (_) => <int>[]);
    for (int i = 0; i < supported.length; i++) {
      final bucket =
          (((depths[i] - minDepth) / span) * (bucketCount - 1))
              .round()
              .clamp(0, bucketCount - 1);
      buckets[bucket].add(i);
    }

    for (final members in buckets) {
      if (members.isEmpty) continue;

      final positions = <Offset>[];
      final colours = <Color>[];
      final indices = <int>[];

      Color vertexTint((int, int, int) rgb, double shade) {
        final factor = shade.clamp(0.0, 1.0);
        return Color.fromRGBO(
          (rgb.$1 * factor).round().clamp(0, 255),
          (rgb.$2 * factor).round().clamp(0, 255),
          (rgb.$3 * factor).round().clamp(0, 255),
          1.0,
        );
      }

      for (final member in members) {
        final i = member;
        final t = supported[i];
        final a = mesh.triangleIndices[t * 3];
        final b = mesh.triangleIndices[(t * 3) + 1];
        final c = mesh.triangleIndices[(t * 3) + 2];
        final shade = shades[i];
        // Light each corner on its own where the surface supplied a direction,
        // so the gradient runs across the face rather than restarting at every
        // facet edge. A corner that could not be resolved keeps the flat shade.
        final shadeA = _cornerShade(cornerShades, a, shade);
        final shadeB = _cornerShade(cornerShades, b, shade);
        final shadeC = _cornerShade(cornerShades, c, shade);

        final base = positions.length;
        positions
          ..add(Offset(screenX(a), screenY(a)))
          ..add(Offset(screenX(b), screenY(b)))
          ..add(Offset(screenX(c), screenY(c)));

        if (facingList[i]) {
          final ca = mesh.colorOf(a);
          final cb = mesh.colorOf(b);
          final cc = mesh.colorOf(c);
          final aColoured = ca != null &&
              (ca.$1 + ca.$2 + ca.$3) > 0;
          final bColoured = cb != null &&
              (cb.$1 + cb.$2 + cb.$3) > 0;
          final cColoured = cc != null &&
              (cc.$1 + cc.$2 + cc.$3) > 0;
          // Added surface is drawn in the capture's colours — that is where the
          // hair colour comes from — but pulled towards the modelled tone, so a
          // cranium the app added is never mistaken for a forehead it measured.
          final allModelled =
              mesh.supportOf(a) == GeometrySupport.modelled &&
                  mesh.supportOf(b) == GeometrySupport.modelled &&
                  mesh.supportOf(c) == GeometrySupport.modelled;
          Color tinted((int, int, int) rgb, double cornerShade) {
            final colour = vertexTint(rgb, cornerShade);
            if (!allModelled) return colour;
            return Color.lerp(colour, modelledColour, 0.42) ?? colour;
          }

          // Every corner sampled: the triangle interpolates its own three
          // sampled colours. A corner nothing sampled keeps the flat surface
          // colour, dimmed, so gaps read as gaps in the sampling rather than
          // as holes in the face.
          if (aColoured && bColoured && cColoured) {
            colours
              ..add(tinted(ca, shadeA))
              ..add(tinted(cb, shadeB))
              ..add(tinted(cc, shadeC));
          } else {
            final fallback = _shade(
              allModelled ? modelledColour : observedColour,
              shade * 0.55,
            );
            colours
              ..add(fallback)
              ..add(fallback)
              ..add(fallback);
          }
        } else {
          // Facing away from the viewer.
          //
          // The baked colour is an albedo: it was sampled from the frames that
          // saw this vertex, and it does not stop being that vertex's colour
          // because the viewer turned. So the far side is drawn in its own
          // colours too, under the same per-vertex light — and because that
          // light is a continuous function of the normal, the two sides meet at
          // the silhouette without a step.
          //
          // Painting it the flat surface colour instead put a hard edge of
          // placeholder purple across the turning cheek, and the edge grew with
          // the angle: measured at the 85° end of the drag it covered 3% of the
          // painted surface, with neighbouring-pixel steps of 125 luminance
          // against the skin beside it. A corner the capture never coloured
          // still takes the placeholder, because there is genuinely no colour
          // for it — and it is still drawn rather than skipped, so no side of
          // the face can go missing.
          Color away(int vertex, double cornerShade) {
            final rgb = mesh.colorOf(vertex);
            if (rgb == null || (rgb.$1 + rgb.$2 + rgb.$3) == 0) {
              return _shade(observedColour, shade * 0.35);
            }
            return vertexTint(rgb, cornerShade);
          }

          colours
            ..add(away(a, shadeA))
            ..add(away(b, shadeB))
            ..add(away(c, shadeC));
        }
        indices
          ..add(base)
          ..add(base + 1)
          ..add(base + 2);
      }

      if (indices.isEmpty) continue;
      canvas.drawVertices(
        ui.Vertices(
          VertexMode.triangles,
          positions,
          colors: colours,
          indices: indices,
        ),
        // SrcOver: the vertex colours are the picture. Modulate with a
        // no-shader paint multiplies them into whatever is underneath — here
        // the viewer's near-black background — which painted the capture's
        // skin tones at a tenth of their brightness.
        BlendMode.srcOver,
        Paint(),
      );
    }
    return true;
  }

  /// Draws the surface in the capture photograph's own colours.
  ///
  /// The photograph was taken from one viewpoint, so a triangle facing away from
  /// it was never seen by it: those are drawn in the flat surface colour rather
  /// than smeared with a part of the picture that belongs to another part of the
  /// face. Occlusion still comes from depth, so the triangles are drawn in depth
  /// buckets, furthest first, exactly as the mesh view draws them one by one —
  /// one call per bucket instead of one per triangle, because a textured draw
  /// carries the geometry with it.
  void _paintTextured({
    required Canvas canvas,
    required Size size,
    required Float64List viewX,
    required Float64List viewY,
    required Float64List viewZ,
    required double scale,
    required ui.Image image,
    required double lightX,
    required double lightY,
    required double lightZ,
  }) {
    final count = mesh.vertexCount;
    final centreX = size.width / 2;
    final centreY = size.height / 2;

    // The mesh's own centre in view space: the reference an outward direction is
    // measured against, so no winding convention has to be assumed.
    var meshCentreX = 0.0, meshCentreY = 0.0, meshCentreZ = 0.0;
    for (int i = 0; i < count; i++) {
      meshCentreX += viewX[i];
      meshCentreY += viewY[i];
      meshCentreZ += viewZ[i];
    }
    meshCentreX /= count;
    meshCentreY /= count;
    meshCentreZ /= count;

    double screenX(int index) => centreX + (viewX[index] * scale);
    double screenY(int index) => centreY + (viewY[index] * scale);

    const bucketCount = 16;
    final trianglesInBucket = List<List<int>>.generate(
      bucketCount,
      (_) => <int>[],
    );

    var minDepth = double.infinity;
    var maxDepth = -double.infinity;
    final supported = <int>[];
    final depths = <double>[];
    for (int t = 0; t < mesh.triangleCount; t++) {
      if (!mesh.triangleIsSupported(t)) continue;
      final a = mesh.triangleIndices[t * 3];
      final b = mesh.triangleIndices[(t * 3) + 1];
      final c = mesh.triangleIndices[(t * 3) + 2];
      if (a >= count || b >= count || c >= count) continue;
      final depth = (viewZ[a] + viewZ[b] + viewZ[c]) / 3.0;
      supported.add(t);
      depths.add(depth);
      minDepth = math.min(minDepth, depth);
      maxDepth = math.max(maxDepth, depth);
    }
    if (supported.isEmpty) return;

    final span = math.max(maxDepth - minDepth, 1e-9);
    for (int i = 0; i < supported.length; i++) {
      final bucket = (((depths[i] - minDepth) / span) * (bucketCount - 1))
          .round()
          .clamp(0, bucketCount - 1);
      trianglesInBucket[bucket].add(i);
    }

    // The identity transform, spelled out because ImageShader wants a matrix
    // and the viewer has no other use for one.
    final identity = Float64List.fromList(const <double>[
      1, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1,
    ]);
    final paint = Paint()
      ..shader = ui.ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        identity,
        filterQuality: FilterQuality.medium,
      )
      ..filterQuality = FilterQuality.medium;

    for (int bucket = 0; bucket < bucketCount; bucket++) {
      final members = trianglesInBucket[bucket];
      if (members.isEmpty) continue;

      final positions = <Offset>[];
      final texCoords = <Offset>[];
      final colours = <Color>[];
      final indices = <int>[];

      for (final member in members) {
        final t = supported[member];
        final a = mesh.triangleIndices[t * 3];
        final b = mesh.triangleIndices[(t * 3) + 1];
        final c = mesh.triangleIndices[(t * 3) + 2];

        final normal = _unitNormal(viewX, viewY, viewZ, a, b, c);
        if (normal == null) continue;
        final (nx, ny, nz) = normal;

        final centroidX =
            ((viewX[a] + viewX[b] + viewX[c]) / 3.0) - meshCentreX;
        final centroidY =
            ((viewY[a] + viewY[b] + viewY[c]) / 3.0) - meshCentreY;
        final centroidZ =
            ((viewZ[a] + viewZ[b] + viewZ[c]) / 3.0) - meshCentreZ;
        final facesViewer = MeshViewGeometry.facesViewer(
          nx: nx,
          ny: ny,
          nz: nz,
          centroidX: centroidX,
          centroidY: centroidY,
          centroidZ: centroidZ,
        );

        final lambert = ((nx * lightX) + (ny * lightY) + (nz * lightZ)).abs();
        final shade = (0.35 + (0.65 * lambert.clamp(0.0, 1.0))).clamp(0.0, 1.0);

        if (!facesViewer) {
          // The photograph never saw this side. Drawn, so the surface still has
          // a silhouette, but in the flat colour rather than with borrowed
          // pixels.
          final path = Path()
            ..moveTo(screenX(a), screenY(a))
            ..lineTo(screenX(b), screenY(b))
            ..lineTo(screenX(c), screenY(c))
            ..close();
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.fill
              ..color = _shade(observedColour, shade * 0.35),
          );
          continue;
        }

        final ua = mesh.textureU(a);
        final va = mesh.textureV(a);
        final ub = mesh.textureU(b);
        final vb = mesh.textureV(b);
        final uc = mesh.textureU(c);
        final vc = mesh.textureV(c);
        if (ua == null ||
            va == null ||
            ub == null ||
            vb == null ||
            uc == null ||
            vc == null) {
          continue;
        }

        final grey = ((shade * 255).round()).clamp(0, 255);
        final tint = Color.fromARGB(255, grey, grey, grey);

        final base = positions.length;
        positions
          ..add(Offset(screenX(a), screenY(a)))
          ..add(Offset(screenX(b), screenY(b)))
          ..add(Offset(screenX(c), screenY(c)));
        texCoords
          ..add(Offset(ua * image.width, va * image.height))
          ..add(Offset(ub * image.width, vb * image.height))
          ..add(Offset(uc * image.width, vc * image.height));
        colours
          ..add(tint)
          ..add(tint)
          ..add(tint);
        indices
          ..add(base)
          ..add(base + 1)
          ..add(base + 2);
      }

      if (indices.isEmpty) continue;
      canvas.drawVertices(
        ui.Vertices(
          VertexMode.triangles,
          positions,
          textureCoordinates: texCoords,
          colors: colours,
          indices: indices,
        ),
        // Modulate: the vertex colours multiply the photograph, which is what
        // the lambert term above is for.
        BlendMode.modulate,
        paint,
      );
    }
  }

  /// Unit normal of one triangle in view space, or null when it is degenerate.
  static (double, double, double)? _unitNormal(
    Float64List viewX,
    Float64List viewY,
    Float64List viewZ,
    int a,
    int b,
    int c,
  ) {
    final abx = viewX[b] - viewX[a];
    final aby = viewY[b] - viewY[a];
    final abz = viewZ[b] - viewZ[a];
    final acx = viewX[c] - viewX[a];
    final acy = viewY[c] - viewY[a];
    final acz = viewZ[c] - viewZ[a];
    var nx = (aby * acz) - (abz * acy);
    var ny = (abz * acx) - (abx * acz);
    var nz = (abx * acy) - (aby * acx);
    final length = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
    if (length < 1e-12) return null;
    nx /= length;
    ny /= length;
    nz /= length;
    return (nx, ny, nz);
  }

  /// Darkens [base] towards black by [factor], which is the lambert term.
  static Color _shade(Color base, double factor) =>
      Color.lerp(Colors.black, base, factor.clamp(0.0, 1.0))!;

  @override
  bool shouldRepaint(_MeshPainter oldDelegate) =>
      oldDelegate.mesh != mesh ||
      oldDelegate.yawDeg != yawDeg ||
      oldDelegate.pitchDeg != pitchDeg ||
      oldDelegate.zoom != zoom ||
      oldDelegate.texture != texture ||
      oldDelegate.useVertexColors != useVertexColors;
}

/// The parts of the view maths that can be checked without a canvas.
class MeshViewGeometry {
  /// Rotates one model-space vertex into the viewer's space.
  ///
  /// The rotation is yaw about y then pitch about x — the same angles the drag
  /// gestures accumulate. It also carries the capture's depth convention into
  /// the viewer's: the landmark model reports a **negative** z for the parts of
  /// the face nearest the camera (the nose tip sits below zero while the cheek
  /// line sits above it — every captured scan and landmark fixture agrees), so
  /// the z is negated here, once, rather than in every depth sort, facing test
  /// and shading term downstream. After this, +z is towards the viewer, the
  /// sense every other part of this file reads.
  static (double, double, double) vertexToView({
    required double x,
    required double y,
    required double z,
    required double cosYaw,
    required double sinYaw,
    required double cosPitch,
    required double sinPitch,
  }) {
    final x1 = (x * cosYaw) - (z * sinYaw);
    final z1 = (x * sinYaw) + (z * cosYaw);
    final y1 = (y * cosPitch) - (z1 * sinPitch);
    final z2 = (y * sinPitch) + (z1 * cosPitch);
    return (x1, y1, -z2);
  }

  /// Whether the outward side of a triangle points at the viewer.
  ///
  /// The viewer's own space puts +z towards the camera, but the model's winding
  /// convention is unknown — and a viewer must not bake a guess about it into
  /// what the surface looks like. The sign that makes the normal point away from
  /// the mesh's centre is taken as outward, from the triangle's own centroid.
  ///
  /// This decides one thing: a triangle facing away was not seen by the
  /// photograph, so it must not be painted with it. A degenerate reading — a
  /// normal perpendicular to the outward direction — counts as facing the viewer,
  /// because drawing an untextured side is the safe way to be wrong.
  static bool facesViewer({
    required double nx,
    required double ny,
    required double nz,
    required double centroidX,
    required double centroidY,
    required double centroidZ,
  }) {
    final outward =
        (nx * centroidX) + (ny * centroidY) + (nz * centroidZ);
    if (outward.abs() < 1e-12) return true;
    final signedZ = outward > 0 ? nz : -nz;
    return signedZ > 0;
  }

  /// A lambert term per vertex, so the light runs continuously across the
  /// surface instead of jumping at every triangle edge.
  ///
  /// The flat form gave all three corners of a triangle the same shade. The
  /// albedo still interpolated between the sampled vertex colours, but the light
  /// did not — which is what made the baked surface read as faceted plastic
  /// rather than skin, most visibly as the head turns and the facets sweep
  /// through the highlight.
  ///
  /// Directions are accumulated from each triangle's own cross product,
  /// weighted by its magnitude, which is proportional to its area. Every
  /// triangle in [triangles] contributes, not only the ones a given view
  /// supported: which way a patch faces is a property of the geometry, and
  /// carrying the whole surface keeps a vertex's direction stable where the
  /// support classification changes across a seam.
  ///
  /// This is the same accumulation, and the same winding-agnostic convention,
  /// that `FaceMeshReconstructor.vertexNormals` already relies on for colour
  /// sampling — so the two cannot disagree about which way a patch faces. It is
  /// deliberately not assumed that the model winds its triangles uniformly.
  ///
  /// The result is one shade in 0..1 per vertex, or NaN for a vertex whose
  /// contributions cancel to nothing — a patch wound against its neighbours — so
  /// a caller can keep its own fallback rather than shading that corner black.
  static Float64List vertexShades({
    required Float64List viewX,
    required Float64List viewY,
    required Float64List viewZ,
    required List<int> triangles,
    required int vertexCount,
    required double lightX,
    required double lightY,
    required double lightZ,
  }) {
    final shades = Float64List(vertexCount);
    if (vertexCount == 0 ||
        viewX.length < vertexCount ||
        viewY.length < vertexCount ||
        viewZ.length < vertexCount) {
      return shades;
    }

    final normals = Float64List(vertexCount * 3);
    for (int t = 0; t + 2 < triangles.length; t += 3) {
      final a = triangles[t];
      final b = triangles[t + 1];
      final c = triangles[t + 2];
      if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;

      final abx = viewX[b] - viewX[a];
      final aby = viewY[b] - viewY[a];
      final abz = viewZ[b] - viewZ[a];
      final acx = viewX[c] - viewX[a];
      final acy = viewY[c] - viewY[a];
      final acz = viewZ[c] - viewZ[a];
      final nx = (aby * acz) - (abz * acy);
      final ny = (abz * acx) - (abx * acz);
      final nz = (abx * acy) - (aby * acx);

      for (final vertex in [a, b, c]) {
        normals[vertex * 3] += nx;
        normals[(vertex * 3) + 1] += ny;
        normals[(vertex * 3) + 2] += nz;
      }
    }

    for (int i = 0; i < vertexCount; i++) {
      final nx = normals[i * 3];
      final ny = normals[(i * 3) + 1];
      final nz = normals[(i * 3) + 2];
      final length = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
      if (length < 1e-12) {
        shades[i] = double.nan;
        continue;
      }
      final lambert = (((nx / length) * lightX) +
              ((ny / length) * lightY) +
              ((nz / length) * lightZ))
          .abs();
      shades[i] = (0.35 + (0.65 * lambert.clamp(0.0, 1.0)))
          .clamp(0.0, 1.0);
    }
    return shades;
  }
}

/// Photo or geometry: which way the surface is drawn.
class _ViewModeToggle extends StatelessWidget {
  const _ViewModeToggle({
    required this.mode,
    required this.onChanged,
    required this.canBake,
    required this.canPhoto,
  });

  final FaceMeshViewMode mode;
  final ValueChanged<FaceMeshViewMode> onChanged;

  /// Whether the surface carries the capture's own baked colours; when false
  /// the baked chip is not offered at all.
  final bool canBake;

  /// Whether the photoreal relief and its photograph are both present; when
  /// false the photo chip is not offered at all.
  final bool canPhoto;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, IconData icon, FaceMeshViewMode value) {
      final selected = mode == value;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              color: selected
                  ? const Color(0xFFA78BFA).withValues(alpha: 0.18)
                  : const Color(0xFF1B1F2A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? const Color(0xFFA78BFA)
                    : const Color(0xFF232836),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: selected ? const Color(0xFFA78BFA) : Colors.white38,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white60,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        if (canPhoto) chip('Photo', LucideIcons.image, FaceMeshViewMode.photo),
        if (canBake) chip('Face', LucideIcons.user, FaceMeshViewMode.baked),
        chip('Mesh', LucideIcons.box, FaceMeshViewMode.mesh),
      ],
    );
  }
}

/// Draws the photoreal relief: the user's own photograph mapped onto the
/// depth grid the on-device model inferred from it.
///
/// The technique is the reconstruction's textured path — triangles in depth
/// buckets, furthest first, the photograph as an image shader, a grey vertex
/// tint carrying the lambert term — applied to the relief's own grid. The
/// rotation maths is [MeshViewGeometry.vertexToView], the same function the
/// measured mesh turns with, so both views answer a drag identically and the
/// 180° clamp means the same thing in both.
///
/// The grid is a single frontal sheet: its far side was never built, because
/// one photograph carries no evidence about the back of the head. Triangles
/// whose normals turn away from the viewer are skipped, and the sheet's
/// outermost drawn cells are painted flat in the same shading so the
/// silhouette ends on terrain rather than on transparent pin-holes at the
/// very edge. Past the clamp the sheet is edge-on — the honest limit of a
/// one-photo relief, stated in the caption under the view.
class _ReliefPainter extends CustomPainter {
  _ReliefPainter({
    required this.relief,
    required this.texture,
    required this.yawDeg,
    required this.pitchDeg,
    required this.zoom,
  });

  final FaceDepthRelief relief;

  /// The frontal photograph. Null — not yet decoded, or a decode that failed —
  /// draws the surface flat-shaded in the viewer's surface colour rather than
  /// hiding the view: the relief's shape exists either way.
  final ui.Image? texture;
  final double yawDeg;
  final double pitchDeg;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final count = relief.vertexCount;
    if (count == 0 ||
        relief.positions.length < count * 3 ||
        relief.textureCoordinates.length < count * 2) {
      return;
    }

    final yaw = yawDeg * math.pi / 180.0;
    final pitch = pitchDeg * math.pi / 180.0;
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);

    final viewX = Float64List(count);
    final viewY = Float64List(count);
    final viewZ = Float64List(count);
    var maxExtent = 1e-6;
    for (int i = 0; i < count; i++) {
      final (x1, y1, z2) = MeshViewGeometry.vertexToView(
        x: relief.x(i),
        y: relief.y(i),
        z: relief.z(i),
        cosYaw: cy,
        sinYaw: sy,
        cosPitch: cp,
        sinPitch: sp,
      );
      viewX[i] = x1;
      viewY[i] = y1;
      viewZ[i] = z2;
      maxExtent = math.max(maxExtent, x1.abs());
      maxExtent = math.max(maxExtent, y1.abs());
    }

    final scale = (math.min(size.width, size.height) / 2.6) * zoom / maxExtent;
    final centreX = size.width / 2;
    final centreY = size.height / 2;

    double screenX(int index) => centreX + (viewX[index] * scale);
    double screenY(int index) => centreY + (viewY[index] * scale);

    // The same light the other two views use, so the modes agree.
    const lightX = -0.35, lightY = -0.45, lightZ = -0.82;

    var meshCentreX = 0.0, meshCentreY = 0.0, meshCentreZ = 0.0;
    for (int i = 0; i < count; i++) {
      meshCentreX += viewX[i];
      meshCentreY += viewY[i];
      meshCentreZ += viewZ[i];
    }
    meshCentreX /= count;
    meshCentreY /= count;
    meshCentreZ /= count;

    const bucketCount = 16;
    final trianglesInBucket = List<List<int>>.generate(
      bucketCount,
      (_) => <int>[],
    );
    var minDepth = double.infinity;
    var maxDepth = -double.infinity;
    final depths = <double>[];
    final triangles = relief.triangleCount;
    for (int t = 0; t < triangles; t++) {
      final a = relief.triangleIndices[t * 3];
      final b = relief.triangleIndices[(t * 3) + 1];
      final c = relief.triangleIndices[(t * 3) + 2];
      if (a >= count || b >= count || c >= count) continue;
      final depth = (viewZ[a] + viewZ[b] + viewZ[c]) / 3.0;
      depths.add(depth);
      minDepth = math.min(minDepth, depth);
      maxDepth = math.max(maxDepth, depth);
    }
    if (depths.isEmpty) return;
    final span = math.max(maxDepth - minDepth, 1e-9);
    for (int i = 0; i < depths.length; i++) {
      final bucket = (((depths[i] - minDepth) / span) * (bucketCount - 1))
          .round()
          .clamp(0, bucketCount - 1);
      trianglesInBucket[bucket].add(i);
    }

    // One lambert term per vertex, so the light runs smoothly across the
    // relief instead of stepping at every triangle edge — the dense grid's
    // curvature would otherwise read as facets, exactly what the baked path's
    // per-vertex shading exists to prevent on the measured mesh.
    final vertexShades = MeshViewGeometry.vertexShades(
      viewX: viewX,
      viewY: viewY,
      viewZ: viewZ,
      triangles: relief.triangleIndices,
      vertexCount: count,
      lightX: lightX,
      lightY: lightY,
      lightZ: lightZ,
    );

    final identity = Float64List.fromList(const <double>[
      1, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1,
    ]);
    // With the photograph: the shader carries it and Modulate applies the
    // lambert tints. Without it: the tints alone draw the surface, SrcOver,
    // so the relief still reads as a lit shape instead of disappearing.
    final shaderPaint = texture == null
        ? Paint()
        : (Paint()
          ..shader = ui.ImageShader(
            texture!,
            TileMode.clamp,
            TileMode.clamp,
            identity,
            filterQuality: FilterQuality.medium,
          )
          ..filterQuality = FilterQuality.medium);
    final drawBlend =
        texture == null ? BlendMode.srcOver : BlendMode.modulate;

    final painted = Uint8List(count);
    for (int bucket = 0; bucket < bucketCount; bucket++) {
      final members = trianglesInBucket[bucket];
      if (members.isEmpty) continue;

      final positions = <Offset>[];
      final texCoords = <Offset>[];
      final colours = <Color>[];
      final indices = <int>[];

      for (final member in members) {
        final t = member;
        final a = relief.triangleIndices[t * 3];
        final b = relief.triangleIndices[(t * 3) + 1];
        final c = relief.triangleIndices[(t * 3) + 2];

        final normal = _MeshPainter._unitNormal(viewX, viewY, viewZ, a, b, c);
        if (normal == null) continue;
        final (nx, ny, nz) = normal;

        final centroidX =
            ((viewX[a] + viewX[b] + viewX[c]) / 3.0) - meshCentreX;
        final centroidY =
            ((viewY[a] + viewY[b] + viewY[c]) / 3.0) - meshCentreY;
        final centroidZ =
            ((viewZ[a] + viewZ[b] + viewZ[c]) / 3.0) - meshCentreZ;
        if (!MeshViewGeometry.facesViewer(
          nx: nx,
          ny: ny,
          nz: nz,
          centroidX: centroidX,
          centroidY: centroidY,
          centroidZ: centroidZ,
        )) {
          continue;
        }

        // Each corner lit on its own, with the triangle's flat shade as the
        // fallback for a corner whose accumulated direction cancelled.
        final flatShade =
            (0.35 + (0.65 * lambertOf(nx, ny, nz))).clamp(0.0, 1.0);
        final shadeA = _MeshPainter._cornerShade(vertexShades, a, flatShade);
        final shadeB = _MeshPainter._cornerShade(vertexShades, b, flatShade);
        final shadeC = _MeshPainter._cornerShade(vertexShades, c, flatShade);

        final base = positions.length;
        positions
          ..add(Offset(screenX(a), screenY(a)))
          ..add(Offset(screenX(b), screenY(b)))
          ..add(Offset(screenX(c), screenY(c)));
        if (texture != null) {
          texCoords
            ..add(Offset(
              relief.u(a) * texture!.width,
              relief.v(a) * texture!.height,
            ))
            ..add(Offset(
              relief.u(b) * texture!.width,
              relief.v(b) * texture!.height,
            ))
            ..add(Offset(
              relief.u(c) * texture!.width,
              relief.v(c) * texture!.height,
            ));
        }
        colours
          ..add(_greyTint(shadeA))
          ..add(_greyTint(shadeB))
          ..add(_greyTint(shadeC));
        indices
          ..add(base)
          ..add(base + 1)
          ..add(base + 2);
        painted[a] = 1;
        painted[b] = 1;
        painted[c] = 1;
      }

      if (indices.isEmpty) continue;
      canvas.drawVertices(
        ui.Vertices(
          VertexMode.triangles,
          positions,
          textureCoordinates: texture == null ? null : texCoords,
          colors: colours,
          indices: indices,
        ),
        drawBlend,
        shaderPaint,
      );
    }

    _paintSilhouette(
      canvas,
      painted,
      viewX: viewX,
      viewY: viewY,
      viewZ: viewZ,
      screenX: screenX,
      screenY: screenY,
      shaderPaint: shaderPaint,
      drawBlend: drawBlend,
      textureWidth: texture?.width ?? 1,
      textureHeight: texture?.height ?? 1,
      withTexture: texture != null,
      vertexShades: vertexShades,
    );
  }

  /// Draws the grid's outermost painted cells flat, closing the pin-holes the
  /// silhouette leaves where a cell's inward neighbours were drawn but the
  /// grazing angles thinned the triangles beyond them. One cell wide, shaded
  /// by the same light, textured with the same photograph — the edge reads as
  /// the surface turning away, not as a seam of placeholder colour.
  void _paintSilhouette(
    Canvas canvas,
    Uint8List painted, {
    required Float64List viewX,
    required Float64List viewY,
    required Float64List viewZ,
    required double Function(int) screenX,
    required double Function(int) screenY,
    required Float64List vertexShades,
    required Paint shaderPaint,
    required BlendMode drawBlend,
    required int textureWidth,
    required int textureHeight,
    required bool withTexture,
  }) {
    final columns = relief.meta.gridColumns;
    final rows = relief.meta.gridRows;
    if (columns < 2 || rows < 2) return;

    for (int row = 0; row < rows; row++) {
      for (int col = 0; col < columns; col++) {
        final i = row * columns + col;
        if (i >= painted.length || painted[i] != 1) continue;
        final openAbove = row == 0 || painted[i - columns] != 1;
        final openBelow = row == rows - 1 || painted[i + columns] != 1;
        final openLeft = col == 0 || painted[i - 1] != 1;
        final openRight = col == columns - 1 || painted[i + 1] != 1;
        if (!openAbove && !openBelow && !openLeft && !openRight) continue;
        if (col + 1 >= columns || row + 1 >= rows) continue;

        final a = i;
        final b = i + 1;
        final c = i + columns;
        final d = i + columns + 1;
        // Each corner lit on its own, like the textured triangles beside it:
        // the rim then interpolates into the surface rather than stepping at
        // every cell boundary.
        final tints = [
          _greyTint(_MeshPainter._cornerShade(vertexShades, a, 0.5)),
          _greyTint(_MeshPainter._cornerShade(vertexShades, b, 0.5)),
          _greyTint(_MeshPainter._cornerShade(vertexShades, c, 0.5)),
          _greyTint(_MeshPainter._cornerShade(vertexShades, d, 0.5)),
        ];

        canvas.drawVertices(
          ui.Vertices(
            VertexMode.triangles,
            [
              Offset(screenX(a), screenY(a)),
              Offset(screenX(b), screenY(b)),
              Offset(screenX(c), screenY(c)),
              Offset(screenX(d), screenY(d)),
            ],
            textureCoordinates: withTexture
                ? [
                    Offset(relief.u(a) * textureWidth, relief.v(a) * textureHeight),
                    Offset(relief.u(b) * textureWidth, relief.v(b) * textureHeight),
                    Offset(relief.u(c) * textureWidth, relief.v(c) * textureHeight),
                    Offset(relief.u(d) * textureWidth, relief.v(d) * textureHeight),
                  ]
                : null,
            colors: tints,
            indices: const [0, 1, 2, 2, 1, 3],
          ),
          drawBlend,
          shaderPaint,
        );
      }
    }
  }

  /// Grey per-corner tint carrying the lambert term into the photograph.
  static Color _greyTint(double shade) {
    final grey = ((shade * 255).round()).clamp(0, 255);
    return Color.fromARGB(255, grey, grey, grey);
  }

  /// The triangle's own lambert term, for corners without a vertex shade.
  /// Winding-agnostic like every shading term in this file.
  static double lambertOf(double nx, double ny, double nz) =>
      (((nx * -0.35) + (ny * -0.45) + (nz * -0.82)).abs()).clamp(0.0, 1.0);

  @override
  bool shouldRepaint(_ReliefPainter oldDelegate) =>
      oldDelegate.relief != relief ||
      oldDelegate.texture != texture ||
      oldDelegate.yawDeg != yawDeg ||
      oldDelegate.pitchDeg != pitchDeg ||
      oldDelegate.zoom != zoom;
}
