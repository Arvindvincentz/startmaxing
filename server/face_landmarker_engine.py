# server/face_landmarker_engine.py
"""Google MediaPipe Tasks-Vision 3D Face Landmarker Engine.

Extracts dense 478 3D facial landmarks (including iris coordinates),
computes normalized spatial coordinates, canthal tilt vectors, gonial
angles, and standardizes output for AI evaluation.
"""
from __future__ import annotations

import math
import os
import urllib.request
from typing import Any, Dict, List, Optional, Tuple, Union

import numpy as np
import mediapipe as mp
from mediapipe.tasks import python
from mediapipe.tasks.python import vision

MODEL_URL = "https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/latest/face_landmarker.task"
MODEL_DIR = os.path.join(os.path.dirname(__file__), "models")
MODEL_PATH = os.path.join(MODEL_DIR, "face_landmarker.task")


def _ensure_model_exists() -> str:
    """Ensures the MediaPipe face_landmarker.task model is available locally."""
    if not os.path.isfile(MODEL_PATH) or os.path.getsize(MODEL_PATH) < 1000:
        os.makedirs(MODEL_DIR, exist_ok=True)
        print(f"[FaceLandmarkerEngine] Downloading face_landmarker.task from {MODEL_URL}...")
        urllib.request.urlretrieve(MODEL_URL, MODEL_PATH)
        print(f"[FaceLandmarkerEngine] Download completed ({os.path.getsize(MODEL_PATH)} bytes).")
    return MODEL_PATH


