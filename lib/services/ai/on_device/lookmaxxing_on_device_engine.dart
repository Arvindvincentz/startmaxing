// lib/services/ai/on_device/lookmaxxing_on_device_engine.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../features/looksmaxing/data/face_mesh_measurement_engine.dart';
import '../../../features/looksmaxing/data/face_mesh_reconstructor.dart';
import '../../../features/looksmaxing/domain/models/face_reconstruction.dart';
import '../../../features/looksmaxing/domain/models/face_scan_result.dart';
import '../coach_context_builder.dart';
import '../lookmaxxing_ai.dart';
import 'facial_landmark_analyzer.dart';

/// Native high-efficiency on-device AI engine for Look Maxxing capabilities.
///
/// Executes local biometric facial feature evaluation, context-aware coaching,
/// and fallback meal extraction without network dependence or API keys.
class LookMaxxingOnDeviceEngine {
  LookMaxxingOnDeviceEngine._();
  static final LookMaxxingOnDeviceEngine instance =
      LookMaxxingOnDeviceEngine._();

  /// Honest engine identity: this is on-device landmark geometry, not a
  /// branded neural network. The old value named a model that does not exist.
  static const String engineVersion = 'On-Device Landmark Geometry (local)';

  /// Measures the frontal capture and reports what the landmarks support.
  ///
  /// Throws [FaceNotDetectedException] when the detector finds no face, or a face
  /// missing the landmarks the measurement depends on.
  ///
  /// When [meshScan] carries a reconstruction, every geometric number comes from
  /// that multi-view geometry instead of from the frontal frame alone, and the
  /// frontal photo supplies only what a photo can: the dermal luminance
  /// statistic, the capture's own head pose, and the pose evidence for the
  /// angles that were shot. The two paths never mix numbers, and the payload
  /// says which one produced it.
  Future<Map<String, dynamic>> analyzeFace({
    required File frontImage,
    File? slightLeftImage,
    File? leftProfileImage,
    File? slightRightImage,
    File? rightProfileImage,
    FaceScanResult? meshScan,
  }) async {
    // 1. Measure the frontal capture from real detector landmarks.
    final geometry = await FacialLandmarkAnalyzer.analyze(frontImage);

    // 2. Confirm a face was present at each additional angle.
    //
    // These frames are pose and liveness evidence, not inputs to the geometry.
    // Every number below comes from the frontal capture's landmark coordinates,
    // and the summary says so rather than implying that three photos produced a
    // reconstruction. Genuine multi-view fusion needs MediaPipe's 478-point mesh
    // and its depth channel, which is not what is running here.
    final verifiedAngles = <String>[];
    final angleFiles = <String, File?>{
      'left': slightLeftImage ?? leftProfileImage,
      'right': slightRightImage ?? rightProfileImage,
    };
    for (final entry in angleFiles.entries) {
      final file = entry.value;
      if (file == null) continue;
      await FacialLandmarkAnalyzer.validateFacePresent(file);
      verifiedAngles.add(entry.key);
    }

    // The photos above are pose and liveness evidence. If a reconstruction is in
    // hand, the geometry — and therefore every score below — comes from that
    // instead of from the frontal frame; the photo analysis keeps supplying only
    // what it alone can see.
    final reconstruction = meshScan?.reconstruction;
    if (reconstruction != null) {
      return _analyzeFromReconstruction(
        scan: meshScan!,
        mesh: reconstruction,
        photo: geometry,
        verifiedAngles: verifiedAngles,
        anglesLine: verifiedAngles.isEmpty
            ? 'frontal capture only'
            : 'frontal capture plus a face at: ${verifiedAngles.join(', ')}',
      );
    }

    final symmetry = geometry.symmetryScore;
    final skin = geometry.dermalUniformityScore;
    final eyeHarmony = geometry.eyeLineLevelnessScore;
    final overall = geometry.proportionMatchScore;

    final tier = _deriveTier(overall);
    final archetype = _deriveArchetype(geometry);

    // Every strength states the measurement behind it. The previous list padded
    // itself out with "Harmonic facial thirds alignment" and "Balanced facial
    // width to height ratio" whenever fewer than three conditions fired, which
    // asserted harmony regardless of what the ratios actually were — the same
    // fabrication in prose that the score floors were in numbers. An empty list
    // is a legitimate outcome and the review screen handles it.
    final strengths = <String>[
      if (geometry.midlineAsymmetryPct <= 2.0)
        'Midline asymmetry of ${geometry.midlineAsymmetryPct.toStringAsFixed(1)}% of interocular distance',
      if (geometry.interocularLineTiltDeg.abs() <= 1.5)
        'Eye line level within ${geometry.interocularLineTiltDeg.abs().toStringAsFixed(1)}°',
      if (geometry.upperThirdRatio >= 0.85 && geometry.upperThirdRatio <= 1.15)
        'Upper third within ${((geometry.upperThirdRatio - 1.0).abs() * 100).toStringAsFixed(0)}% of the 1:1:1 canon',
      if (geometry.lowerThirdRatio >= 0.85 && geometry.lowerThirdRatio <= 1.15)
        'Lower third within ${((geometry.lowerThirdRatio - 1.0).abs() * 100).toStringAsFixed(0)}% of the 1:1:1 canon',
      if (geometry.cheekLuminanceStdDev != null &&
          geometry.cheekLuminanceStdDev! <= 12.0)
        'Cheek luminance deviation of '
            '${geometry.cheekLuminanceStdDev!.toStringAsFixed(1)} (photo uniformity)',
    ];

    // General protocols, not conclusions drawn from this scan. They were always
    // generic advice; they are now labelled as such instead of reading as
    // personalised findings.
    final recommendations = [
      '[Dermal] General protocol: daily broad-spectrum SPF 50+ and a niacinamide or hyaluronic serum.',
      '[Structure] General protocol: upright cervical alignment and orthotropic tongue posture on the hard palate.',
      '[Grooming] General protocol: temple taper and crisp jawline trimming for frame definition.',
    ];

    final measurements = geometry.measurementMap;

    final landmarksLine =
        '${geometry.landmarkCount} landmarks and ${geometry.contourPointCount} face-oval contour points';
    final anglesLine = verifiedAngles.isEmpty
        ? 'frontal capture only'
        : 'frontal capture plus a face at: ${verifiedAngles.join(', ')} (pose evidence, not fused into the geometry)';

    return {
      'isFaceDetected': true,
      'overallScore': overall,
      'symmetryScore': symmetry,
      // Only when the luminance statistic was computed. A key that is absent
      // means "not measured" and the review screen hides the row; a key holding
      // 0.0 would read as a real, terrible rating.
      if (skin != null) 'skinClarityScore': skin,
      'eyeHarmonyScore': eyeHarmony,
      'aestheticTier': tier,
      'archetype': archetype,
      'strengths': strengths.take(4).toList(),
      'summary':
          'Measured on-device from $landmarksLine. Midline asymmetry '
          '${geometry.midlineAsymmetryPct.toStringAsFixed(1)}% of interocular distance, '
          'eye-line tilt ${geometry.interocularLineTiltDeg.toStringAsFixed(1)}°, '
          'vertical thirds ${geometry.upperThirdRatio.toStringAsFixed(2)} : 1.00 : '
          '${geometry.lowerThirdRatio.toStringAsFixed(2)}. Input: $anglesLine. '
          'No depth or millimetre measurement is claimed — a single frontal frame '
          'has no scale reference.',
      'recommendations': recommendations,
      'measurements': measurements,
      'engine': engineVersion,
      'engineDetail': 'ML Kit Face Detection · $landmarksLine',
    };
  }

