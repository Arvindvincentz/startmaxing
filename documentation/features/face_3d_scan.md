# Face 3D Scan (Multi-View Reconstruction)

A face scan used to be three stills. The user held still for a frontal shot, turned right, turned left, and the app stored the frontal photograph, measured landmarks on it, and called the result a 3D scan. The side shots were uploaded as pose evidence and nothing else; the geometry that was measured came from one flat image, and the "scan" itself — the ply file the server could produce, the surface a user expected to turn — was never built on the device at all.

This document describes what replaced it: a guided capture that keeps many frames of the same face from different angles, solves for the alignment between them, fuses them into a single mesh, and measures that mesh. Everything downstream — proportions, girth, angles, the score — reads the geometry rather than a photograph, and the report says how well each part of it was actually seen.

The governing rule is that **nothing here is inferred to fill a gap**. A number is either measured from views that saw it, or it is absent with a reason.

---

## 1. Explicit Non-Goals

*   **No template, morphable model or canonical face is fitted to the face itself.** No 3DMM, no "average face" blended into the measured surface, no symmetry mirroring of missing geometry. The measured surface is the reconstruction and nothing else.
*   **Two surface classes, and they are never mixed in a measurement.** Every vertex is either *measured* (`observed`, `weak`, or `unobserved` — decided by how many frames saw it and how much they disagreed) or `modelled` — surface the completion pass adds to close the head: the cranium behind the hairline, the ears, the surface inside the eyelids. Modelled geometry is drawn, coloured and stored, and **no measurement, rating, support count or observed fraction may read it.** See §12.
*   **No invented depth.** MediaPipe's `z` shares the scale of `x`, so it is relative depth, never a distance. No frame's depth is treated as millimetres. It is also a *canonical* model's relief — it barely turns with the head — which is exactly why depth is triangulated across poses rather than averaged (§4).
*   **No millimetres without a depth camera.** Absolute scale is derived only from a real depth measurement (§7). Everything else is scale-free, and the panel says so in those words.
*   **No cloud requirement.** The default path is entirely on-device. The optional remote server's result is reported beside the on-device geometry, not mixed into it.
*   **No scoring when the data is insufficient.** If too few frames survive the gates, the scan names the failure and reports no geometry; the score falls back to the frontal-frame analyser, labelled as such.
*   **No rate, age or attribute estimation from the mesh.** The geometry is used for the proportions the app already reports, nothing more.

---

## 2. The Capture, and What Each Part Owns

The scan is three objects with one responsibility each, because the failure modes are unrelated and mixing them is what makes a scan silently degrade:

| Object | Owns | Knows nothing about |
|---|---|---|
| `services/vision/face_mesh_pipeline.dart` | the mesh model: frame conversion (NV21 / YUV420 / BGRA), inference, per-frame statistics | scans, frames kept, users |
| `features/looksmaxing/data/face_scan_capture_session.dart` | admission: which frames are worth keeping, pose coverage, rejection reasons | cameras, isolates |
| `features/looksmaxing/data/face_scan_capture_controller.dart` | plumbing: throttling, frame conversion into a `FaceCaptureFrame`, fusion at the end | widgets |

`FaceScanCaptureSession` is the pure half and is tested directly, with no camera involved — the rules a user experiences as "the scan kept asking me to hold still" are exactly the rules under test.

### Quality gates
Each frame is accepted or refused with a named `FaceFrameRejection`:

| Gate | Threshold | Reason given to the user |
|---|---|---|
| interocular distance | ≥ 60 px | "Move the phone a little closer." |
| face box area | 6 %–80 % of the frame | closer / further away |
| sharpness (variance of Laplacian) | ≥ 25 | "Hold still — the frame was blurred." |
| mean luminance | 40–226 | "Find more even light on your face." |
| clipped pixels | ≤ 12 % | more even light |
| head yaw | ≤ 50° | "Keep your head inside the circle." |
| inter-frame interval | ≥ 120 ms per bin | (not actionable — the frame is redundant) |
| frames per pose | 5, weakest displaced first | (not actionable) |

Rejections with nothing the user can do are counted but never shown as guidance. The scan screen reports what has been kept and the last actionable objection while it runs, so the gates are visible during the capture rather than only afterwards.

### Pose bins
Frames are filed into five angular bins — centre, near left, near right, far left, far right — by absolute yaw. A reconstruction wants the centre and at least one side; the far bins widen the baseline, which is what lets the fusion resolve depth along the view axis. A reconstruction built only from the centre pose is not "a bit less accurate": with a single viewpoint, one of the three axes is simply unpublished, and the reconstruction reports a lower observed fraction instead of pretending.