class FaceLandmarkerEngine:
    """Singleton wrapper around Google MediaPipe Tasks-Vision FaceLandmarker."""

    _instance: Optional[FaceLandmarkerEngine] = None

    def __init__(self):
        model_file = _ensure_model_exists()
        base_options = python.BaseOptions(model_asset_path=model_file)
        options = vision.FaceLandmarkerOptions(
            base_options=base_options,
            running_mode=vision.RunningMode.IMAGE,
            num_faces=1,
            min_face_detection_confidence=0.45,
            min_face_presence_confidence=0.45,
            min_tracking_confidence=0.45,
            output_face_blendshapes=True,
            output_facial_transformation_matrixes=True,
        )
        self._detector = vision.FaceLandmarker.create_from_options(options)

    @classmethod
    def get_instance(cls) -> FaceLandmarkerEngine:
        if cls._instance is None:
            cls._instance = cls()
        return cls._instance

    def process_image(self, image_path: str) -> Dict[str, Any]:
        """Detects 478 3D facial landmarks from an image file and computes biometrics."""
        if not os.path.isfile(image_path):
            raise FileNotFoundError(f"Image not found at {image_path}")

        mp_image = mp.Image.create_from_file(image_path)
        detection_result = self._detector.detect(mp_image)

        if not detection_result.face_landmarks:
            return {
                "success": False,
                "face_detected": False,
                "landmarks_count": 0,
                "error": "No face detected in the provided image.",
            }

        raw_landmarks = detection_result.face_landmarks[0]
        return self._format_landmarks_and_metrics(raw_landmarks)

    def process_image_bytes(self, image_bytes: bytes) -> Dict[str, Any]:
        """Detects 478 3D facial landmarks from raw image bytes."""
        import cv2

        np_arr = np.frombuffer(image_bytes, np.uint8)
        cv_img = cv2.imdecode(np_arr, cv2.IMREAD_COLOR)
        if cv_img is None:
            return {
                "success": False,
                "face_detected": False,
                "landmarks_count": 0,
                "error": "Failed to decode image bytes.",
            }

        rgb_img = cv2.cvtColor(cv_img, cv2.COLOR_BGR2RGB)
        mp_image = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb_img)
        detection_result = self._detector.detect(mp_image)

        if not detection_result.face_landmarks:
            return {
                "success": False,
                "face_detected": False,
                "landmarks_count": 0,
                "error": "No face detected in frame.",
            }

        raw_landmarks = detection_result.face_landmarks[0]
        return self._format_landmarks_and_metrics(raw_landmarks)

    def _format_landmarks_and_metrics(self, landmarks: List[Any]) -> Dict[str, Any]:
        """Formats 478 raw 3D landmarks into normalized JSON array and computes biometrics."""
        num_points = len(landmarks)
        normalized_points: List[Dict[str, Any]] = []

        for i, lm in enumerate(landmarks):
            normalized_points.append({
                "index": i,
                "x": round(float(lm.x), 6),
                "y": round(float(lm.y), 6),
                "z": round(float(lm.z), 6),
                "visibility": round(float(getattr(lm, "visibility", 1.0) or 1.0), 4),
                "presence": round(float(getattr(lm, "presence", 1.0) or 1.0), 4),
            })

        # Key anatomical indices in MediaPipe 478-landmark topology:
        # Iris centers: 468 (Left Iris), 473 (Right Iris)
        # Eye outer/inner canthi:
        #   Left eye: outer 33, inner 133
        #   Right eye: inner 362, outer 263
        # Mandibular / Jawline:
        #   Left gonion: 172, Chin / gnathion: 152, Right gonion: 397
        # Facial thirds:
        #   Trichion / forehead top: 10, Glabella: 9, Subnasale: 2, Menton: 152
        # Zygomatic arches (cheekbone width): left 234, right 454

        left_iris = normalized_points[468] if num_points > 468 else normalized_points[0]
        right_iris = normalized_points[473] if num_points > 473 else normalized_points[0]

        # Interpupillary distance in normalized space
        ipd = math.sqrt(
            (right_iris["x"] - left_iris["x"]) ** 2 +
            (right_iris["y"] - left_iris["y"]) ** 2 +
            (right_iris["z"] - left_iris["z"]) ** 2
        )

        # Canthal tilt calculation
        left_outer = normalized_points[33]
        left_inner = normalized_points[133]
        right_inner = normalized_points[362]
        right_outer = normalized_points[263]

        # Left canthal angle: (inner.y - outer.y) / (inner.x - outer.x)
        # In image coordinates, y increases downwards. Positive canthal tilt means outer corner is higher than inner.
        left_dx = left_inner["x"] - left_outer["x"]
        left_dy = -(left_inner["y"] - left_outer["y"])  # inverted for anatomical y-up
        left_tilt_deg = math.degrees(math.atan2(left_dy, left_dx)) if abs(left_dx) > 1e-5 else 0.0

        right_dx = right_outer["x"] - right_inner["x"]
        right_dy = -(right_outer["y"] - right_inner["y"])
        right_tilt_deg = math.degrees(math.atan2(right_dy, right_dx)) if abs(right_dx) > 1e-5 else 0.0

        avg_canthal_tilt = round((left_tilt_deg + right_tilt_deg) / 2.0, 2)

        # Gonial Angle calculation (Jaw angle between ramus and mandibular body)
        # Left side: 132 (ramus) -> 172 (gonion) -> 150 (mandibular body)
        left_gonial_angle = self._compute_angle_3d(
            normalized_points[132],
            normalized_points[172],
            normalized_points[150]
        )
        # Right side: 361 (ramus) -> 397 (gonion) -> 379 (mandibular body)
        right_gonial_angle = self._compute_angle_3d(
            normalized_points[361],
            normalized_points[397],
            normalized_points[379]
        )
        avg_gonial_angle = round((left_gonial_angle + right_gonial_angle) / 2.0, 1)

        # Facial thirds calculation
        # Upper third: trichion (10) to glabella (9) or mid-brow (107 & 336)
        # Middle third: glabella (9) to subnasale (2)
        # Lower third: subnasale (2) to menton (152)
        t_y = normalized_points[10]["y"]
        g_y = normalized_points[9]["y"]
        sn_y = normalized_points[2]["y"]
        me_y = normalized_points[152]["y"]

        upper_dist = max(1e-4, abs(g_y - t_y))
        mid_dist = max(1e-4, abs(sn_y - g_y))
        lower_dist = max(1e-4, abs(me_y - sn_y))
        total_height = upper_dist + mid_dist + lower_dist

        upper_ratio = round(upper_dist / total_height, 3)
        mid_ratio = round(mid_dist / total_height, 3)
        lower_ratio = round(lower_dist / total_height, 3)

        # Facial width to height ratio (fWHR)
        # Bizygomatic width: dist(234, 454)
        # Midface height: dist(glabella 9, subnasale 2) or upper lip (0)
        bizygomatic_w = math.sqrt(
            (normalized_points[454]["x"] - normalized_points[234]["x"]) ** 2 +
            (normalized_points[454]["y"] - normalized_points[234]["y"]) ** 2
        )
        upper_lip_y = normalized_points[0]["y"]
        midface_h = max(1e-4, abs(upper_lip_y - g_y))
        fwhr = round(bizygomatic_w / midface_h, 2)

        # Midline symmetry index
        # Measure lateral symmetry of paired landmarks across sagittal midline (landmark 1, 2, 9, 152)
        midline_x = (normalized_points[9]["x"] + normalized_points[2]["x"] + normalized_points[152]["x"]) / 3.0
        symmetry_diffs = []
        pairs = [(33, 263), (133, 362), (234, 454), (172, 397), (61, 291)]
        for left_idx, right_idx in pairs:
            dist_left = abs(normalized_points[left_idx]["x"] - midline_x)
            dist_right = abs(normalized_points[right_idx]["x"] - midline_x)
            diff = abs(dist_left - dist_right) / max(1e-4, (dist_left + dist_right) / 2.0)
            symmetry_diffs.append(diff)
        symmetry_score = round(max(0.0, 100.0 - (float(np.mean(symmetry_diffs)) * 100.0)), 1)

        return {
            "success": True,
            "face_detected": True,
            "landmarks_count": num_points,
            "landmarks_3d": normalized_points,
            "iris_landmarks": {
                "left_iris_center": left_iris,
                "right_iris_center": right_iris,
                "interpupillary_distance": round(ipd, 4),
            },
            "canthal_tilt": {
                "left_tilt_deg": round(left_tilt_deg, 2),
                "right_tilt_deg": round(right_tilt_deg, 2),
                "average_tilt_deg": avg_canthal_tilt,
                "orientation": "positive" if avg_canthal_tilt > 2.0 else ("neutral" if avg_canthal_tilt >= -2.0 else "negative"),
            },
            "jawline_metrics": {
                "gonial_angle_deg": avg_gonial_angle,
                "ideal_range": "115° - 128°",
            },
            "facial_thirds": {
                "upper_third_ratio": upper_ratio,
                "middle_third_ratio": mid_ratio,
                "lower_third_ratio": lower_ratio,
                "ideal_ratio": "0.33 : 0.33 : 0.33",
            },
            "fwhr": fwhr,
            "symmetry_score": symmetry_score,
        }

    def _compute_angle_3d(self, p1: Dict[str, Any], p2: Dict[str, Any], p3: Dict[str, Any]) -> float:
        """Computes the 3D angle at vertex p2 formed by rays p2->p1 and p2->p3 in degrees."""
        v1 = np.array([p1["x"] - p2["x"], p1["y"] - p2["y"], p1["z"] - p2["z"]])
        v2 = np.array([p3["x"] - p2["x"], p3["y"] - p2["y"], p3["z"] - p2["z"]])

        norm1 = np.linalg.norm(v1)
        norm2 = np.linalg.norm(v2)
        if norm1 < 1e-6 or norm2 < 1e-6:
            return 120.0

        cos_angle = np.dot(v1, v2) / (norm1 * norm2)
        cos_angle = np.clip(cos_angle, -1.0, 1.0)
        return float(np.degrees(np.arccos(cos_angle)))
