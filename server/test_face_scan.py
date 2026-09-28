# server/test_face_scan.py
"""Automated verification of the 3D Face Scan backend server.

Two things are checked here:

* a capture with no face in it must fail and must return no numbers at all;
* the MediaPipe -> anatomical landmark mapping is exercised against an input
  whose expected output is known, so the measurement engine is provably reading
  the subject's own landmarks rather than a canonical template.
"""
import io
import time

from starlette.testclient import TestClient

from server.face_scan_server import app
from server.geometry_measurement_engine import FacialMeasurementEngine

# MediaPipe landmark indices used by the mapping.
_TRICHION = 10
_GLABELLA = 9
_NASION = 168
_PRONASALE = 1
_SUBNASALE = 2
_UPPER_LIP_INNER = 13
_LOWER_LIP_INNER = 14
_GNATHION = 152
_POGONION = 175
_LEFT_ZYGION = 234
_RIGHT_ZYGION = 454
_LEFT_GONION = 172
_RIGHT_GONION = 397
_LEFT_EXOCANTHION = 33
_LEFT_ENDOCANTHION = 133
_RIGHT_ENDOCANTHION = 362
_RIGHT_EXOCANTHION = 263

#: Deliberately asymmetric so the measured symmetry is not a round number.
_DELIBERATE_ASYMMETRY = 0.006


def _build_synthetic_landmarks():
    """A 478-entry MediaPipe-shaped landmark list with known positions."""
    points = [
        {"index": i, "x": 0.5, "y": 0.5, "z": 0.0, "visibility": 1.0, "presence": 1.0}
        for i in range(478)
    ]
    known = {
        _TRICHION: (0.500, 0.10, 0.000),
        _GLABELLA: (0.500, 0.35, 0.020),
        _NASION: (0.500, 0.42, 0.050),
        _PRONASALE: (0.500, 0.55, 0.100),
        _SUBNASALE: (0.500, 0.60, 0.030),
        _UPPER_LIP_INNER: (0.500, 0.660, 0.020),
        _LOWER_LIP_INNER: (0.500, 0.680, 0.020),
        _POGONION: (0.500, 0.800, 0.030),
        _GNATHION: (0.500, 0.850, -0.010),
        _LEFT_ZYGION: (0.280, 0.450, -0.050),
        _RIGHT_ZYGION: (0.720, 0.450, -0.050),
        _LEFT_GONION: (0.340, 0.700, -0.100),
        _RIGHT_GONION: (0.660, 0.700, -0.100),
        _LEFT_EXOCANTHION: (0.320, 0.380, -0.020),
        _LEFT_ENDOCANTHION: (0.440, 0.400, 0.000),
        _RIGHT_ENDOCANTHION: (0.560, 0.400, 0.000),
        _RIGHT_EXOCANTHION: (0.680 + _DELIBERATE_ASYMMETRY, 0.380, -0.020),
    }
    for index, (x, y, z) in known.items():
        points[index] = {
            "index": index,
            "x": x,
            "y": y,
            "z": z,
            "visibility": 1.0,
            "presence": 1.0,
        }
    return points


def test_landmark_mapping_uses_the_subject_positions():
    points = FacialMeasurementEngine.from_mediapipe_landmarks(_build_synthetic_landmarks())

    assert points.shape == (16, 3), f"unexpected engine point count: {points.shape}"

    # Slot semantics, not mesh order: slot 0 is the trichion, 8/9 the zygions,
    # 10/11 the gonions, 12-15 the canthi.
    assert points[0][1] == 0.10, "slot 0 must be the trichion"
    assert abs(points[8][0] - 0.280) < 1e-6, "slot 8 must be the left zygion"
    assert abs(points[9][0] - 0.720) < 1e-6, "slot 9 must be the right zygion"
    assert abs(points[10][1] - 0.700) < 1e-6, "slot 10 must be the left gonion"
    assert abs(points[11][0] - 0.660) < 1e-6, "slot 11 must be the right gonion"
    assert abs(points[12][0] - 0.320) < 1e-6, "slot 12 must be the left exocanthion"
    assert abs(points[15][0] - (0.680 + _DELIBERATE_ASYMMETRY)) < 1e-6, (
        "slot 15 must be the right exocanthion"
    )

    # Slot 5 (stomion) is the mid-point of the two inner-lip landmarks.
    assert abs(points[5][1] - 0.670) < 1e-6, "slot 5 must be the stomion mid-point"


def test_measurements_refuse_to_run_without_landmarks():
    try:
        FacialMeasurementEngine.compute_measurements()
    except ValueError:
        return
    raise AssertionError("compute_measurements must reject a missing landmark set")