---

## 3. Alignment

Every frame is a separate observation of the same face in its own camera pose, at its own distance, with its own lens distortion and its own noise. Before they can be averaged they have to be brought into one frame.

`FaceFrameAligner` solves the rigid transform between two point sets with the **Horn quaternion method**, on the 13-landmark `rigidAlignmentSubset` — points on the forehead and nasal bridge, the inner canthi and the eye corners. The subset deliberately excludes the face outline (zygions), the jaw points and the nose tip: MediaPipe places those on the *visible contour*, which travels along the cheek and mandible as the head turns, so over such points no rigid transform exists between frames of different pose. The first real guided capture lost 16 of 17 frames to exactly that; on real captured landmark sets spanning −17.5° to +38.5° of yaw (`test/features/looksmaxing/fixtures/real_face_landmarks.jsonl`), the stable subset passes every genuine frame through the unchanged 0.05 alignment gate while degraded detections are still rejected. Per-frame quality weights (far-side damping, expression damping) do not touch any point of this subset, so alignment over it is uniform-weighted in production.

*   **Eigenvectors by cyclic Jacobi.** The 4×4 quaternion matrix is symmetric; its dominant eigenvector is the rotation. The solver validates symmetry and returns nothing rather than a wrong answer if it is handed a non-symmetric matrix.
*   **Huber reweighting.** Residuals beyond a threshold are down-weighted rather than allowed to pull the solution, so one mis-tracked landmark cannot rotate the whole frame.
*   **Degeneracy refusal.** If the leading and second eigenvalues of the point set are equal to within numerical noise, the points are collinear and the rotation about that line is unconstrained; the aligner returns no transform instead of an arbitrary one.

The residual is reported. `residualRms` is a number the user can see, in interocular units, alongside the frames that were discarded for exceeding it — an alignment that only just converged is visible as exactly that.

---

## 4. Fusion, and Triangulation

`FaceMeshReconstructor` builds a face from many frames by one of two paths, and reports in its metadata which one answered.

### 4.1 Triangulation (algorithm version 2, the primary path)

A frame's landmarks are the harness this pipeline used to be built on and could not be trusted for depth. Its `x` and `y` are that landmark *where it appeared in the image* — a real measurement, and one that carries the pose through foreshortening — but its `z` is the landmark model's own canonical relief: it describes the face as if it faced the camera, and it barely changes as the head turns. Measured on real captured frames spanning −17.5° to +38.5° of yaw, the nose tip's normalised depth stays within 0.35–0.53 of an interocular distance, while the outline points slide along the visible contour. So no amount of averaging those `z` values returns the person: it returns the model.

Depth is recovered instead the way a camera can actually give it — by **triangulating the projections across poses**:

*   the shipped path requires the pixel grid a frame's landmarks were measured in (`image_width` / `image_height`), so the normalised coordinates can be turned back into one physical grid; two frames that carry it are the minimum, and three pose bins are the shipping gate;
*   a starting shape is taken from one frame — the sharpest view closest to straight ahead — and each view's pose is then **solved from the projections themselves**: three rotation parameters, one scale and one 2-D offset per view, by Gauss-Newton on the reprojection residual, with rotation steps capped so a single ambiguous frame cannot spin to fit noise. The app's own rigid alignment of the landmark clouds is used as the starting estimate and the plugin's geometry fit is ingested and reported, but neither is trusted as the pose: a cloud whose in-plane axes turn and whose depth axis does not is not a rigid rotation of any other frame, so a Horn fit of it approximates the turn instead of measuring it;
*   each vertex's 3-D position is then the closest point to the rays of the views that saw it (a weighted 3×3 normal equation per vertex, with a ridge towards the fused position and the same facing weights the fusion uses, so a view that could not see a vertex cannot be believed about it);
*   the solve alternates pose and shape to convergence, then **drops any view whose landmarks do not land on the shared surface** and solves again — so a frame that is not this face cannot tilt a whole scan;
*   a vertex is `observed` only if two or more views support it **and its normal matrix was well enough conditioned for depth to be observable at all**. Two frames of the same pose see the same projection of every vertex, which says nothing about where it sits along the view axis; such a vertex keeps the fused position and is reported as `weak`, never as measured depth.

