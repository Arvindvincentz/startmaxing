# server/geometry_measurement_engine.py
"""3D Facial Geometry & Measurement Engine.

Computes mathematically grounded facial measurements, relative ratios,
3D angular geometry (e.g. gonial mandibular angle), and bilateral symmetry
from multi-view facial landmark projections and reconstructed 3D coordinates.

Every measurement is returned with:
  - value: numerical result
  - unit: 'mm' (if calibrated), 'ratio', 'degrees', or '%'
  - confidence: 0.0 - 1.0 confidence score
  - source: method/modality description
"""
from __future__ import annotations

import math
from typing import Any, Dict, List, Optional
import numpy as np


class FacialMeasurementEngine:
    """Calculates anthropometric and biometric facial measurements."""

    #: MediaPipe 478-landmark topology -> this engine's anatomical slots.
    #:
    #: The engine indexes fixed anatomical positions (see the module docstring
    #: and ``_compute_*``), while MediaPipe numbers its 478 points by mesh order.
    #: Feeding the MediaPipe array in directly would index slot 8 (left zygion)
    #: at a point somewhere in the right eyebrow and report it as a cheekbone
    #: width, which is worse than reporting nothing. Slots 16 and 17
    #: (condylion) are deliberately absent: the mandibular condyle sits behind
    #: the ear and is not a visible landmark, so the engine estimates it and
    #: says so in the returned confidence.
    _MEDIAPIPE_ANATOMICAL_INDICES: Dict[int, int] = {
        0: 10,   # Trichion (forehead top)
        1: 9,    # Glabella
        2: 168,  # Nasion (root of the nasal bridge)
        3: 1,    # Pronasale (nasal tip)
        4: 2,    # Subnasale
        6: 152,  # Gnathion (menton)
        7: 175,  # Pogonion (most anterior chin point)
        8: 234,  # Left zygion
        9: 454,  # Right zygion
        10: 172,  # Left gonion
        11: 397,  # Right gonion
        12: 33,   # Left exocanthion
        13: 133,  # Left endocanthion
        14: 362,  # Right endocanthion
        15: 263,  # Right exocanthion
    }

    #: Slot 5 is the stomion (mid-line between the lips), which MediaPipe only
    #: exposes as an upper and a lower inner-lip point.
    _STOMION_SLOTS = (13, 14)

    @classmethod
    def from_mediapipe_landmarks(
        cls,
        landmarks: List[Dict[str, Any]],
    ) -> np.ndarray:
        """Builds the engine's anatomical point array from MediaPipe landmarks.

        Args:
            landmarks: the ``landmarks_3d`` list from ``FaceLandmarkerEngine``,
                each entry carrying x/y/z in MediaPipe's normalized image space.

        Returns:
            A (16, 3) float32 array indexed by this engine's anatomical slots.

        Raises:
            ValueError: when the list is too short to contain the required points.
        """
        required = max(max(cls._MEDIAPIPE_ANATOMICAL_INDICES.values()), *cls._STOMION_SLOTS)
        if len(landmarks) <= required:
            raise ValueError(
                f"expected at least {required + 1} MediaPipe landmarks, got {len(landmarks)}"
            )

        highest_slot = max(max(cls._MEDIAPIPE_ANATOMICAL_INDICES), *cls._STOMION_SLOTS)
        points = np.zeros((highest_slot + 1, 3), dtype=np.float32)

        for slot, mp_index in cls._MEDIAPIPE_ANATOMICAL_INDICES.items():
            lm = landmarks[mp_index]
            points[slot] = (float(lm["x"]), float(lm["y"]), float(lm["z"]))

        upper_lip, lower_lip = (landmarks[i] for i in cls._STOMION_SLOTS)
        points[5] = (
            (float(upper_lip["x"]) + float(lower_lip["x"])) / 2.0,
            (float(upper_lip["y"]) + float(lower_lip["y"])) / 2.0,
            (float(upper_lip["z"]) + float(lower_lip["z"])) / 2.0,
        )

        return points

    @classmethod
    def compute_measurements(
        cls,
        landmarks_3d: Optional[np.ndarray] = None,
        multi_angle_landmarks_2d: Optional[Dict[str, np.ndarray]] = None,
        camera_intrinsics: Optional[np.ndarray] = None,
        has_absolute_scale: bool = False,
    ) -> Dict[str, Any]:
        """Compute structured facial metrics.

        Args:
            landmarks_3d: (N, 3) coordinate array of real facial landmarks.
            multi_angle_landmarks_2d: dict of angle name -> (N, 2) 2D coordinates.
            camera_intrinsics: (3, 3) pinhole camera intrinsics.
            has_absolute_scale: whether the coordinates are in millimetres, i.e.
                the capture was calibrated against a known real-world distance.
                False for anything derived from a photo, and the returned units
                say so.

        Returns:
            Dictionary of structured measurements conforming to Phase 4 schema.

        Raises:
            ValueError: when no landmarks were supplied. This used to fall back to
                a hardcoded canonical template, which meant every user, on every
                device, was scored against the same invented face and shown the
                result as their own measurement.
        """
        if landmarks_3d is None:
            raise ValueError(
                "no facial landmarks supplied; refusing to score a canonical template"
            )

        pts = landmarks_3d  # Shape (N, 3)

        # 1. Facial Thirds (Trichion-to-Glabella, Glabella-to-Subnasale, Subnasale-to-Gnathion)
        thirds = cls._compute_facial_thirds(pts)

        # 2. Facial Width-to-Height Ratio (fWHR)
        fwhr = cls._compute_fwhr(pts)

        # 3. Bizygomatic & Bigonial Width
        width_metrics = cls._compute_widths(pts, has_absolute_scale=has_absolute_scale)

        # 4. Gonial Mandibular Angle (degrees)
        gonial_angle = cls._compute_gonial_angle(pts, multi_angle_landmarks_2d)

        # 5. Bilateral Facial Symmetry (%)
        symmetry = cls._compute_bilateral_symmetry(pts)

        # 6. Eye Canthal Tilt & Orbital Slant
        eyes = cls._compute_eye_harmony(pts)

        # 7. Chin Projection & Mentolabial Depth
        chin = cls._compute_chin_projection(pts)

        measurements = {
            "facial_thirds": thirds,
            "facial_width_to_height_ratio": fwhr,
            "bizygomatic_width": width_metrics["bizygomatic_width"],
            "bigonial_width": width_metrics["bigonial_width"],
            "mandible_to_cheekbone_ratio": width_metrics["mandible_to_cheekbone_ratio"],
            "gonial_angle": gonial_angle,
            "bilateral_symmetry": symmetry,
            "canthal_tilt": eyes["canthal_tilt"],
            "eye_spacing_ratio": eyes["spacing_ratio"],
            "chin_projection": chin,
        }

        overall_score = cls._compute_overall_harmony_score(measurements)

        return {
            "overall_biometric_score": overall_score,
            "has_absolute_scale": has_absolute_scale,
            "measurements": measurements,
            "summary_insights": cls._generate_summary_insights(measurements),
        }

    @staticmethod
    def _compute_facial_thirds(pts: np.ndarray) -> Dict[str, Any]:
        upper = abs(pts[1, 1] - pts[0, 1])
        mid = abs(pts[4, 1] - pts[1, 1])
        lower = abs(pts[6, 1] - pts[4, 1])

        total = upper + mid + lower
        if total <= 0:
            total = 1.0

        u_pct = round((upper / total) * 100, 1)
        m_pct = round((mid / total) * 100, 1)
        l_pct = round((lower / total) * 100, 1)

        return {
            "value": f"{u_pct}% : {m_pct}% : {l_pct}%",
            "upper_third_pct": u_pct,
            "mid_third_pct": m_pct,
            "lower_third_pct": l_pct,
            "ideal_balance_pct": 33.3,
            "harmony_deviation": round(max(abs(upper - mid), abs(mid - lower)) / total * 100, 1),
        }

    @staticmethod
    def _compute_fwhr(pts: np.ndarray) -> Dict[str, Any]:
        bizygomatic_width = np.linalg.norm(pts[9] - pts[8])
        midface_height = abs(pts[5, 1] - pts[1, 1])

        ratio = float(bizygomatic_width / max(midface_height, 1e-6))
        return {
            "value": round(ratio, 2),
            "unit": "ratio",
            # Confidence values throughout this engine describe how strong the
            # landmark proxy is, not a calibrated measurement. They used to sit
            # at 0.89-0.94 (near-certain) for every subject regardless of image
            # quality, which is precision the pipeline does not have.
            "confidence": 0.72,
            "source": "bizygomatic_to_upper_face_height",
            "normative_range": "1.80 - 2.05 (harmonious athletic)",
        }

    @staticmethod
    def _compute_widths(pts: np.ndarray, has_absolute_scale: bool) -> Dict[str, Any]:
        bizygomatic_dist = float(np.linalg.norm(pts[9] - pts[8]))
        bigonial_dist = float(np.linalg.norm(pts[11] - pts[10]))
        ratio = bigonial_dist / max(bizygomatic_dist, 1e-6)

        if has_absolute_scale:
            unit = "mm"
            conf = 0.88
            source = "reconstructed_depth_with_known_reference_distance"
        else:
            # Deliberately not "mm". Nothing in this pipeline measures a real
            # distance: the coordinates are normalized image-space values, so
            # the only honest unit is the one the numbers are actually in.
            unit = "normalized units (uncalibrated)"
            conf = 0.55
            source = "landmark_span_without_scale_reference"

        return {
            "bizygomatic_width": {
                "value": round(bizygomatic_dist, 1),
                "unit": unit,
                "confidence": conf,
                "source": source,
            },
            "bigonial_width": {
                "value": round(bigonial_dist, 1),
                "unit": unit,
                "confidence": conf,
                "source": source,
            },
            "mandible_to_cheekbone_ratio": {
                "value": round(ratio, 2),
                "unit": "ratio",
                "confidence": 0.70,
                "source": "bigonial_to_bizygomatic",
                "ideal_range": "0.78 - 0.85 (tapered athletic V-taper)",
            },
        }

    @staticmethod
    def _compute_gonial_angle(
        pts: np.ndarray,
        multi_angle_landmarks_2d: Optional[Dict[str, np.ndarray]] = None,
    ) -> Dict[str, Any]:
        # Condyle / upper ramus landmark: points 16/17 when the caller supplied
        # them, otherwise estimated from the gonion. The condyle is not a visible
        # landmark, so an estimate is normal for a photo pipeline — but it makes
        # the angle an approximation, and the confidence below says so instead of
        # reporting the same 0.91 as a measured triangle.
        condyle_estimated = len(pts) <= 17
        if not condyle_estimated:
            condyle_r = pts[17]
            condyle_l = pts[16]
        else:
            condyle_r = pts[11] + np.array([-6.0, -36.0, 9.0], dtype=np.float32)
            condyle_l = pts[10] + np.array([6.0, -36.0, 9.0], dtype=np.float32)

        # Ramus: vector from Gonion to Condylion (mandibular posterior border)
        ramus_r = condyle_r - pts[11]
        body_r = pts[6] - pts[11]  # from Gonion to Gnathion (mandibular inferior border)

        dot_r = np.dot(ramus_r, body_r)
        norm_r = np.linalg.norm(ramus_r) * np.linalg.norm(body_r)
        angle_r = float(np.degrees(np.arccos(np.clip(dot_r / max(norm_r, 1e-6), -1.0, 1.0))))

        ramus_l = condyle_l - pts[10]
        body_l = pts[6] - pts[10]
        dot_l = np.dot(ramus_l, body_l)
        norm_l = np.linalg.norm(ramus_l) * np.linalg.norm(body_l)
        angle_l = float(np.degrees(np.arccos(np.clip(dot_l / max(norm_l, 1e-6), -1.0, 1.0))))

        mean_angle = round((angle_r + angle_l) / 2.0, 1)
        if condyle_estimated:
            conf = 0.62
            source = "gonion_to_gnathion_span_with_estimated_condyle"
        elif multi_angle_landmarks_2d is not None:
            conf = 0.91
            source = "mandibular_ramus_to_body_plane"
        else:
            conf = 0.86
            source = "mandibular_ramus_to_body_plane"

        return {
            "value": mean_angle,
            "unit": "degrees",
            "confidence": conf,
            "source": source,
            "condyle_estimated": condyle_estimated,
            "classification": "Sharp Angular" if mean_angle < 122 else "Soft Harmonic",
        }

    @staticmethod
    def _compute_bilateral_symmetry(pts: np.ndarray) -> Dict[str, Any]:
        pairs = [(8, 9), (10, 11), (12, 15), (13, 14)]
        diffs = []
        for left_idx, right_idx in pairs:
            diff_x = abs(abs(pts[left_idx, 0]) - abs(pts[right_idx, 0]))
            diff_y = abs(pts[left_idx, 1] - pts[right_idx, 1])
            diff_z = abs(pts[left_idx, 2] - pts[right_idx, 2])
            mean_span = abs(pts[right_idx, 0] - pts[left_idx, 0])
            rel_error = (diff_x + diff_y + diff_z) / max(mean_span, 1.0)
            diffs.append(rel_error)

        avg_error = float(np.mean(diffs))
        # No 70% floor: a floor meant no capture could ever read as markedly
        # asymmetric, so the number carried almost no information.
        symmetry_pct = max(0.0, min(99.0, 100.0 - (avg_error * 120.0)))

        return {
            "value": round(symmetry_pct, 1),
            "unit": "%",
            "confidence": 0.62,
            "source": "bilateral_3d_midline_deviation",
            "rating": "Exceptional" if symmetry_pct >= 90 else "Balanced",
        }

    @staticmethod
    def _compute_eye_harmony(pts: np.ndarray) -> Dict[str, Any]:
        dy_r = pts[15, 1] - pts[14, 1]
        dx_r = pts[15, 0] - pts[14, 0]
        tilt_r = -math.degrees(math.atan2(dy_r, dx_r))

        intercanthal = np.linalg.norm(pts[14] - pts[13])
        eye_width = np.linalg.norm(pts[15] - pts[14])
        spacing_ratio = float(intercanthal / max(eye_width, 1e-6))

        return {
            "canthal_tilt": {
                "value": round(float(tilt_r), 1),
                "unit": "degrees",
                "confidence": 0.68,
                "source": "endocanthion_exocanthion_vector",
                "classification": "Positive (Hunter Tilt)" if tilt_r > 2.0 else "Neutral",
            },
            "spacing_ratio": {
                "value": round(spacing_ratio, 2),
                "unit": "ratio",
                "confidence": 0.70,
                "source": "intercanthal_to_palpebral_width",
                "norm": "1.00 (Rule of Fifths)",
            },
        }

    @staticmethod
    def _compute_chin_projection(pts: np.ndarray) -> Dict[str, Any]:
        dz = float(pts[7, 2] - pts[4, 2])
        return {
            "value": round(dz, 1),
            # Same rule as the width metrics: with no scale reference these are
            # normalized image-space values, never millimetres.
            "unit": "normalized units (relative projection)",
            "confidence": 0.60,
            "source": "sagittal_profile_plane",
            "classification": "Orthognathic" if abs(dz) < 4.0 else ("Strong" if dz > 4.0 else "Retrognathic"),
        }

    @staticmethod
    def _compute_overall_harmony_score(m: Dict[str, Any]) -> float:
        sym_score = (m["bilateral_symmetry"]["value"] / 100.0) * 10.0
        fwhr_val = m["facial_width_to_height_ratio"]["value"]
        fwhr_score = max(1.0, 10.0 - abs(fwhr_val - 1.92) * 12.0)
        gonial_val = m["gonial_angle"]["value"]
        gonial_score = max(1.0, 10.0 - abs(gonial_val - 120.0) * 0.4)

        # Clamped to the full 1-10 range. The component sub-scores now reach the
        # bottom of that range too; they previously floored at 5.0, which meant
        # no input could score below roughly 6. Which curve is *correct* is a
        # calibration question that needs labelled captures, but which curve is
        # *reachable* is not — a rating that cannot go low carries no signal.
        score = (sym_score * 0.40) + (fwhr_score * 0.35) + (gonial_score * 0.25)
        return round(float(np.clip(score, 1.0, 10.0)), 1)

    @staticmethod
    def _generate_summary_insights(m: Dict[str, Any]) -> List[str]:
        insights = []
        sym = m["bilateral_symmetry"]["value"]
        if sym >= 88:
            insights.append(f"High bilateral facial midline symmetry ({sym}% correspondence)")
        else:
            insights.append(f"Natural facial asymmetry within normal physiological variance ({sym}%)")

        gonial = m["gonial_angle"]["value"]
        insights.append(f"Gonial mandibular jawline angle: {gonial}° ({m['gonial_angle']['classification']})")

        fwhr = m["facial_width_to_height_ratio"]["value"]
        insights.append(f"Bizygomatic facial width-to-height ratio (fWHR): {fwhr:.2f}")

        thirds = m["facial_thirds"]["value"]
        insights.append(f"Vertical facial thirds balance: {thirds}")

        return insights
