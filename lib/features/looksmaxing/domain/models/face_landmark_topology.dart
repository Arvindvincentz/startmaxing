// lib/features/looksmaxing/domain/models/face_landmark_topology.dart

/// Canonical MediaPipe Face Landmarker topology, indexed by meaning.
///
/// The iPhone app measures from a 478-point mesh whose numbering is fixed by
/// the model. Nothing downstream should sprinkle bare integers through its
/// geometry code: an index typed by hand in two files is two definitions of the
/// same facial point, and they will disagree. Every index the app uses is named
/// once here.
///
/// The anatomical slots are the same ones the Python reconstruction server
/// defines in `server/geometry_measurement_engine.py`, so a measurement taken on
/// the phone and a measurement taken on the bench refer to the same points.
///
/// ## Which side is "left"
///
/// MediaPipe numbers landmarks in the mesh's own order, not by the subject's
/// anatomy, and a front-camera frame is not mirrored the way a mirror image is.
/// Nothing here labels a point "left" or "right" anatomically. Side-specific
/// measurements are reported as **image-left** and **image-right** — the side
/// that appears on the left or right of the captured frame — which is a claim
/// the data supports without knowing anything about mirroring. See
/// [FaceLandmarkTopology.imageLeftSideIndices] and [gonionImageRight].
class FaceLandmarkTopology {
  FaceLandmarkTopology._();

  /// Bumped when the index set or a measurement definition changes, so a stored
  /// reconstruction can be told apart from one produced by different maths.
  static const int version = 1;

  /// Landmark count for the FaceMesh-V2 model, including the ten iris points.
  static const int landmarkCount = 478;

  // ---------------------------------------------------------------------------
  // Anatomical points (indices validated against the server's own slot table)
  // ---------------------------------------------------------------------------

  /// Forehead top / trichion.
  static const int trichion = 10;

  /// Glabella — the midline point between the brows.
  static const int glabella = 9;

  /// Nasion — the root of the nasal bridge.
  static const int nasion = 168;

  /// Pronasale — the tip of the nose.
  static const int pronasale = 1;

  /// Subnasale — where the nasal septum meets the upper lip.
  static const int subnasale = 2;

  /// Gnathion — the lowest midline point of the chin.
  static const int gnathion = 152;

  /// Pogonion — the most anterior point of the chin.
  static const int pogonion = 175;

  /// Left zygion (the widest point of the cheekbone as the model indexes it).
  static const int zygionA = 234;

  /// Right zygion.
  static const int zygionB = 454;

  /// Gonion A — the mandibular angle as the model indexes it.
  static const int gonionA = 172;

  /// Gonion B.
  static const int gonionB = 397;

  /// Upper points of the mandibular ramus, used with the gonion to form the
  /// gonial angle.
  static const int ramusA = 132;
  static const int ramusB = 361;

  /// Lower points of the mandibular body, used with the gonion.
  static const int mandibularBodyA = 150;
  static const int mandibularBodyB = 379;

  /// Outer eye corners (exocanthion).
  static const int exocanthionA = 33;
  static const int exocanthionB = 263;

  /// Inner eye corners (endocanthion).
  static const int endocanthionA = 133;
  static const int endocanthionB = 362;

  /// Pupil centres, available with the 478-landmark model. These are the app's
  /// interocular reference.
  static const int leftIrisCentre = 468;
  static const int rightIrisCentre = 473;

  /// Inner-lip points, averaged to give the stomion (the midline of the mouth).
  static const int upperInnerLip = 13;
  static const int lowerInnerLip = 14;

  // ---------------------------------------------------------------------------
  // Side resolution
  // ---------------------------------------------------------------------------

  /// Index groups whose side is decided by image position rather than by name.
  static const List<int> gonionImageLeft = [gonionA];
  static const List<int> gonionImageRight = [gonionB];
  static const List<int> imageLeftSideIndices = [gonionA, ramusA, mandibularBodyA];
  static const List<int> imageRightSideIndices = [gonionB, ramusB, mandibularBodyB];

  // ---------------------------------------------------------------------------
  // Groups used by the reconstruction
  // ---------------------------------------------------------------------------

  /// Landmarks that are anatomically stable under expression change, spanning
  /// enough depth to fix a rigid transform.
  ///
  /// This is the subset the frame alignment solves over. It is chosen for three
  /// properties that matter:
  ///
  /// 1. **None of these points moves much when the user smiles or opens their
  ///    mouth.**
  /// 2. **None of them slides with head pose.** MediaPipe places the face
  ///    outline — the zygions — and the jaw points on the *visible contour*,
  ///    which physically travels along the cheek and mandible as the head turns;
  ///    the nose tip and subnasale move with it because the visible tip changes
  ///    with yaw. A correspondence that depends on pose is not a rigid
  ///    correspondence: no rigid transform exists between two frames, and
  ///    aligning over such points makes every turned frame fail the residual
  ///    gate. Measured on real captured frames spanning -17.5 deg to +38.5 deg
  ///    of yaw (see `test/features/looksmaxing/data/` regression fixture), the
  ///    outline and jaw points carried 0.13-0.34 interocular units of residual
  ///    after the best rigid fit while these brow, bridge and eye-corner points
  ///    stayed at 0.02-0.05 — and with this subset every genuine frame from
  ///    centre to 38.5 deg passes the unchanged 0.05 alignment gate.
  /// 3. **Together they are not close to planar** — a near-planar subset would
  ///    leave the rotation about the plane's normal undetermined. The forehead
  ///    ring, the nasal bridge and both eye corners span the face in depth, and
  ///    the production gate passes real turned frames through this subset with
  ///    18-19 of 19 points keeping weight, so the solve is well conditioned in
  ///    practice, not just in theory.
  static const List<int> rigidAlignmentSubset = [
    trichion, // 10
    glabella, // 9
    151, // midline point below the glabella
    108, // upper forehead, one side
    337, // upper forehead, the other side
    nasion, // 168
    6, // bridge of the nose, mid
    197, // bridge of the nose, one side
    195, // bridge of the nose, the other side
    exocanthionA, // 33
    endocanthionA, // 133
    endocanthionB, // 362
    exocanthionB, // 263
  ];