  /// Reports a scan whose geometry came from a multi-view reconstruction.
  ///
  /// The claim this method makes is narrower than the one the single-frame path
  /// makes, and deliberately so: every geometric number is measured on fused
  /// geometry from several views, the frontal photo contributes only the dermal
  /// luminance statistic and the capture's own head pose, and the summary names
  /// what the capture could not reach. When the reconstruction is missing
  /// entirely the caller must not reach this method at all — there is no path
  /// here that produces a score without geometry.
  Map<String, dynamic> _analyzeFromReconstruction({
    required FaceScanResult scan,
    required FaceReconstruction mesh,
    required FaceGeometry photo,
    required List<String> verifiedAngles,
    required String anglesLine,
  }) {
    final measured = FaceMeshMeasurementEngine.measure(
      mesh,
      // A photo statistic, handed to the mesh measurement layer as one so it is
      // labelled as coming from the frontal frame rather than from the geometry.
      cheekLuminanceStdDev: photo.cheekLuminanceStdDev,
    );

    final metrics = measured.metrics;
    final overall = measured.proportionMatchScore;
    final tier = _deriveTier(overall);
    final archetype = _deriveArchetypeFromMesh(metrics);

    final measurements = <String, dynamic>{
      for (final entry in measured.measurements.entries)
        entry.key: entry.value.toJson(),
      // The reconstruction is roll-free and has no single frame, so it cannot
      // report a head pose. The photo can, and the reader can check the pose the
      // capture was taken at against the geometry that came out of it.
      'head_pose': FacialMeasurement(
        key: 'head_pose',
        label: 'Head pose at the frontal capture',
        value: 'yaw ${photo.headYawDeg.toStringAsFixed(1)}°, '
            'pitch ${photo.headPitchDeg.toStringAsFixed(1)}°, '
            'roll ${photo.headRollDeg.toStringAsFixed(1)}°',
        unit: 'degrees',
        source: 'the frontal photo\'s detector pose estimate; the measured '
            'angles above are taken in the reconstruction\'s own frame and do '
            'not use it',
        inputs: const ['photos are pose evidence here, not geometry'],
        confidence: 0.80,
      ).toJson(),
    };

    final midline = metrics['midline_asymmetry_pct'];
    final eyeTilt = metrics['eye_line_tilt_deg'];
    final bilateral = metrics['bilateral_asymmetry_3d'];
    final gonial = metrics['gonial_angle_deg'];
    final strengths = <String>[
      if (midline != null && midline <= 2.0)
        'Midline asymmetry of ${midline.toStringAsFixed(1)}% of interocular '
            'distance, on fused geometry from ${mesh.meta.framesUsed} views',
      if (eyeTilt != null && eyeTilt.abs() <= 1.5)
        'Eye line level within ${eyeTilt.abs().toStringAsFixed(1)}° of the '
            'face\'s own midline',
      if (gonial != null && gonial >= 115.0 && gonial <= 128.0)
        'Gonial angle ${gonial.toStringAsFixed(1)}°, inside the stated 115° - '
            '128° reference range',
      if (bilateral != null && bilateral <= 0.02)
        'Bilateral deviation of ${bilateral.toStringAsFixed(3)} interocular '
            'units across the paired landmarks, in three dimensions',
      if (photo.cheekLuminanceStdDev != null &&
          photo.cheekLuminanceStdDev! <= 12.0)
        'Cheek luminance deviation of '
            '${photo.cheekLuminanceStdDev!.toStringAsFixed(1)} (photo '
            'uniformity, not geometry)',
    ];

    final splitHalf = mesh.meta.splitHalfRms;
    final summary = StringBuffer()
      ..write(
        'Measured on ${mesh.meta.framesUsed} of ${scan.framesKept} captured '
        'frames, covering ${mesh.meta.binsCovered} poses spanning '
        '${mesh.meta.yawSpanDeg.toStringAsFixed(0)}°. ',
      )
      ..write(
        '${mesh.meta.observedVertices} of ${mesh.vertexCount} surface points were '
        'seen by two or more views, ${mesh.meta.weakVertices} by one, and '
        '${mesh.meta.unobservedVertices} were never seen and are left out. ',
      )
      ..write(
        'Alignment residual ${mesh.meta.residualRms.toStringAsFixed(4)} of an '
        'interocular distance',
      )
      ..write(
        splitHalf == null
            ? '. '
            : ', split-half agreement ${splitHalf.toStringAsFixed(4)} between '
                  'two independent halves of the capture. ',
      )
      ..write(
        'Input: $anglesLine. The dermal statistic comes from the frontal photo; '
        'every geometric number comes from the reconstruction. ',
      )
      // Whether the depth these numbers rest on was solved from the images or
      // inherited from the landmark model is the difference between a measurement
      // of this face and a plausible surface, so the summary says which it is.
      ..write(
        mesh.meta.isTriangulated
            ? 'Depth was triangulated: each pose\'s own frame pose was solved '
                  'against where the landmarks appeared in the photographs, and '
                  'the surface that explains all of them is the one measured. '
            : 'Depth was averaged across the views, not triangulated (version '
                  "${mesh.meta.algorithmVersion} geometry): the forward-axis "
                  'numbers rest on the landmark model\'s own relief. ',
      )
      ..write(
        mesh.meta.modelledVertices > 0
            ? '${mesh.meta.modelledVertices} vertices behind the hairline, at the '
                  'ears and inside the eyelids were modelled to close the head; '
                  'they are drawn and never measured. '
            : '',
      )
      // Whether these are millimetres or proportions is decided by one thing:
      // whether a depth camera measured the face. Saying which one it is here
      // keeps a reader from assuming the other.
      ..write(
        scan.scale.isAbsolute
            ? 'Scale: one interocular unit is '
                  '${scan.scale.millimetresPerUnit!.toStringAsFixed(1)} mm, '
                  'measured with the device depth camera. '
            : 'Scale: proportions and angles only — no millimetre measurement is '
                  'claimed. ',
      )
      ..write(
        scan.limits.isEmpty
            ? 'Nothing the app measures was out of reach for this capture.'
            : scan.limits.join(' '),
      );

    return {
      'isFaceDetected': true,
      'overallScore': overall,
      'symmetryScore': measured.symmetryScore,
      if (photo.dermalUniformityScore != null)
        'skinClarityScore': photo.dermalUniformityScore,
      'eyeHarmonyScore': measured.eyeHarmonyScore ?? photo.eyeLineLevelnessScore,
      'aestheticTier': tier,
      'archetype': archetype,
      'strengths': strengths.take(4).toList(),
      'summary': summary.toString(),
      'recommendations': const [
        '[Dermal] General protocol: daily broad-spectrum SPF 50+ and a niacinamide or hyaluronic serum.',
        '[Structure] General protocol: upright cervical alignment and orthotropic tongue posture on the hard palate.',
        '[Grooming] General protocol: temple taper and crisp jawline trimming for frame definition.',
      ],
      'measurements': measurements,
      // The quality panel's numbers, so the review screen can show what the
      // capture actually covered without re-deriving it from the geometry.
      'reconstruction': reconstructionSummary(mesh, limits: scan.limits),
      'engine': FaceMeshReconstructor.engineId,
      'engineDetail': '${FaceMeshReconstructor.meshModel} · '
          '${mesh.meta.framesUsed} frames over ${mesh.meta.binsCovered} poses · '
          '${mesh.meta.observedVertices} observed vertices'
          '${mesh.meta.isTriangulated ? ' · ${mesh.meta.triangulatedVertices} '
                    'triangulated' : ' · averaged depth'}'
          '${mesh.meta.modelledVertices > 0 ? ' · ${mesh.meta.modelledVertices} '
                    'modelled' : ''}',
    };
  }

  /// Shape descriptor from the reconstruction's own width-to-height ratio and
  /// vertical thirds.
  ///
  /// The same bands the single-frame path uses, applied to the mesh's numbers
  /// instead of the photo's, so the label describes the geometry the score came
  /// from. A capture that did not reconstruct the brow line reports the width
  /// band alone rather than guessing at the thirds.
  String _deriveArchetypeFromMesh(Map<String, double> metrics) {
    final fwhr = metrics['width_to_height'] ?? 0.0;
    final upper = metrics['upper_third_ratio'];
    final lower = metrics['lower_third_ratio'];

    final String widthBand;
    if (fwhr >= 1.25) {
      widthBand = 'Broad';
    } else if (fwhr >= 1.05) {
      widthBand = 'Balanced';
    } else {
      widthBand = 'Narrow';
    }

    if (upper == null || lower == null) return '$widthBand width';
    final thirdsTight =
        (upper - 1.0).abs() <= 0.15 && (lower - 1.0).abs() <= 0.15;
    return thirdsTight
        ? '$widthBand width, even thirds'
        : '$widthBand width, uneven thirds';
  }

  /// Returns guidance for [query] from a fixed, deterministic library of
  /// protocols, selected by keyword and interpolated with the real context
  /// values (weight, body-fat, goals, last-scan index) where relevant.
  ///
  /// This is a rule-based responder, not a generative model. It performs no
  /// inference; callers must not present it as an AI consultation.
  Future<String> consultCoach({
    required String query,
    required CoachContext context,
  }) async {
    // A small pause so the reply does not snap in before the user can read the
    // question. It is pacing, not computation.
    await Future.delayed(const Duration(milliseconds: 400));

    final q = query.toLowerCase();

    // 1. Jawline, Mewing, Masseter & Mandible
    if (q.contains('jaw') || q.contains('mew') || q.contains('mandib')) {
      // The coach used to open this answer with a jawline rating, defaulting to
      // '8.0' for users who had never been scanned. There is no jawline rating to
      // quote any more: a single frontal frame cannot measure the mandible, so
      // inventing a number here would be the same fabrication in a new place.
      final bf = context.bodyFatPercentage != null
          ? ' (Currently tracking at ${context.bodyFatPercentage!.toStringAsFixed(1)}% body fat)'
          : '';
      final ratingLine = context.overallScore != null
          ? 'Your last scan agreed with the reference proportions at '
              '**${context.overallScore!.toStringAsFixed(1)}/10.0**$bf. That index '
              'covers proportion only — jaw structure needs a measurement this '
              'device cannot take.\n\n'
          : '';
      return '### Jawline & Mandibular Definition Protocol\n\n'
          '$ratingLine'
          '**Actionable Protocols:**\n'
          '1. **Orthotropic Palatal Posture:** Seal the entire posterior third of your tongue against the hard and soft palate. Maintain nasal breathing and light molar contact.\n'
          '2. **Targeted Masseter Hypertrophy:** Incorporate 5-10 minutes of masticatory resistance chewing 3x per week (using mastic or jawline resistance tools).\n'
          '3. **Cervical Posture Correction:** Perform 3 sets of 15 chin tucks daily to eliminate forward head posture and immediately improve submental skin tightness.\n'
          '4. **Body Fat Goal:** Maintain 10-12% body fat to reveal the mandibular border and gonial angle without soft tissue obscuration.';
    }

    // 2. Facial Water Retention, Puffiness & Bloating
    if (q.contains('water') ||
        q.contains('bloat') ||
        q.contains('puff') ||
        q.contains('retention')) {
      final weightStr = context.weightKg != null
          ? ' for your ${context.weightKg!.toStringAsFixed(1)} kg body weight'
          : '';
      return '### Facial Debloating & Lymphatic Drainage\n\n'
          '**Optimized Protocol$weightStr:**\n'
          '1. **Water & Electrolyte Ratio:** Drink 3.5 to 4.0 liters of filtered water daily. Maintain a sodium-to-potassium balance of roughly 1:2 (increase spinach, avocados, sweet potatoes, and coconut water).\n'
          '2. **Lymphatic Flush:** Spend 3-5 minutes each morning performing gentle outward and downward manual lymphatic drainage along the jawline toward the clavicular lymph nodes.\n'
          '3. **Sleeping Position:** Elevate your head 15-20 degrees to prevent overnight gravity-assisted fluid pooling under the eyes and lower cheeks.\n'
          '4. **Cardiovascular Sweating:** A 20-minute sauna session or incline sprint interval accelerates facial extracellular water excretion.';
    }

    // 3. Neck & Upper Frame Hypertrophy
    if (q.contains('neck') ||
        q.contains('trap') ||
        q.contains('frame') ||
        q.contains('shoulder')) {
      return '### Neck & Upper Frame Aesthetic Balance\n\n'
          'A thick, powerful neck drastically changes your facial framing, making the jawline appear more masculine and grounded.\n\n'
          '**Weekly Protocol:**\n'
          '1. **Neck Flexion (Sternocleidomastoid):** Lying neck curls using a light plate or head harness: 3 sets of 15-20 reps.\n'
          '2. **Neck Extension:** Prone neck extensions on a bench: 3 sets of 20 reps for rear neck thickness.\n'
          '3. **Upper Trapezius Hypertrophy:** Heavy barbell shrugs with a 2-second pause at the peak contraction: 4 sets of 10-12 reps.\n'
          '4. **Lateral Clavicle Width:** Dumbbell lateral raises (leaning or cable) to widen the shoulder girdle and accentuate your V-taper.';
    }

    // 4. Skin Clarity, Dermal Glow & Texture
    if (q.contains('skin') ||
        q.contains('glow') ||
        q.contains('texture') ||
        q.contains('acne') ||
        q.contains('collagen')) {
      final skinScore = context.skinClarityScore;
      final ratingLine = skinScore != null
          ? 'Your last scan measured a dermal uniformity of '
              '**${skinScore.toStringAsFixed(1)}/10.0** — that comes from photo '
              'luminance variance across the cheeks, so lighting and facial hair '
              'move it as much as skin does.\n\n'
          : '';
      return '### Dermal Luminosity & Collagen Matrix\n\n'
          '$ratingLine'
          '**Core Regimen:**\n'
          '1. **Morning Defense:** Gentle pH-balanced cleanser → 15% Vitamin C serum (ferulic acid) → lightweight moisturizer → Broad-Spectrum SPF 50+ (non-negotiable).\n'
          '2. **Evening Cellular Turnover:** Double cleanse → Low-dose Retinoid / Tretinoin (0.025%) 3 nights/week → Ceramide barrier repair cream.\n'
          '3. **Nutritional Collagen Support:** Consume 15g hydrolysed collagen peptides with 100mg Vitamin C daily.\n'
          '4. **Glycation Prevention:** Minimize refined sugar and seed-oil frying, which damage dermal collagen fibers through Advanced Glycation End-products (AGEs).';
    }

    // 5. Nutrition, Macros & Calories
    if (q.contains('calorie') ||
        q.contains('protein') ||
        q.contains('macro') ||
        q.contains('diet') ||
        q.contains('food')) {
      // Every line is a goal the user actually set. The old code defaulted to
      // 2400 kcal / 160 g protein / 250 g carbs / 70 g fat and prefixed them
      // with "Based on your active goals", so users with no goals were shown a
      // fabricated macro split as if it were theirs.
      final goalLines = <String>[
        if (context.calorieGoal != null)
          '• **Daily Energy:** ${context.calorieGoal} kcal',
        if (context.proteinGoalGrams != null)
          '• **Protein:** ${context.proteinGoalGrams}g (optimal for muscle synthesis and jawline leanness)',
        if (context.carbsGoalGrams != null)
          '• **Carbohydrates:** ${context.carbsGoalGrams}g (glycogen replenishment)',
        if (context.fatGoalGrams != null)
          '• **Fats:** ${context.fatGoalGrams}g (essential for testosterone and hormonal balance)',
      ];
      final goalsBlock = goalLines.isEmpty
          ? 'No nutrition targets are set in your profile yet. Add them under your goals and I can tailor this to your numbers.'
          : 'Based on your active goals:\n${goalLines.join('\n')}';
      return '### Personalized Nutrition & Macro Breakdown\n\n'
          '$goalsBlock\n\n'
          '**Coach Tip:** Prioritize whole single-ingredient foods to naturally regulate sodium, boost micronutrient absorption, and maintain low facial inflammation.';
    }

    // General Holistic Aesthetic Optimization
    final nameGreeting =
        context.name != null ? ' ${context.name}' : '';
    final overallTier = context.aestheticTier ?? 'Balanced Harmonic';
    return 'Hey$nameGreeting! Based on your current profile ($overallTier):\n\n'
        '1. **Lean Facial Composition:** Keep body fat between 10-13% to sharpen the angle of the jaw.\n'
        '2. **Tongue & Cervical Posture:** Maintain orthotropic palatal suction and chin tuck alignment throughout the day.\n'
        '3. **Hydration Balance:** Drink ample water with balanced electrolytes to flush out facial puffiness.\n'
        '4. **Consistent Training:** Continue your hypertrophy routine to frame your head with a developed neck and shoulder girdle.';
  }

  /// Raw text generator called by [AiService] when [AiProvider.lookMaxxingNative] is selected.
  Future<String> generateText({
    required String userContent,
    required String systemPrompt,
    List<File>? images,
  }) async {
    // If prompt is for face scan / look photo analysis:
    if (systemPrompt.contains('biometric aesthetician') ||
        systemPrompt.contains('sequential facial scan')) {
      final front = (images != null && images.isNotEmpty)
          ? images.first
          : File('');
      final result = await analyzeFace(frontImage: front);
      // Built with jsonEncode rather than string interpolation. The old builder
      // pasted the summary and each strength into a JSON literal unescaped, so a
      // single double quote in a generated sentence produced malformed JSON that
      // the caller then could not parse.
      return jsonEncode({
        'isFaceDetected': true,
        'overallScore': result['overallScore'],
        'symmetryScore': result['symmetryScore'],
        'skinClarityScore': result['skinClarityScore'],
        'eyeHarmonyScore': result['eyeHarmonyScore'],
        'aestheticTier': result['aestheticTier'],
        'archetype': result['archetype'],
        'strengths': result['strengths'],
        'summary': result['summary'],
        'recommendations': result['recommendations'],
        'measurements': result['measurements'],
        'engine': result['engine'],
        'engineDetail': result['engineDetail'],
      });
    }

    // Default response for text prompts
    final context = await CoachContextBuilder.build();
    return await consultCoach(query: userContent, context: context);
  }

  /// Bands of the proportion-agreement index.
  ///
  /// These replace `✦ S-TIER GODLIKE HARMONY` and friends. Those names claimed a
  /// rank and an implied population position from an uncalibrated index, and
  /// because the old curves had floors almost every scan landed in the top band
  /// — a label that never varies carries no information. These names describe
  /// agreement with the reference proportions and nothing else.
  String _deriveTier(double score) {
    if (score >= 8.5) return 'Close to reference proportions';
    if (score >= 7.0) return 'Mostly near reference proportions';
    if (score >= 5.5) return 'Mixed agreement with reference proportions';
    if (score >= 4.0) return 'Well away from reference proportions';
    return 'Far from reference proportions';
  }

  /// Shape descriptor from the measured width-to-height ratio and thirds.
  ///
  /// This used to be a four-way label chosen from jawline, cheekbone and
  /// symmetry scores — two of which measured nothing — so "Sculpted Angularity"
  /// was a verdict with no measurement behind it. A band of a real ratio is a
  /// description of the photo, which is all it ever should have been.
  String _deriveArchetype(FaceGeometry geometry) {
    final fwhr = geometry.faceWidthToHeightRatio;
    final thirdsTight = (geometry.upperThirdRatio - 1.0).abs() <= 0.15 &&
        (geometry.lowerThirdRatio - 1.0).abs() <= 0.15;

    final String widthBand;
    if (fwhr >= 1.25) {
      widthBand = 'Broad';
    } else if (fwhr >= 1.05) {
      widthBand = 'Balanced';
    } else {
      widthBand = 'Narrow';
    }

    return thirdsTight
        ? '$widthBand width, even thirds'
        : '$widthBand width, uneven thirds';
  }
}