What the run reports instead of asking for trust: the **reprojection residual** (in interocular units — whether the surface explains the photographs), the **pose refinement** (how far each view's solved pose moved from its first estimate), and per-frame records for every view. The result is deterministic — the same frames in any order give the same surface — which is what makes two scans of one face comparable.

### 4.2 Procrustes fusion (algorithm version 1, the fallback)

When no frame can project — a landmark-only fixture, or a scan stored before the pixel grid was recorded — `FaceMeshReconstructor` falls back to **generalized Procrustes**: iterate the alignment to a running reference shape, accumulate each vertex's position weighted by its frame's quality and residual, and repeat until it converges.

This is also the path that answers a capture whose frames never turned. It admits a frame only when its landmark cloud rigidly matches the reference, and a real turned frame's cloud does not (the depth axis does not rotate), which is why a version-1 run reports far fewer frames used than captured — and why the triangulating path admits frames by their projections instead. The review panel labels a version-1 result *"averaged across views"* next to a version-2 result's *"depth triangulated"*, so the two can never be read as the same measurement.

*   **Scale is normalised per frame** by that frame's own interocular distance — measured in the model's own coordinates and across all three axes, because the pupils' distance *in the image plane* shrinks as the head turns and a frame divided by that shrunken length would be inflated against every other frame. The three-dimensional pupil distance is the face's own length: the same in every frame of one capture, whatever the pose. Distance to the camera still cannot masquerade as shape.
*   **The result is centred on the inner-canthion midpoint**, so the mesh is not carried by whichever frame happened to seed the iteration.
*   **Per-vertex normals are area-weighted** across contributing triangles, gaps are filled by anatomical proxy (the iris landmarks carry no triangles of their own, so the eyelid points standing proxy for them are used), and each normal is oriented outward from the mesh centroid. An earlier single global sign was wrong wherever triangle winding was mixed.
*   **Split-half agreement** re-fuses two interleaved halves of the frames and reports how far apart the two meshes are. It is the honest measure of whether more frames changed the answer, and it is shown next to the alignment residual.

### Support, per vertex
| Support | Meaning | Rendering |
|---|---|---|
| `observed` | ≥ 2 frames contributed within tolerance | solid surface |
| `weak` | exactly 1 frame, or views disagreeing beyond tolerance | dimmer, counted separately |
| `unobserved` | no view saw it | **not drawn, not measured** |

The observed fraction is part of the reconstruction's metadata, so a scan that covered a third of the face says so. Measurements that rest on weak vertices are labelled with their lower confidence.

---

## 5. The Honesty Contract

These are checked in tests, not aspirational:

1. **Observed / weak / unobserved** is decided by frame counts and residuals, never by a template.
2. **MediaPipe `z` is relative depth.** Every frame is normalised by its own interocular distance before fusion.
3. **Millimetres exist only when a depth camera measured them** (§7). `FaceScale.isAbsolute` is false otherwise, and `FaceScale.note` carries the reason in plain words.
4. **The alignment is solved and its residual reported**, never assumed to be zero.
5. **The gates are explicit and user-visible** — during the capture, and in the reconstruction panel afterwards.
6. **Insufficient data produces a named failure and no score.** `FaceScanResult.unavailableReason` says which precondition failed; the review screen shows it where the surface would have been.

---

## 6. Measurements, and the Score

`FaceMeshMeasurementEngine` measures the fused geometry in a **facial frame** built from the mesh itself — up from chin to hairline, lateral from the mean of paired landmarks made orthogonal, forward from their cross product, oriented by the nose. Measuring in that frame makes the numbers invariant to how the head was held: tilt, roll and camera angle drop out.

Measured: facial thirds, facial width-to-height, width-to-interocular, eye-line tilt against the facial midline, midline asymmetry, 3D bilateral asymmetry, gonial angle per side and mean, mandible-to-cheekbone, and chin and nasal projection.

Two rules hold the two engines together:

*   The comparison references and tolerances are **the same constants** the frontal-frame analyser uses, and the mapping to a 1–10 score is the same linear function. A reconstruction and a single-frame measurement of the same face therefore produce comparable scores; what differs is what each can see.
*   Measurements that need a second viewpoint — chin and nasal projection — are **gated on angular spread** (two or more bins, at least 25° of yaw). Without it they are absent with a reason rather than approximated from a frontal view.

Reported alongside the score: `symmetryScore` from the mesh's own bilateral asymmetry, `eyeHarmonyScore` from the eye-line, and the same `FacialMeasurement` provenance records the single-frame path produces — `key`, `label`, `value`, `unit`, `source`, `inputs`, `confidence` — so every number can be traced to the vertices behind it.

---

## 7. Absolute Scale (Optional)

Scale-free geometry gives ratios and angles. Millimetres require a distance, and the only honest source on-device is the depth camera.

`FaceScaleEstimator` measures it:

1. the depth camera reports the distance to the face plane (median of the centre third, the same calculation the meal pipeline uses — see [Depth Scale Hint](depth_scale_hint.md));
2. the camera intrinsics convert that distance into millimetres per pixel, **scaled into the same pixel grid the landmarks were measured on**;
3. the frontal frame's own interocular distance in pixels gives millimetres per interocular unit.

The result is refused, with the reason recorded, when: the depth is not `absolute`; the shared validity gate rejects it (15–120 cm, ≥ 50 % valid samples); the depth in the middle of the frame varies by more than 30 % of its distance (a face plane is not flat, but a wall behind it is not a face); the calibration describes a differently shaped frame from the capture; or the implied interocular distance falls outside 35–90 mm — which does not mean the user has unusual eyes, it means the depth and the pixels describe different things.

A refused scale is not a failure of the scan: the mesh, the measurements and the score are unchanged, and the panel says "scale-free" and why.

---

## 8. Storage

The reconstruction is written beside the photo as `look_<id>.mesh.json`: vertex positions, per-vertex observation counts and residuals, support codes, triangle indices, alignment records, metadata and the scale. It is a JSON sidecar rather than a row in the preferences string because it is a 478-vertex mesh with per-vertex statistics, and because a scan that produced no geometry writes no sidecar at all instead of an empty one. `LookPhotoEntry` carries the path and a compact summary (`reconstructionSummary`) so the gallery can show what a stored scan was built from.

Deleting an entry deletes its sidecar with it.

Reopening a stored scan reads the mesh back and shows the same rotatable surface; re-saving an entry keeps its geometry rather than writing an entry whose summary refers to a sidecar nobody recreated.

---

## 9. The Viewer

`FaceMeshViewer` draws the fused triangles with a painter, back to front, shaded by each triangle's normal against the current light direction:

*   the surface turns under a real drag — it is geometry, not a photograph on a sphere. The projection runs through `MeshViewGeometry.vertexToView`, which folds the capture's depth convention (the face front at negative z, the landmark model's own sign) into the viewer's +z-towards-camera sense in one place; regression tests pin the fused surface to read as a face at the default view against both the real landmark fixture and the synthetic one;
*   **the capture's own colours are baked onto the surface.** Each saved pose still (front, left, right) is decoded and measured by the mesh model; each still is registered against the fused geometry over the pose-stable landmarks and held to the same alignment gate the frames passed; each vertex is then coloured by the same facing weights the geometry itself was fused with, so every part of the face carries the colour of the views that actually saw it, with one scalar photometric gain per view equalising brightness. After sampling, two passes of bilateral smoothing over the mesh's own vertex graph calm per-vertex grain — the step is small and gated by colour similarity, so lips and brows keep their boundaries and no colour ever enters a vertex nothing sampled. This is the viewer's default (`Face` chip) when present. Every supported triangle is drawn, so the face stays a face: a corner nothing sampled keeps the flat surface colour dimmed, and a triangle facing away from the viewer is drawn flat rather than skipped — a gap in the sampling reads as a gap in the sampling, never as pieces of the face floating where the rest should be; if not one baked triangle is drawable the view falls through to the textured or mesh shading instead of an empty canvas;
*   **there is no `Photo` chip any more.** Projecting one frontal photograph across the mask was the 2.5-D look the user read as peeled skin, so the mode is retired: the view is the capture's own multi-view colours (`Face`) or the plain geometry (`Mesh`). The textured painter survives only as the fallback for a scan that carries a photograph but no baked colours, and it paints a triangle the photograph never saw flat rather than smearing it;
*   a bake failure — an unreadable still, a face the model missed, a still that does not fit — leaves the scan unchanged: the review screen falls back to the frontal-photo texture, never to a guessed colouring; vertex colours are stored in the sidecar (`vertex_colors`, `color_source`) and survive reopen;
*   unsupported triangles are **not drawn** — the silhouette shows the holes rather than a plausible surface over them. After the completion pass there are few left: the eye openings and the rim behind the hairline are filled with modelled surface, drawn in a muted tone of its own and named in the legend as *added to close the head*;
*   weak vertices are drawn dimmer and counted separately in the legend, and modelled vertices are counted apart from every measured class, so the legend never reads invention as observation;
*   the panel under it lists frames fused, frames discarded in alignment, poses covered and the yaw span, alignment residual, split-half agreement, the scale and its provenance, and the engine and model that produced it.

