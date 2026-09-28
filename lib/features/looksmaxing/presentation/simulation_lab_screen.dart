// lib/features/looksmaxing/presentation/simulation_lab_screen.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/global_app_bar.dart';
import '../data/look_photo_service.dart';

enum LabCategory { hair, eyes, face, skin, eyebrows }

class SimulationLabScreen extends StatefulWidget {
  const SimulationLabScreen({super.key});

  @override
  State<SimulationLabScreen> createState() => _SimulationLabScreenState();
}

class _SimulationLabScreenState extends State<SimulationLabScreen> {
  LabCategory _activeCategory = LabCategory.face;
  bool _showOriginal = false;

  // --- Morph Parameters ---
  // Hair
  int _selectedHairColorIndex = 0;
  String _selectedHairTexture = 'Straight';

  // Eyes
  int _selectedEyeColorIndex = 0;
  int _canthalTiltDegrees = 0; // -4 to +4
  int _eyeSpacingMm = 0; // -4 to +4

  // Face
  int _jawlineDefinition = 0; // -4 to +4
  int _faceFatPercent = 0; // -4 to +4

  // Skin
  int _selectedSkinToneIndex = 1;
  int _skinSmoothnessPercent = 0; // -4 to +4

  // Eyebrows
  int _selectedBrowColorIndex = 0;
  int _eyebrowThickness = 0; // -4 to +4
  int _eyebrowArchHeight = 0; // -4 to +4
  int _interbrowDistance = 0; // -4 to +4

  static const Color _neonLime = Color(0xFF5A6187);
  static const Color _cyanGlow = Color(0xFF00E5FF);

  // Swatches
  static const List<Color> _hairColors = [
    Color(0xFF101012), // Jet Black
    Color(0xFF2C1B14), // Espresso
    Color(0xFF4A2E1B), // Chestnut
    Color(0xFF6A4E32), // Honey Brown
    Color(0xFF9E8160), // Ash Blonde
    Color(0xFFCBB677), // Golden Blonde
    Color(0xFFE5DECE), // Platinum
    Color(0xFF8A331A), // Copper Red
    Color(0xFF5E2218), // Auburn
    Color(0xFF606670), // Slate Silver
  ];

  static const List<Color> _eyeColors = [
    Color(0xFF3B2314), // Deep Espresso
    Color(0xFF8A5A2B), // Amber
    Color(0xFF6B5838), // Hazel
    Color(0xFF2E5E3B), // Forest Green
    Color(0xFF108E50), // Emerald
    Color(0xFF20639B), // Ocean Blue
    Color(0xFF4FACFE), // Ice Blue
    Color(0xFF607285), // Steel Grey
    Color(0xFFD4AF37), // Honey
    Color(0xFF6B4C85), // Amethyst
  ];

  static const List<Color> _skinTones = [
    Color(0xFFFDE4D0), // Fitzpatrick I
    Color(0xFFF3D0B5), // Fitzpatrick II
    Color(0xFFE2B997), // Fitzpatrick III
    Color(0xFFC79873), // Fitzpatrick IV
    Color(0xFFA56F4B), // Fitzpatrick V
    Color(0xFF7A4A28), // Fitzpatrick VI
    Color(0xFF563216), // Deep Bronze
    Color(0xFF42240E), // Espresso Warm
    Color(0xFF301A0B), // Ebony Rich
    Color(0xFF1E1007), // Obsidian
  ];

  void _resetAll() {
    HapticFeedbackService.mediumImpact();
    setState(() {
      _selectedHairColorIndex = 0;
      _selectedHairTexture = 'Straight';
      _selectedEyeColorIndex = 0;
      _canthalTiltDegrees = 0;
      _eyeSpacingMm = 0;
      _jawlineDefinition = 0;
      _faceFatPercent = 0;
      _selectedSkinToneIndex = 1;
      _skinSmoothnessPercent = 0;
      _selectedBrowColorIndex = 0;
      _eyebrowThickness = 0;
      _eyebrowArchHeight = 0;
      _interbrowDistance = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("All simulation parameters reset to baseline (0)"),
        duration: Duration(seconds: 1),
      ),
    );
  }

