// lib/features/looksmaxing/presentation/look_review_screen.dart

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../../services/haptic_feedback_service.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/global_app_bar.dart';
import '../data/look_photo_service.dart';
import '../domain/models/face_reconstruction.dart';
import '../domain/models/face_scan_result.dart';
import 'widgets/face_mesh_viewer.dart';
import 'widgets/gaussian_percentile_widget.dart';
import 'widgets/looksmax_tier_sheet.dart';

class LookReviewScreen extends StatefulWidget {
  final File imageFile;
  final File? leftImageFile;
  final File? rightImageFile;
  /// Proportion-agreement index. Always present — the scan either measured the
  /// proportions or it failed outright.
  final double overallScore;

  /// Per-dimension readings. All nullable, and each row is hidden when its value
  /// is absent, because a rating a scan did not produce must not be rendered.
  /// Callers used to paper over a missing value with `?? overallScore`, which
  /// reprinted the headline number as if it were a separate measurement.
  final double? symmetryScore;
  final double? skinClarityScore;
  final double? eyeHarmonyScore;

  final String aestheticTier;
  final String archetype;
  final List<String> strengths;
  final String summary;
  final List<String> recommendations;
  final Map<String, dynamic>? measurements;

  /// Which engine produced this scan, shown verbatim so the user can tell a
  /// landmark measurement from a stored legacy heuristic entry.
  final String? engineDetail;

  /// The engine's own name, stored with the saved entry. Passed in rather than
  /// assumed: a scan measured on fused geometry must not be saved as if the
  /// frontal-frame analyser had produced it.
  final String? engine;

  /// The reconstruction a guided scan produced, when it produced one. Its mesh is
  /// shown and turned, and it is written beside the photo when the entry is
  /// saved.
  final FaceScanResult? meshScan;

  /// Path of a stored scan's reconstruction sidecar, for entries reopened from
  /// the gallery. Read lazily; a missing or unreadable file simply means no mesh
  /// is shown rather than an error.
  final String? meshPath;

  const LookReviewScreen({
    super.key,
    required this.imageFile,
    this.leftImageFile,
    this.rightImageFile,
    required this.overallScore,
    this.symmetryScore,
    this.skinClarityScore,
    this.eyeHarmonyScore,
    required this.aestheticTier,
    required this.archetype,
    required this.strengths,
    required this.summary,
    required this.recommendations,
    this.measurements,
    this.engineDetail,
    this.engine,
    this.meshScan,
    this.meshPath,
  });

  @override
  State<LookReviewScreen> createState() => _LookReviewScreenState();
}

class _LookReviewScreenState extends State<LookReviewScreen> {
  bool _isSaving = false;
  int _selectedAngleIndex = 0; // 0: Front, 1: Left, 2: Right

  /// The geometry to show: the fresh scan's, or the one read back from a stored
  /// entry's sidecar.
  FaceScanResult? _meshScan;
  bool _isLoadingMesh = false;

  @override
  void initState() {
    super.initState();
    _meshScan = widget.meshScan;
    if (_meshScan == null && widget.meshPath != null) {
      _loadStoredMesh(widget.meshPath!);
    }
  }