---

## 10. Fallbacks, and What They Cost

| Situation | Behaviour |
|---|---|
| device cannot load the mesh model | the guided scan still runs; the frontal frame is measured by the landmark analyser, exactly as before, and the scan screen says a mesh model is unavailable |
| scan kept too few usable frames | no geometry; the reason names the count and what to change; the frontal-frame path supplies the score |
| alignment did not converge | no geometry; the reason names movement during the scan |
| no depth camera | the mesh is scale-free; ratios and angles are unaffected |
| depth camera refuses the measurement | same, with the specific reason |

The mesh model ships as a prebuilt native library through `mediapipe_face_mesh`. Builds that must compile everything from source — the F-Droid recipe among them — need to account for that artefact; the single-frame path stays functional without it, which is why the fallback is a supported state rather than an error.

---

## 11. Testing

The geometry is tested against a synthetic face rather than a photograph, because the point of the pipeline is the maths and a photograph's true geometry is unknown:

*   `test/features/looksmaxing/fixtures/synthetic_face_frames.dart` places a face-like point sheet — a grid surface with anatomical landmarks, iris points, and jaw points pushed back so they genuinely require a turn to be seen — and renders frames of it from chosen yaw, pitch and distance.
*   **Alignment** is tested for exact recovery of a known transform, for a proper rotation (determinant +1, no reflection), for down-weighting a corrupted landmark, and for refusing collinear and non-symmetric inputs.
*   **Fusion** is tested for determinism, for scale invariance (the same face further away produces the same shape to within 1e-6), for dropping a corrupted frame, for the frontal-only capture *not* claiming the sides, and for unobserved vertices never reaching the surface.
*   **Measurements** are tested for invariance to distance and tilt, for reproducibility, for the angular gate on projection measurements, and for the millimetre gate: no absolute measurement is produced unless `FaceScale.isAbsolute`.
*   **The scale estimator** is tested against synthetic depth and intrinsics with a hand-checkable answer (500 mm at a 1500 px focal length with a 200 px interocular distance is 66.7 mm), and against each refusal path.