  /// Points whose position changes appreciably with expression and which must
  /// therefore not be trusted in the rigid alignment: the mouth ring.
  static const List<int> expressionSensitiveSubset = [
    61, 291, 13, 14, 17, 84, 314, 78, 308, 82, 312, 87, 317, 178, 402,
  ];

  /// Landmarks the model itself cannot place reliably on a turned head — the
  /// far-ear region. Weighted down when a frame's yaw is large.
  static const List<int> unreliableAtYaw = [127, 234, 93, 132, 58, 172, 136,
    150, 149, 176, 148, 152, 377, 400, 378, 379, 365, 397, 288, 361, 323, 454,
    356];

  /// Paired landmark groups used for the 3D symmetry deviation. Each pair is
  /// (indexA, indexB); which of the two is anatomically which does not matter
  /// for a deviation measured about the reconstruction's own midline.
  static const List<List<int>> symmetryPairs = [
    [33, 263], // outer eye corners
    [133, 362], // inner eye corners
    [234, 454], // cheekbones
    [172, 397], // mandibular angles
    [61, 291], // mouth corners
    [132, 361], // ramus
    [150, 379], // mandibular body
    [58, 288], // temple
    [93, 323], // cheek
    [129, 358], // mid-eye
    [127, 356], // ear region
  ];

  /// Brow-line indices, averaged to give the boundary between the upper and
  /// middle vertical thirds.
  ///
  /// The model has no eyebrow contour type, so this is four points on the brow
  /// ridge rather than the contour an eyebrow detector would return — stated
  /// plainly in the measurement's `source` field.
  static const List<int> browLineIndices = [105, 334, 46, 276];

  /// Landmarks that are **not part of the mesh sheet**, mapped to a surface
  /// landmark that is.
  ///
  /// The ten iris points are reported alongside the mesh but do not appear in
  /// its triangle list, so no surface orientation can be computed for them. They
  /// are also the app's interocular reference, which means they must be usable
  /// for a measurement, not just for display. Each is therefore oriented from the
  /// eyelid ring next to it, which is on the surface and faces the same way.
  ///
  /// Without this the iris points carry no usable direction, every frame's view
  /// of them is indistinguishable, and the interocular distance that every
  /// scale-free measurement is divided by cannot be reconstructed at all.
  static const Map<int, int> normalProxyByIndex = {
    468: 159, // left iris ring, oriented from the left upper eyelid
    469: 159,
    470: 159,
    471: 159,
    472: 159,
    473: 386, // right iris ring, oriented from the right upper eyelid
    474: 386,
    475: 386,
    476: 386,
    477: 386,
  };

  /// Landmarks reported in the scan summary as the standardised set: the points
  /// a clinician would recognise, all of them on the reconstruction.
  static const Map<String, int> standardLandmarks = {
    'trichion': trichion,
    'glabella': glabella,
    'nasion': nasion,
    'pronasale': pronasale,
    'subnasale': subnasale,
    'gnathion': gnathion,
    'pogonion': pogonion,
    'zygion_a': zygionA,
    'zygion_b': zygionB,
    'gonion_a': gonionA,
    'gonion_b': gonionB,
    'exocanthion_a': exocanthionA,
    'exocanthion_b': exocanthionB,
    'endocanthion_a': endocanthionA,
    'endocanthion_b': endocanthionB,
    'left_iris_centre': leftIrisCentre,
    'right_iris_centre': rightIrisCentre,
  };

  /// Whether [index] is a valid index into a 478-landmark set.
  static bool isValidIndex(int index) => index >= 0 && index < landmarkCount;

  /// The widest cheekbone pair in the image, ordered left-to-right.
  ///
  /// The model's two zygion indices are not guaranteed to come back in image
  /// order — the numbering is the mesh's, not the image's — so any measurement
  /// phrased as a width reads them in the order the *frame* puts them in. That
  /// is the same rule the existing frontal analyzer applies to the eye corners.
  static (int, int) zygionPairInImageOrder({
    required double Function(int index) xOf,
  }) =>
      xOf(zygionA) <= xOf(zygionB)
          ? (zygionA, zygionB)
          : (zygionB, zygionA);
}