  void _exportTransformation() {
    HapticFeedbackService.mediumImpact();
    // Nothing is persisted or exported yet. The old message claimed the
    // simulation profile had been saved, which was simply not true.
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Preview only — these adjustments are not saved."),
        backgroundColor: _neonLime,
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final latestPhoto = LookPhotoService.instance.allEntries.isNotEmpty
        ? LookPhotoService.instance.allEntries.first
        : null;

    return Scaffold(
      backgroundColor: const Color(0xFF090B0E),
      appBar: GlobalAppBar(
        title: "THE LAB ✨",
        actions: [
          IconButton(
            tooltip: "Reset All",
            icon: const Icon(LucideIcons.rotate_ccw, color: Colors.white70, size: 20),
            onPressed: _resetAll,
          ),
          IconButton(
            tooltip: "Simulation Info",
            icon: const Icon(LucideIcons.info, color: _neonLime, size: 20),
            onPressed: _exportTransformation,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Preview Viewport
            Expanded(
              flex: 5,
              child: Container(
                margin: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF12151D),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: _cyanGlow.withValues(alpha: 0.3)),
                  boxShadow: [
                    BoxShadow(
                      color: _cyanGlow.withValues(alpha: 0.15),
                      blurRadius: 20,
                      spreadRadius: -4,
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  alignment: Alignment.center,
                  fit: StackFit.expand,
                  children: [
                    // Canvas / Photo with morph filter
                    if (latestPhoto != null && File(latestPhoto.imagePath).existsSync())
                      Image.file(
                        File(latestPhoto.imagePath),
                        fit: BoxFit.cover,
                      )
                    else
                      CustomPaint(
                        painter: _BiometricFaceMeshPainter(
                          canthalTilt: _showOriginal ? 0 : _canthalTiltDegrees,
                          jawlineDefinition: _showOriginal ? 0 : _jawlineDefinition,
                          eyeColor: _eyeColors[_selectedEyeColorIndex],
                          skinTone: _skinTones[_selectedSkinToneIndex],
                        ),
                      ),

                    // Simulation Morph Overlay Shading
                    if (!_showOriginal)
                      CustomPaint(
                        painter: _SimulationMorphOverlayPainter(
                          canthalTilt: _canthalTiltDegrees,
                          jawlineDefinition: _jawlineDefinition,
                          faceFatPercent: _faceFatPercent,
                          skinSmoothness: _skinSmoothnessPercent,
                          eyeColor: _eyeColors[_selectedEyeColorIndex],
                          tintColor: _cyanGlow,
                        ),
                      ),

                    // Top Left Parameter Pill
                    Positioned(
                      top: 12,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: _neonLime.withValues(alpha: 0.6)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _showOriginal ? LucideIcons.rotate_ccw : LucideIcons.sparkles,
                              color: _neonLime,
                              size: 13,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _showOriginal ? "ORIGINAL BASELINE" : "SIMULATION PREVIEW",
                              style: const TextStyle(
                                color: _neonLime,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Bottom Floating Compare Button
                    Positioned(
                      bottom: 12,
                      child: GestureDetector(
                        onTapDown: (_) => setState(() => _showOriginal = true),
                        onTapUp: (_) => setState(() => _showOriginal = false),
                        onTapCancel: () => setState(() => _showOriginal = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B1F2A),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.split, size: 14, color: Colors.white70),
                              SizedBox(width: 6),
                              Text(
                                "HOLD TO COMPARE ORIGINAL",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Category Bar
            _buildCategoryTabs(),

            // Controls Drawer
            Expanded(
              flex: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: const Color(0xFF0F1218),
                child: SingleChildScrollView(
                  child: _buildControlsForCategory(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryTabs() {
    return Container(
      height: 48,
      decoration: const BoxDecoration(
        color: Color(0xFF0C0E14),
        border: Border(
          top: BorderSide(color: Color(0xFF1C2230)),
          bottom: BorderSide(color: Color(0xFF1C2230)),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: LabCategory.values.map((cat) {
          final isSelected = cat == _activeCategory;
          final title = cat.name.toUpperCase();
          IconData icon;
          switch (cat) {
            case LabCategory.hair:
              icon = LucideIcons.scissors;
              break;
            case LabCategory.eyes:
              icon = LucideIcons.eye;
              break;
            case LabCategory.face:
              icon = LucideIcons.scan_face;
              break;
            case LabCategory.skin:
              icon = LucideIcons.sparkles;
              break;
            case LabCategory.eyebrows:
              icon = LucideIcons.brush;
              break;
          }

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: InkWell(
              onTap: () {
                HapticFeedbackService.instance.lightImpact();
                setState(() => _activeCategory = cat);
              },
              borderRadius: BorderRadius.circular(16),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: isSelected ? _cyanGlow.withValues(alpha: 0.15) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isSelected ? _cyanGlow : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 14, color: isSelected ? _cyanGlow : Colors.white60),
                    const SizedBox(width: 6),
                    Text(
                      title,
                      style: TextStyle(
                        color: isSelected ? _cyanGlow : Colors.white70,
                        fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildControlsForCategory() {
    switch (_activeCategory) {
      case LabCategory.face:
        return Column(
          children: [
            _buildStepperRow(
              title: "Jawline Definition",
              value: _jawlineDefinition,
              min: -4,
              max: 4,
              unit: "",
              icon: LucideIcons.zap,
              onChanged: (v) => setState(() => _jawlineDefinition = v),
            ),
            const SizedBox(height: 12),
            _buildStepperRow(
              title: "Face Fat Percentage",
              value: _faceFatPercent,
              min: -4,
              max: 4,
              unit: "%",
              icon: LucideIcons.scale,
              onChanged: (v) => setState(() => _faceFatPercent = v),
            ),
          ],
        );

      case LabCategory.eyes:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildColorSwatchHeader("Iris Pigment Swatch"),
            const SizedBox(height: 8),
            _buildColorSwatches(_eyeColors, _selectedEyeColorIndex, (i) {
              setState(() => _selectedEyeColorIndex = i);
            }),
            const SizedBox(height: 14),
            _buildStepperRow(
              title: "Canthal Tilt Angle",
              value: _canthalTiltDegrees,
              min: -4,
              max: 4,
              unit: "°",
              icon: LucideIcons.eye,
              onChanged: (v) => setState(() => _canthalTiltDegrees = v),
            ),
            const SizedBox(height: 12),
            _buildStepperRow(
              title: "Interpupillary Distance",
              value: _eyeSpacingMm,
              min: -4,
              max: 4,
              unit: "mm",
              icon: LucideIcons.move_horizontal,
              onChanged: (v) => setState(() => _eyeSpacingMm = v),
            ),
          ],
        );

      case LabCategory.hair:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildColorSwatchHeader("Hair Color Swatch"),
            const SizedBox(height: 8),
            _buildColorSwatches(_hairColors, _selectedHairColorIndex, (i) {
              setState(() => _selectedHairColorIndex = i);
            }),
            const SizedBox(height: 14),
            _buildColorSwatchHeader("Texture & Wave Pattern"),
            const SizedBox(height: 8),
            Row(
              children: ['Straight', 'Wavy', 'Curly', 'Coiled'].map((tex) {
                final isSel = tex == _selectedHairTexture;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        side: BorderSide(
                          color: isSel ? _neonLime : const Color(0xFF262C3A),
                        ),
                        backgroundColor: isSel ? _neonLime.withValues(alpha: 0.12) : Colors.transparent,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () {
                        HapticFeedbackService.instance.lightImpact();
                        setState(() => _selectedHairTexture = tex);
                      },
                      child: Text(
                        tex,
                        style: TextStyle(
                          color: isSel ? _neonLime : Colors.white70,
                          fontSize: 11,
                          fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        );

      case LabCategory.skin:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildColorSwatchHeader("Fitzpatrick Skin Tone Scale"),
            const SizedBox(height: 8),
            _buildColorSwatches(_skinTones, _selectedSkinToneIndex, (i) {
              setState(() => _selectedSkinToneIndex = i);
            }),
            const SizedBox(height: 14),
            _buildStepperRow(
              title: "Dermal Smoothness",
              value: _skinSmoothnessPercent,
              min: -4,
              max: 4,
              unit: "%",
              icon: LucideIcons.sparkles,
              onChanged: (v) => setState(() => _skinSmoothnessPercent = v),
            ),
          ],
        );

      case LabCategory.eyebrows:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildColorSwatchHeader("Eyebrow Color"),
            const SizedBox(height: 8),
            _buildColorSwatches(_hairColors, _selectedBrowColorIndex, (i) {
              setState(() => _selectedBrowColorIndex = i);
            }),
            const SizedBox(height: 14),
            _buildStepperRow(
              title: "Brow Thickness",
              value: _eyebrowThickness,
              min: -4,
              max: 4,
              unit: "%",
              icon: LucideIcons.sliders_horizontal,
              onChanged: (v) => setState(() => _eyebrowThickness = v),
            ),
            const SizedBox(height: 12),
            _buildStepperRow(
              title: "Arch Height",
              value: _eyebrowArchHeight,
              min: -4,
              max: 4,
              unit: "°",
              icon: LucideIcons.arrow_up_right,
              onChanged: (v) => setState(() => _eyebrowArchHeight = v),
            ),
            const SizedBox(height: 12),
            _buildStepperRow(
              title: "Interbrow Distance",
              value: _interbrowDistance,
              min: -4,
              max: 4,
              unit: "mm",
              icon: LucideIcons.move_horizontal,
              onChanged: (v) => setState(() => _interbrowDistance = v),
            ),
          ],
        );
    }
  }

  Widget _buildColorSwatchHeader(String label) {
    return Text(
      label.toUpperCase(),
      style: const TextStyle(
        color: Colors.white70,
        fontSize: 10.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _buildColorSwatches(List<Color> colors, int selectedIdx, Function(int) onSelect) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: colors.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final isSel = index == selectedIdx;
          final color = colors[index];

          return GestureDetector(
            onTap: () {
              HapticFeedbackService.instance.lightImpact();
              onSelect(index);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSel ? _neonLime : Colors.white24,
                  width: isSel ? 2.5 : 1.0,
                ),
                boxShadow: isSel
                    ? [
                        BoxShadow(
                          color: _neonLime.withValues(alpha: 0.4),
                          blurRadius: 8,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: isSel
                  ? const Icon(LucideIcons.check, color: Colors.white, size: 14)
                  : null,
            ),
          );
        },
      ),
    );
  }

  Widget _buildStepperRow({
    required String title,
    required int value,
    required int min,
    required int max,
    required String unit,
    required IconData icon,
    required Function(int) onChanged,
  }) {
    final formattedVal = value > 0 ? "+$value$unit" : "$value$unit";

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF151923),
        borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
        border: Border.all(color: const Color(0xFF222836)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: _cyanGlow),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  formattedVal,
                  style: TextStyle(
                    color: value != 0 ? _neonLime : Colors.white38,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          // Stepper Buttons [-] [+]
          IconButton(
            icon: const Icon(LucideIcons.minus, size: 16, color: Colors.white70),
            onPressed: value > min
                ? () {
                    HapticFeedbackService.instance.lightImpact();
                    onChanged(value - 1);
                  }
                : null,
          ),
          IconButton(
            icon: const Icon(LucideIcons.plus, size: 16, color: Colors.white70),
            onPressed: value < max
                ? () {
                    HapticFeedbackService.instance.lightImpact();
                    onChanged(value + 1);
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class _BiometricFaceMeshPainter extends CustomPainter {
  final int canthalTilt;
  final int jawlineDefinition;
  final Color eyeColor;
  final Color skinTone;

  _BiometricFaceMeshPainter({
    required this.canthalTilt,
    required this.jawlineDefinition,
    required this.eyeColor,
    required this.skinTone,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    // Background head oval
    final headRect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: size.width * 0.58 - (jawlineDefinition * 2),
      height: size.height * 0.72,
    );
    final headPaint = Paint()..color = skinTone.withValues(alpha: 0.6);
    canvas.drawOval(headRect, headPaint);

    // Jawline contour line
    final jawPath = Path();
    jawPath.moveTo(cx - 70 + (jawlineDefinition * 2), cy + 20);
    jawPath.lineTo(cx - 35, cy + 95 - (jawlineDefinition * 3));
    jawPath.lineTo(cx + 35, cy + 95 - (jawlineDefinition * 3));
    jawPath.lineTo(cx + 70 - (jawlineDefinition * 2), cy + 20);

    final jawPaint = Paint()
      ..color = const Color(0xFF00E5FF).withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawPath(jawPath, jawPaint);

    // Eyes with tilt
    final tiltAngle = canthalTilt * 0.035;
    final eyePaint = Paint()..color = eyeColor;

    canvas.save();
    canvas.translate(cx - 40, cy - 25);
    canvas.rotate(tiltAngle);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 22, height: 12), eyePaint);
    canvas.restore();

    canvas.save();
    canvas.translate(cx + 40, cy - 25);
    canvas.rotate(-tiltAngle);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 22, height: 12), eyePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BiometricFaceMeshPainter oldDelegate) => true;
}

class _SimulationMorphOverlayPainter extends CustomPainter {
  final int canthalTilt;
  final int jawlineDefinition;
  final int faceFatPercent;
  final int skinSmoothness;
  final Color eyeColor;
  final Color tintColor;

  _SimulationMorphOverlayPainter({
    required this.canthalTilt,
    required this.jawlineDefinition,
    required this.faceFatPercent,
    required this.skinSmoothness,
    required this.eyeColor,
    required this.tintColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // If skin smoothness is elevated, draw an ambient smoothing blur tint
    if (skinSmoothness > 0) {
      final smoothPaint = Paint()
        ..color = Colors.white.withValues(alpha: (skinSmoothness * 0.03).clamp(0.0, 0.15));
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), smoothPaint);
    }

    // Biometric grid lines
    final gridPaint = Paint()
      ..color = tintColor.withValues(alpha: 0.15)
      ..strokeWidth = 1.0;

    final cx = size.width / 2;
    canvas.drawLine(Offset(cx, 0), Offset(cx, size.height), gridPaint);
    canvas.drawLine(Offset(0, size.height * 0.45), Offset(size.width, size.height * 0.45), gridPaint);
  }

  @override
  bool shouldRepaint(covariant _SimulationMorphOverlayPainter oldDelegate) => true;
}