*   **Triangulation** is tested against a face the landmark model does *not* describe: the frames are built the way the model reports them — the person's own projections, the *canonical* depth — with the nose pushed forward and a cheek flattened, neither of which is in that depth channel. The triangulated surface must recover the person's nose depth to well past half way from the canonical value, must beat the averaged pipeline on the same capture, and must keep its reprojection residual under 0.05 interocular units (`face_multi_view_triangulator_test.dart`); the same frames in a different order must give the same surface; a capture that never turned must not be triangulated at all.
*   **Completion** is tested for the two rules that make it honest (`face_surface_completion_test.dart`): every measured vertex keeps its position, support and view count exactly, and no measurement — not one metric, not the proportion score, not the symmetry score — changes when the completion runs. A punch-a-hole test confirms the eyelid aperture is actually closed, and the iris ring gets triangles of its own.

`flutter analyze` and `flutter test` are both required to pass; the geometry tests are deterministic and need no device, camera or network.

---

## 12. Completion: the Second Surface Class

A reconstruction of the face oval is a mask: it ends at the hairline, stops at the jaw, and the eye openings are holes in the triangle list because the landmark model has no surface there. `FaceSurfaceCompletion` closes it, in three steps, once per scan and before the colour bake so the added surface is coloured from the capture too:

1. **Densify.** Every triangle is split into four, one level (852 → 3,408 triangles). A midpoint of a measured edge lies on measured surface, so the new vertices inherit the *weaker* of their two parents' classes and the larger of their residuals: finer sampling of the same evidence, never more evidence.
2. **Close the eyes.** The boundary loops of the triangle list are walked from its boundary edges; the loop nearest each iris centre is the eyelid aperture. It is capped by a ring of spokes to a centre recessed into the head, so the lid is a dome and the patch is watertight. The ten iris points, which the model reports and never triangulates, get a fan of their own so the eye has a pupil to colour.
3. **Vault the cranium.** The sheet's outer boundary is swept backwards — away from the nose, which is the one direction the geometry certifies as forward — through five rings to an apex behind the head, and capped. This is where the user's own hair colour lands, sampled by the same bake that colours the face.

The rule that keeps this honest is enforced in code rather than asserted in prose: added vertices are `GeometrySupport.modelled`, they are appended *after* the 478 measured indices so every named landmark and every measurement still addresses measured geometry, the meta block counts them separately so `observedFraction` cannot be flattered by invention, and a test asserts that no metric moves when the pass runs. The viewer draws them in a muted tone of their own in both view modes, and the legend names them: *"Added to close the head — modelled, never measured."*

**What this is not.** It is not the user's hair, ears or neck silhouette: a modelled vault is a smooth dome coloured from the capture, not carved geometry. Recovering an actual hair silhouette needs background segmentation and space carving from the posed stills, and remains a separate piece of work.