  /// Reads a stored reconstruction beside a saved photo.
  ///
  /// A sidecar that is missing, truncated or from a newer version is not an
  /// error the user has to see: the scan simply shows no mesh, exactly as a
  /// single-frame entry does.
  Future<void> _loadStoredMesh(String path) async {
    setState(() => _isLoadingMesh = true);
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final result = FaceScanResult.fromJson(decoded);
      if (!mounted) return;
      setState(() => _meshScan = result);
    } catch (e) {
      debugPrint('[LookReviewScreen] Stored mesh unreadable: $e');
    } finally {
      if (mounted) setState(() => _isLoadingMesh = false);
    }
  }

  /// A geometry-less stand-in for the viewer when only the photoreal relief
  /// exists. The viewer already handles an empty reconstruction (no panels, no
  /// legend, mesh mode draws nothing); this just gives it something to hold so
  /// the photo view can lead a scan whose frames never fused.
  FaceReconstruction _emptyReconstructionForRelief() {
    // ignore: avoid_redundant_argument_values
    return FaceReconstruction(
      positions: Float64List(0),
      triangleIndices: const [],
      vertexCount: 0,
      observationCounts: Uint8List(0),
      residuals: Float64List(0),
      support: const [],
      meta: ReconstructionMeta(
        algorithmVersion: 2,
        topologyVersion: 1,
        framesUsed: 0,
        framesDiscarded: 0,
        binsCovered: 0,
        yawSpanDeg: 0,
        residualRms: 0,
        splitHalfRms: null,
        iterations: 0,
        observedVertices: 0,
        weakVertices: 0,
        unobservedVertices: 0,
        engineId: 'none',
        meshModel: 'none',
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
        frames: const [],
      ),
      scale: FaceScale.scaleFree,
    );
  }

  File get _currentDisplayImage {
    if (_selectedAngleIndex == 1 && widget.leftImageFile != null) {
      return widget.leftImageFile!;
    }
    if (_selectedAngleIndex == 2 && widget.rightImageFile != null) {
      return widget.rightImageFile!;
    }
    return widget.imageFile;
  }

  static const Color _primaryViolet = Color(0xFF8B5CF6);
  static const Color _accentViolet = Color(0xFFA78BFA);
  static const Color _neonLime = _primaryViolet;
  static const Color _electricGold = _accentViolet;
  static const Color _cyanGlow = Color(0xFF9066FE);
  static const Color _darkCard = Color(0xFF14171F);
  static const Color _darkCardBorder = Color(0xFF232836);

  Future<void> _saveLookPhoto() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    HapticFeedbackService.mediumImpact();

    try {
      await LookPhotoService.instance.addEntry(
        imageFile: widget.imageFile,
        overallScore: widget.overallScore,
        symmetryScore: widget.symmetryScore,
        skinClarityScore: widget.skinClarityScore,
        eyeHarmonyScore: widget.eyeHarmonyScore,
        aestheticTier: widget.aestheticTier,
        archetype: widget.archetype,
        strengths: widget.strengths,
        summary: widget.summary,
        recommendations: widget.recommendations,
        // The engine that actually produced these numbers. It used to be a
        // literal, which meant a reconstruction and a frontal-frame measurement
        // were stored under the same name.
        engine: widget.engine ?? 'On-Device Landmark Geometry (local)',
        engineDetail: widget.engineDetail,
        measurements: widget.measurements,
        // The geometry this screen is showing, not the one it was handed. A
        // stored entry reopened from the gallery has its mesh read from the
        // sidecar, and re-saving it must keep that geometry rather than write an
        // entry whose meshMeta refers to a sidecar nobody recreated.
        meshScan: _meshScan,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Face progress saved to today's diary!"),
          behavior: SnackBarBehavior.floating,
          backgroundColor: _neonLime,
          duration: Duration(seconds: 2),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Failed to save: $e"),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      setState(() => _isSaving = false);
    }
  }

  void _showSharePromoModal() {
    HapticFeedbackService.instance.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildMarketingShareSheet(ctx),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0C10),
      appBar: GlobalAppBar(
        title: "BIOMETRIC LOOKMAXING",
        actions: [
          IconButton(
            tooltip: "Share Rating Card",
            icon: const Icon(LucideIcons.share_2, color: _neonLime),
            onPressed: _showSharePromoModal,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: DesignConstants.screenPaddingHorizontal,
                  vertical: DesignConstants.spacingM,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // --- The scan's own surface, then the photographs ---
                    // The surface comes first when there is one: it is what the
                    // scan built, and it can be turned over. The photographs it
                    // was fused from sit underneath it.
                    _buildTopSection(),

                    const SizedBox(height: DesignConstants.spacingL),

                    // --- Circular Biometric Score Gauge ---
                    _buildScoreGaugeCard(theme),

                    const SizedBox(height: DesignConstants.spacingM),

                    // --- Gaussian Population Distribution Curve ---
                    GaussianPercentileWidget(
                      score: widget.overallScore,
                      accentColor: _neonLime,
                    ),

                    const SizedBox(height: DesignConstants.spacingL),

                    // --- Standout Assets / Verified Strengths ---
                    if (widget.strengths.isNotEmpty) ...[
                      _buildSectionHeader("Key Facial Assets", LucideIcons.shield_check),
                      const SizedBox(height: DesignConstants.spacingS),
                      _buildStrengthsSection(),
                      const SizedBox(height: DesignConstants.spacingL),
                    ],

                    // --- Segmented Biometric Metrics Breakdown ---
                    // "Ratings", not "Measured Ratings": on the BYOK path these
                    // values are the external model's own assessment, while the
                    // geometry below is what the device actually measured.
                    _buildSectionHeader("Ratings", LucideIcons.sliders_horizontal),
                    const SizedBox(height: DesignConstants.spacingS),
                    _buildMetricsCard(theme, isDark),

                    const SizedBox(height: DesignConstants.spacingL),

                    // --- A capture that could not be fused ---
                    // The scan screen no longer pretends three stills were one 3D
                    // capture, so the absence is reported here — with the reason
                    // the capture gave, not a generic apology.
                    if (!(_meshScan?.hasGeometry ?? false) &&
                        widget.meshScan != null) ...[
                      _buildSectionHeader(
                        "Reconstructed Surface",
                        LucideIcons.box,
                      ),
                      const SizedBox(height: DesignConstants.spacingS),
                      _buildLimitsCard([
                        _meshScan?.unavailableReason ??
                            'This capture could not be fused into a surface.',
                        'The measurements below come from the frontal frame '
                            'alone, so they describe what one photograph can '
                            'show and no more.',
                      ]),
                      const SizedBox(height: DesignConstants.spacingL),
                    ],

                    // --- Measured geometry from the capture ---
                    // No longer called "3D Biometric Geometry (FaceAnything)":
                    // on-device these are 2D landmark measurements from one
                    // frontal frame, and the name claimed both a reconstruction
                    // pipeline and a depth that were not running.
                    if (widget.measurements != null && widget.measurements!.isNotEmpty) ...[
                      _buildSectionHeader(
                        (_meshScan?.hasGeometry ?? false)
                            ? "Measured Geometry (multi-view reconstruction)"
                            : "Measured Geometry (frontal capture)",
                        LucideIcons.box,
                      ),
                      const SizedBox(height: DesignConstants.spacingS),
                      _build3dGeometryCard(theme, isDark),
                      const SizedBox(height: DesignConstants.spacingL),

                      _buildSectionHeader("Measured From", LucideIcons.ruler),
                      const SizedBox(height: DesignConstants.spacingS),
                      _buildProvenanceCard(theme, isDark),
                      const SizedBox(height: DesignConstants.spacingL),
                    ],

                    // --- AI Facial Assessment ---
                    if (widget.summary.isNotEmpty) ...[
                      _buildSectionHeader("Aesthetician Assessment", LucideIcons.sparkles),
                      const SizedBox(height: DesignConstants.spacingS),
                      _buildAssessmentCard(theme),
                      const SizedBox(height: DesignConstants.spacingL),
                    ],

                    // --- Actionable Protocols ---
                    if (widget.recommendations.isNotEmpty) ...[
                      _buildSectionHeader("Optimization Protocols", LucideIcons.flame),
                      const SizedBox(height: DesignConstants.spacingS),
                      _buildProtocolsCard(theme),
                      const SizedBox(height: DesignConstants.spacingL),
                    ],

                    // --- Marketing Share Prompt Button ---
                    OutlinedButton.icon(
                      onPressed: _showSharePromoModal,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: BorderSide(color: _neonLime.withValues(alpha: 0.6)),
                        backgroundColor: _neonLime.withValues(alpha: 0.05),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                        ),
                      ),
                      icon: const Icon(LucideIcons.sparkles, color: _neonLime, size: 18),
                      label: const Text(
                        "EXPORT MARKETING RATING CARD",
                        style: TextStyle(
                          color: _neonLime,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          fontSize: 13,
                        ),
                      ),
                    ),

                    const SizedBox(height: DesignConstants.spacingM),
                  ],
                ),
              ),
            ),

            // --- Bottom Action Controls ---
            Container(
              padding: const EdgeInsets.all(DesignConstants.screenPaddingHorizontal),
              decoration: BoxDecoration(
                color: const Color(0xFF0F1218),
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                        ),
                      ),
                      child: const Text(
                        "Retake",
                        style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: DesignConstants.spacingM),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: _isSaving ? null : _saveLookPhoto,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _primaryViolet,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                        ),
                        elevation: 4,
                        shadowColor: _primaryViolet.withValues(alpha: 0.5),
                      ),
                      icon: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(LucideIcons.check, color: Colors.white, size: 20),
                      label: Text(
                        _isSaving ? "Saving..." : "Save to Diary",
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Hero Portrait Card
  // ---------------------------------------------------------------------------
  /// The top of the report.
  ///
  /// With a reconstruction in hand the surface leads — in the capture's own
  /// colours when they could be projected onto it, and one tap from the plain
  /// geometry — and the photographs follow it. Without one, the photographs are
  /// the top of the report, exactly as they were before the mesh existed.
  Widget _buildTopSection() {
    final mesh = _meshScan?.reconstruction;
    // The photoreal relief stands on its own: a capture whose frames never
    // fused still has a photo view to show, so the viewer is built for the
    // relief alone and the mesh blocks stay out when there is no mesh.
    final relief = _meshScan?.relief;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isLoadingMesh) ...[
          _buildSectionHeader("Reconstructed Surface", LucideIcons.box),
          const SizedBox(height: DesignConstants.spacingS),
          const Text(
            'Reading the stored reconstruction…',
            style: TextStyle(color: Colors.white38, fontSize: 12),
          ),
          const SizedBox(height: DesignConstants.spacingL),
        ] else if (mesh != null || relief != null) ...[
          FaceMeshViewer(
            reconstruction: mesh ?? _emptyReconstructionForRelief(),
            // The frontal capture: the one frame every region the texture covers
            // was actually seen in.
            textureFile: widget.imageFile,
            // The photoreal relief travels inside the scan result — fresh from
            // the capture or read back from the stored sidecar — so the photo
            // view exists wherever the depth pass produced it.
            relief: relief,
          ),
          if (_meshScan?.reliefStatus != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _meshScan!.reliefStatus!,
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
          const SizedBox(height: DesignConstants.spacingM),
          if (_meshScan!.limits.isNotEmpty) ...[
            _buildSectionHeader(
              "What This Capture Could Not Measure",
              LucideIcons.info,
            ),
            const SizedBox(height: DesignConstants.spacingS),
            _buildLimitsCard(_meshScan!.limits),
            const SizedBox(height: DesignConstants.spacingL),
          ],
        ] else if (_meshScan?.reliefStatus != null) ...[
          // Neither a mesh nor a relief exists, so there is no viewer to hang
          // the outcome under — but a photo view that failed must still say so
          // and why, rather than leave the report looking as it did before the
          // feature existed.
          Padding(
            padding: const EdgeInsets.only(bottom: DesignConstants.spacingM),
            child: Text(
              _meshScan!.reliefStatus!,
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ),
        ],
        _buildHeroPortraitCard(),
        if (widget.leftImageFile != null || widget.rightImageFile != null) ...[
          const SizedBox(height: 28),
          _buildMultiAngleSelector(),
        ],
      ],
    );
  }

  Widget _buildHeroPortraitCard() {
    return Center(
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // Frame with subtle neon glow
          Container(
            width: 250,
            height: 310,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _neonLime.withValues(alpha: 0.5),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: _neonLime.withValues(alpha: 0.2),
                  blurRadius: 28,
                  spreadRadius: -4,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.8),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  _currentDisplayImage,
                  key: ValueKey(_currentDisplayImage.path),
                  fit: BoxFit.cover,
                ),
                // Subtle dark vignette at top and bottom
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.55),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.75),
                      ],
                      stops: const [0.0, 0.4, 1.0],
                    ),
                  ),
                ),
                // Verified Biometric Pill on top left
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _neonLime.withValues(alpha: 0.8),
                        width: 1.0,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.scan_face, color: _neonLime, size: 13),
                        SizedBox(width: 5),
                        Text(
                          "BIOMETRICS VERIFIED",
                          style: TextStyle(
                            color: _neonLime,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Floating Aesthetic Tier Badge overlapping bottom
          Positioned(
            bottom: -16,
            child: InkWell(
              onTap: () {
                HapticFeedbackService.mediumImpact();
                LooksmaxTierSheet.show(context, widget.overallScore);
              },
              borderRadius: BorderRadius.circular(24),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFF161924),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _primaryViolet.withValues(alpha: 0.6),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: _primaryViolet.withValues(alpha: 0.25),
                      blurRadius: 18,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.crown, color: _accentViolet, size: 16),
                    const SizedBox(width: 8),
                    if (widget.aestheticTier.isNotEmpty)
                      Text(
                        widget.aestheticTier,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 12.5,
                          letterSpacing: 0.8,
                        ),
                      ),
                    const SizedBox(width: 6),
                    const Icon(LucideIcons.chevron_right, color: _accentViolet, size: 14),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The honest list of what this capture could not reach, stated plainly
  /// rather than left for the reader to infer from missing rows.
  Widget _buildLimitsCard(List<String> limits) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF14171F),
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
        border: Border.all(color: const Color(0xFF232836)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final limit in limits)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Icon(
                      LucideIcons.dot,
                      size: 14,
                      color: Color(0xFFA78BFA),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      limit,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMultiAngleSelector() {
    final angles = [
      (label: "01 FRONT", file: widget.imageFile, index: 0),
      if (widget.leftImageFile != null)
        (label: "02 LEFT", file: widget.leftImageFile!, index: 1),
      if (widget.rightImageFile != null)
        (label: "03 RIGHT", file: widget.rightImageFile!, index: 2),
    ];

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: angles.map((a) {
        final isSelected = _selectedAngleIndex == a.index;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: InkWell(
            onTap: () {
              HapticFeedbackService.instance.lightImpact();
              setState(() => _selectedAngleIndex = a.index);
            },
            borderRadius: BorderRadius.circular(20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected
                    ? _neonLime.withValues(alpha: 0.15)
                    : const Color(0xFF14171F),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected ? _neonLime : const Color(0xFF232836),
                  width: isSelected ? 1.5 : 1.0,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: _neonLime.withValues(alpha: 0.25),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.file(
                      a.file,
                      width: 22,
                      height: 22,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    a.label,
                    style: TextStyle(
                      color: isSelected ? _neonLime : Colors.white70,
                      fontSize: 11,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  // ---------------------------------------------------------------------------
  // Score Gauge Card
  // ---------------------------------------------------------------------------
  Widget _buildScoreGaugeCard(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(DesignConstants.spacingL),
      decoration: BoxDecoration(
        color: _darkCard,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: _darkCardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          // Circular arc representation
          SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(96, 96),
                  painter: _RadialScorePainter(
                    score: widget.overallScore,
                    primaryColor: _primaryViolet,
                    secondaryColor: _accentViolet,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.overallScore.toStringAsFixed(1),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const Text(
                      "/ 10.0",
                      style: TextStyle(
                        color: _accentViolet,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: DesignConstants.spacingL),

          // Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.archetype.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _neonLime.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _neonLime.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      "ARCHETYPE: ${widget.archetype.toUpperCase()}",
                      style: const TextStyle(
                        color: _neonLime,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  // Was "measured symmetry, jawline definition, and skin
                  // clarity". Nothing here measures a jawline, and "skin
                  // clarity" is a luminance variance — so the line now names the
                  // quantities that actually went into the scan.
                  "Evaluated from detected landmarks: midline symmetry, eye-line levelness and photo luminance variance.",
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Key Strengths
  // ---------------------------------------------------------------------------
  Widget _buildStrengthsSection() {
    return Column(
      children: widget.strengths.map((item) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _darkCard,
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
            border: Border.all(color: _neonLime.withValues(alpha: 0.2)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: _neonLime.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(LucideIcons.check, color: _neonLime, size: 14),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  item,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // ---------------------------------------------------------------------------
  // Biometric Breakdown Card
  // ---------------------------------------------------------------------------

  /// The three per-dimension readings, each named for the quantity behind it.
  ///
  /// Removed here: Jawline Angularity, Cheekbone Prominence and Grooming & Hair
  /// Styling. None of them had a measurement behind it — the jawline number came
  /// from a face-box ÷ eye-spacing ratio, and the other two were arithmetic
  /// blends of scores that were already displayed. Rows are also conditional now:
  /// a dimension the scan did not produce is left out rather than filled in.
  Widget _buildMetricsCard(ThemeData theme, bool isDark) {
    final rows = <Widget>[
      if (widget.symmetryScore != null)
        _buildSegmentedMetricRow(
          title: "Midline Symmetry",
          score: widget.symmetryScore!,
          tag: "Paired landmarks against the facial midline",
          icon: LucideIcons.scale,
          accentColor: _primaryViolet,
        ),
      if (widget.eyeHarmonyScore != null)
        _buildSegmentedMetricRow(
          title: "Eye-Line Levelness",
          score: widget.eyeHarmonyScore!,
          tag: "Interocular line tilt",
          icon: LucideIcons.eye,
          accentColor: _primaryViolet,
        ),
      if (widget.skinClarityScore != null)
        _buildSegmentedMetricRow(
          title: "Dermal Uniformity",
          score: widget.skinClarityScore!,
          tag: "Photo luminance variance across the cheeks",
          icon: LucideIcons.sparkles,
          accentColor: _accentViolet,
        ),
    ];

    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      decoration: BoxDecoration(
        color: _darkCard,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: _darkCardBorder),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              const Divider(
                  height: 22, thickness: 0.6, color: Color(0xFF232836)),
            rows[i],
          ],
        ],
      ),
    );
  }

  /// Reads one measurement out of the scan payload.
  ///
  /// Returns null when the scan did not produce it. The previous version
  /// defaulted every missing value to a plausible constant — `'121.5'` for the
  /// gonial angle, `'142.5'` for a cheekbone width in millimetres — so a row
  /// could show a number no scan had taken. A measurement a scan did not take is
  /// not a measurement, so the row is simply left out.
  ({String value, double confidence})? _metric(
    Map<String, dynamic> m,
    String key,
    String Function(String raw) format,
  ) {
    final entry = m[key];
    if (entry is! Map) return null;
    final raw = entry['value'];
    if (raw == null) return null;
    final confidence = (entry['confidence'] as num?)?.toDouble() ?? 0.0;
    return (value: format(raw.toString()), confidence: confidence);
  }

  Widget _build3dGeometryCard(ThemeData theme, bool isDark) {
    final m = widget.measurements ?? {};

    // Keys are the ones the on-device analyser emits. The card used to look for
    // `gonial_angle`, `bizygomatic_width` and `mandible_to_cheekbone_ratio`,
    // none of which can be measured from a single frontal frame, so those rows
    // could only ever have been blank on an on-device scan.
    final thirds = _metric(m, 'facial_thirds', (raw) => raw);
    final fwhr =
        _metric(m, 'facial_width_to_height_ratio', (raw) => raw);
    final totalFaceWidthRatio =
        _metric(m, 'face_width_to_interocular_ratio', (raw) => '$raw×');
    final interocularTilt =
        _metric(m, 'interocular_line_tilt', (raw) => '$raw°');
    final asymmetry =
        _metric(m, 'midline_asymmetry', (raw) => '$raw%');
    final cheekDeviation =
        _metric(m, 'cheek_luminance_std_dev', (raw) => raw);
    final pose = _metric(m, 'head_pose', (raw) => raw);

    final metricRows = <Widget>[
      if (thirds != null)
        _build3dMetricItem(
          label: "Vertical Facial Thirds",
          value: thirds.value,
          detail: "Forehead : Midface : Lower Face",
          confidence: thirds.confidence,
          icon: LucideIcons.split,
        ),
      if (fwhr != null)
        _build3dMetricItem(
          label: "Facial Width-to-Height (fWHR)",
          value: fwhr.value,
          detail: "Face Width to Height",
          confidence: fwhr.confidence,
          icon: LucideIcons.maximize_2,
        ),
      if (totalFaceWidthRatio != null)
        _build3dMetricItem(
          label: "Face Width / Interocular",
          value: totalFaceWidthRatio.value,
          detail: "Scale-free: eye spacing",
          confidence: totalFaceWidthRatio.confidence,
          icon: LucideIcons.ruler,
        ),
      if (interocularTilt != null)
        _build3dMetricItem(
          label: "Interocular Line Tilt",
          value: interocularTilt.value,
          detail: "Angle between the eye centres",
          confidence: interocularTilt.confidence,
          icon: LucideIcons.eye,
        ),
      if (asymmetry != null)
        _build3dMetricItem(
          label: "Midline Asymmetry",
          value: asymmetry.value,
          detail: "Mean offset of paired landmarks (lower is more symmetric)",
          confidence: asymmetry.confidence,
          icon: LucideIcons.scale,
        ),
      if (cheekDeviation != null)
        _build3dMetricItem(
          label: "Cheek Luminance Deviation",
          value: cheekDeviation.value,
          detail: "Photo uniformity, not a skin diagnosis",
          confidence: cheekDeviation.confidence,
          icon: LucideIcons.sparkles,
        ),
      if (pose != null)
        _build3dMetricItem(
          label: "Head Pose (this capture)",
          value: pose.value,
          detail: "Measured for this frame only",
          confidence: pose.confidence,
          icon: LucideIcons.compass,
        ),
    ];

    return Container(
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      decoration: BoxDecoration(
        color: _darkCard,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(LucideIcons.box, color: Color(0xFFA78BFA), size: 16),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "MEASURED FACE GEOMETRY",
                      style: TextStyle(
                        color: Color(0xFFA78BFA),
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Text(
                      "Derived from this scan's own landmarks",
                      style: TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.4)),
                ),
                child: const Text(
                  "MEASURED",
                  style: TextStyle(
                    color: Color(0xFFA78BFA),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, thickness: 0.6, color: Color(0xFF232836)),
          const SizedBox(height: 12),
          for (var i = 0; i < metricRows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            metricRows[i],
          ],
          if (metricRows.isEmpty)
            const Text(
              'This scan did not produce any measurements.',
              style: TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
        ],
      ),
    );
  }

  /// Every number the scan reported, alongside the landmarks it came from.
  ///
  /// This panel is the point of the rewrite: the geometry rows used to arrive
  /// with no stated input at all, so nothing on screen could be checked. Here
  /// each row carries its value, its unit, how it was obtained and the raw
  /// inputs behind it — and a value with no traceable input is visible as
  /// exactly that.
  /// What produced the numbers: the engine, and the detail line when there is
  /// one. An entry saved without a detail line still names its engine, because
  /// a reconstruction and a frontal-frame measurement must not read alike.
  String? get _provenanceEngineLine {
    final detail = widget.engineDetail;
    final engine = widget.engine;
    if (detail == null || detail.isEmpty) return engine;
    if (engine == null || engine.isEmpty) return detail;
    return '$engine\n$detail';
  }

  Widget _buildProvenanceCard(ThemeData theme, bool isDark) {
    final entries = <MapEntry<String, Map<String, dynamic>>>[];
    for (final entry in (widget.measurements ?? {}).entries) {
      final value = entry.value;
      if (value is Map) {
        entries.add(MapEntry(entry.key, value.cast<String, dynamic>()));
      }
    }
    if (entries.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      decoration: BoxDecoration(
        color: _darkCard,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: _darkCardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_provenanceEngineLine != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  const Icon(LucideIcons.cpu, size: 14, color: _accentViolet),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _provenanceEngineLine!,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              const Divider(
                  height: 18, thickness: 0.5, color: Color(0xFF232836)),
            _buildProvenanceRow(entries[i].value),
          ],
        ],
      ),
    );
  }

  Widget _buildProvenanceRow(Map<String, dynamic> measurement) {
    final label = measurement['label'] as String? ?? 'Measurement';
    final value = measurement['value']?.toString() ?? '—';
    final unit = measurement['unit'] as String? ?? '';
    final source = measurement['source'] as String? ?? 'source not recorded';
    final confidence = (measurement['confidence'] as num?)?.toDouble();
    final inputs = (measurement['inputs'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];

    final muted = Colors.white.withValues(alpha: 0.5);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              value,
              style: const TextStyle(
                color: _accentViolet,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        if (unit.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(unit, style: TextStyle(color: muted, fontSize: 10.5)),
        ],
        const SizedBox(height: 2),
        Text(
          'Source: $source',
          style: TextStyle(color: muted, fontSize: 10.5),
        ),
        if (confidence != null) ...[
          const SizedBox(height: 2),
          Text(
            'Confidence ${(confidence * 100).round()}% (uncalibrated tolerance)',
            style: TextStyle(color: muted, fontSize: 10.5),
          ),
        ],
        for (final input in inputs) ...[
          const SizedBox(height: 2),
          Text(
            input,
            style: TextStyle(
              color: muted.withValues(alpha: 0.8),
              fontSize: 10.5,
              height: 1.3,
            ),
          ),
        ],
      ],
    );
  }

  Widget _build3dMetricItem({
    required String label,
    required String value,
    required String detail,
    required double confidence,
    required IconData icon,
  }) {
    final confPct = (confidence * 100).toInt();

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, color: const Color(0xFFA78BFA), size: 14),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                detail,
                style: const TextStyle(
                  color: Colors.white38,
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Color(0xFFA78BFA),
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              "$confPct% CONF",
              style: TextStyle(
                color: confPct >= 90 ? const Color(0xFF34D399) : Colors.white38,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSegmentedMetricRow({
    required String title,
    required double score,
    required String tag,
    required IconData icon,
    required Color accentColor,
  }) {
    final percent = (score / 10.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: accentColor),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              "${score.toStringAsFixed(1)} / 10",
              style: TextStyle(
                color: accentColor,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              tag,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 11,
              ),
            ),
            Text(
              // Was "${(percent * 100).round()}% RATIO" — a percentage invented
              // from a 1-10 score, which reads as though a ratio had been
              // measured in percent when it had not.
              "1-10 SCALE",
              style: TextStyle(
                color: accentColor.withValues(alpha: 0.8),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        // Gradient styled bar
        Container(
          height: 7,
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFF1B1E28),
            borderRadius: BorderRadius.circular(4),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: percent,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    accentColor.withValues(alpha: 0.7),
                    accentColor,
                  ],
                ),
                borderRadius: BorderRadius.circular(4),
                boxShadow: [
                  BoxShadow(
                    color: accentColor.withValues(alpha: 0.3),
                    blurRadius: 6,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Aesthetician Assessment Card
  // ---------------------------------------------------------------------------
  Widget _buildAssessmentCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(DesignConstants.spacingM),
      decoration: BoxDecoration(
        color: _darkCard,
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
        border: Border.all(color: _darkCardBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _neonLime.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(LucideIcons.sparkles, color: _neonLime, size: 18),
          ),
          const SizedBox(width: DesignConstants.spacingM),
          Expanded(
            child: Text(
              widget.summary,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                height: 1.45,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Actionable Protocols
  // ---------------------------------------------------------------------------
  Widget _buildProtocolsCard(ThemeData theme) {
    return Column(
      children: widget.recommendations.map((tip) {
        Color tagColor = _neonLime;
        String category = "PROTOCOL";
        String cleanTip = tip;

        if (tip.startsWith("[Dermal]")) {
          tagColor = _cyanGlow;
          category = "DERMAL HEALTH";
          cleanTip = tip.replaceFirst("[Dermal]", "").trim();
        } else if (tip.startsWith("[Structure]")) {
          tagColor = _neonLime;
          category = "STRUCTURAL HARMONY";
          cleanTip = tip.replaceFirst("[Structure]", "").trim();
        } else if (tip.startsWith("[Grooming]")) {
          tagColor = _electricGold;
          category = "GROOMING RITUAL";
          cleanTip = tip.replaceFirst("[Grooming]", "").trim();
        }

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(DesignConstants.spacingM),
          decoration: BoxDecoration(
            color: _darkCard,
            borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
            border: Border.all(color: tagColor.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: tagColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: tagColor.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      category,
                      style: TextStyle(
                        color: tagColor,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Icon(LucideIcons.arrow_up_right, color: tagColor.withValues(alpha: 0.7), size: 14),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                cleanTip,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // ---------------------------------------------------------------------------
  // Section Header
  // ---------------------------------------------------------------------------
  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 15, color: _neonLime),
        const SizedBox(width: 8),
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            color: _neonLime,
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Social Marketing Share Sheet (Promo Card for Screenshotting)
  // ---------------------------------------------------------------------------
  Widget _buildMarketingShareSheet(BuildContext sheetContext) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(
        color: Color(0xFF0C0E14),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(LucideIcons.sparkles, color: _neonLime, size: 18),
                  SizedBox(width: 8),
                  Text(
                    "MARKETING PROMO CARD",
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, color: Colors.white60),
                onPressed: () => Navigator.of(sheetContext).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Screenshot Target Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF131722), Color(0xFF0D1018)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _neonLime.withValues(alpha: 0.5), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: _neonLime.withValues(alpha: 0.25),
                  blurRadius: 20,
                  spreadRadius: -2,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Branding Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(LucideIcons.activity, color: _neonLime, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      "STARTMAXING • AI LOOKSMAXING".toUpperCase(),
                      style: const TextStyle(
                        color: _neonLime,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Photo + Score Badge
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.file(
                        widget.imageFile,
                        width: 110,
                        height: 140,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.overallScore.toStringAsFixed(1),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1,
                          ),
                        ),
                        const Text(
                          "/ 10.0 AESTHETIC SCORE",
                          style: TextStyle(
                            color: _accentViolet,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (widget.aestheticTier.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: _primaryViolet.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _primaryViolet.withValues(alpha: 0.6)),
                            ),
                            child: Text(
                              widget.aestheticTier,
                              style: const TextStyle(
                                color: _accentViolet,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Mini metric indicators
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildMiniBadge("Symmetry", widget.symmetryScore),
                    _buildMiniBadge("Dermal", widget.skinClarityScore),
                    _buildMiniBadge("Eyes", widget.eyeHarmonyScore),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("Rating Card ready for screenshots / story sharing!"),
                  backgroundColor: _neonLime,
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _primaryViolet,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
              ),
            ),
            icon: const Icon(LucideIcons.camera, color: Colors.white, size: 18),
            label: const Text(
              "TAKE SCREENSHOT TO SHARE",
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// One share-card badge. Takes a nullable score and renders `--` when the
  /// scan did not produce that dimension, rather than substituting another
  /// number for it.
  Widget _buildMiniBadge(String label, double? score) {
    return Column(
      children: [
        Text(
          score?.toStringAsFixed(1) ?? '--',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label.toUpperCase(),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Custom Radial Score Gauge Painter
// -----------------------------------------------------------------------------
class _RadialScorePainter extends CustomPainter {
  final double score;
  final Color primaryColor;
  final Color secondaryColor;

  _RadialScorePainter({
    required this.score,
    required this.primaryColor,
    required this.secondaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 10) / 2;

    // Track paint
    final trackPaint = Paint()
      ..color = const Color(0xFF1E222D)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.0
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    // Progress arc paint with gradient
    final sweepAngle = (score / 10.0).clamp(0.0, 1.0) * 2 * math.pi;
    final progressPaint = Paint()
      ..shader = SweepGradient(
        colors: [primaryColor, secondaryColor, primaryColor],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.0
      ..strokeCap = StrokeCap.round;

    // Start at top (-pi / 2)
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweepAngle,
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _RadialScorePainter oldDelegate) {
    return oldDelegate.score != score;
  }
}
