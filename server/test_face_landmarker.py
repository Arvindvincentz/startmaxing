# server/test_face_landmarker.py
"""Unit tests for 3D Face Landmarker Engine and normalized JSON output."""
import unittest
import os
from server.face_landmarker_engine import FaceLandmarkerEngine

class TestFaceLandmarkerEngine(unittest.TestCase):
    def setUp(self):
        self.engine = FaceLandmarkerEngine.get_instance()
        self.sample_image = os.path.abspath("assets/images/user_profile_default.png")

    def test_extract_3d_landmarks(self):
        self.assertTrue(os.path.isfile(self.sample_image), "Sample test image must exist")
        res = self.engine.process_image(self.sample_image)
        self.assertTrue(res["success"])
        self.assertTrue(res["face_detected"])
        self.assertEqual(res["landmarks_count"], 478)
        
        # Test normalized landmarks structure
        lms = res["landmarks_3d"]
        self.assertEqual(len(lms), 478)
        self.assertIn("x", lms[0])
        self.assertIn("y", lms[0])
        self.assertIn("z", lms[0])

        # Test iris tracking coordinates
        iris = res["iris_landmarks"]
        self.assertEqual(iris["left_iris_center"]["index"], 468)
        self.assertEqual(iris["right_iris_center"]["index"], 473)
        self.assertGreater(iris["interpupillary_distance"], 0.0)

        # Test canthal tilt
        canthal = res["canthal_tilt"]
        self.assertIn("average_tilt_deg", canthal)
        self.assertIn("orientation", canthal)

        # Test jaw metrics
        jaw = res["jawline_metrics"]
        self.assertIn("gonial_angle_deg", jaw)

        # Test facial thirds
        thirds = res["facial_thirds"]
        self.assertIn("upper_third_ratio", thirds)
        self.assertIn("middle_third_ratio", thirds)
        self.assertIn("lower_third_ratio", thirds)

if __name__ == "__main__":
    unittest.main()