def test_measurements_are_derived_and_are_not_claimed_as_millimetres():
    points = FacialMeasurementEngine.from_mediapipe_landmarks(_build_synthetic_landmarks())
    analysis = FacialMeasurementEngine.compute_measurements(
        landmarks_3d=points,
        has_absolute_scale=False,
    )

    measurements = analysis["measurements"]
    for key in (
        "facial_thirds",
        "facial_width_to_height_ratio",
        "bizygomatic_width",
        "bigonial_width",
        "gonial_angle",
        "bilateral_symmetry",
    ):
        assert key in measurements, f"missing measurement: {key}"

    # No scale reference exists in a photograph, so nothing may claim to be mm.
    assert measurements["bizygomatic_width"]["unit"] != "mm"
    assert "uncalibrated" in measurements["bizygomatic_width"]["unit"]
    assert analysis["has_absolute_scale"] is False

    # The condyle is not a visible landmark, and the confidence must say so.
    assert measurements["gonial_angle"]["condyle_estimated"] is True
    assert measurements["gonial_angle"]["confidence"] < 0.8

    # Real, per-subject numbers rather than one clamped constant.
    symmetry = measurements["bilateral_symmetry"]["value"]
    assert 0.0 < symmetry <= 100.0
    assert symmetry < 100.0, "a deliberately asymmetric input must not score 100%"
    assert 1.0 <= analysis["overall_biometric_score"] <= 10.0


def test_landmark_list_too_short_is_rejected():
    try:
        FacialMeasurementEngine.from_mediapipe_landmarks([{"x": 0.0, "y": 0.0, "z": 0.0}] * 10)
    except ValueError:
        return
    raise AssertionError("a short landmark list must raise ValueError")


def test_a_frame_without_a_face_fails_without_producing_a_score():
    client = TestClient(app)

    print("[1/3] Testing GET /api/health...")
    resp = client.get("/api/health")
    assert resp.status_code == 200, f"Health check failed: {resp.text}"
    health = resp.json()
    print(f" -> Status: {health['status']}, License: {health['faceanything']['license']}")

    print("[2/3] Testing POST /api/face-scan with a non-face frame...")
    dummy_img = io.BytesIO(b"\xFF\xD8\xFF\xE0\x00\x10JFIF" + b"\x00" * 200)
    files = {"front": ("front.jpg", dummy_img, "image/jpeg")}
    data = {"device_platform": "android"}

    post_resp = client.post("/api/face-scan", files=files, data=data)
    assert post_resp.status_code == 200, f"POST /api/face-scan failed: {post_resp.text}"
    scan_id = post_resp.json()["scan_id"]
    print(f" -> Scan created: {scan_id}, status: {post_resp.json()['status']}")

    print(f"[3/3] Polling GET /api/face-scan/{scan_id}...")
    start_t = time.time()
    result_data = None
    while time.time() - start_t < 120.0:
        poll_resp = client.get(f"/api/face-scan/{scan_id}")
        assert poll_resp.status_code == 200
        result_data = poll_resp.json()
        status = result_data["status"]
        print(f" -> State: {status} ({result_data.get('progress', 0)}%)")
        if status in ("complete", "failed"):
            break
        time.sleep(0.5)

    assert result_data is not None, "scan never reported a state"
    assert result_data["status"] == "failed", (
        "a frame with no face in it must fail the scan, not complete it: "
        f"{result_data}"
    )
    assert result_data["is_face_detected"] is False
    assert "measurements" not in result_data or result_data["measurements"] is None, (
        "a failed scan must not return measurements"
    )
    assert "overall_score" not in result_data or result_data["overall_score"] is None, (
        "a failed scan must not return a score"
    )
    assert result_data["ply_url"] is None, "no reconstruction means no PLY download"

    # The PLY endpoint must 404 rather than serve a placeholder mesh.
    ply_resp = client.get(f"/api/face-scan/{scan_id}/ply")
    assert ply_resp.status_code == 404, (
        f"expected 404 for an unavailable reconstruction, got {ply_resp.status_code}"
    )

    print("\nALL BACKEND CONTRACT TESTS PASSED SUCCESSFULLY!")


if __name__ == "__main__":
    test_landmark_mapping_uses_the_subject_positions()
    test_measurements_refuse_to_run_without_landmarks()
    test_measurements_are_derived_and_are_not_claimed_as_millimetres()
    test_landmark_list_too_short_is_rejected()
    test_a_frame_without_a_face_fails_without_producing_a_score()
