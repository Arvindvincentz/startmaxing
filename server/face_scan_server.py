# server/face_scan_server.py
"""FastAPI Backend Server for 3D Face Reconstruction & Measurement Pipeline.

Exposes REST APIs for asynchronous multi-angle face scanning, 3D reconstruction,
biometric geometry extraction, and PLY point cloud streaming.
"""
from __future__ import annotations

import asyncio
import os
import shutil
import time
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional

from fastapi import FastAPI, File, Form, HTTPException, UploadFile, BackgroundTasks
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel

from .geometry_measurement_engine import FacialMeasurementEngine
from .faceanything_adapter import FaceAnythingAdapter
from .face_landmarker_engine import FaceLandmarkerEngine

app = FastAPI(
    title="FaceAnything 3D Biometric Reconstruction API",
    description="Multi-angle 3D face scanning, geometric landmark extraction, and measurement pipeline.",
    version="1.0.0",
)

# This server is a development and bench tool. It handles unencrypted photos of
# people's faces with no authentication of any kind, so the origins that may
# drive it are limited to the loopback addresses a local test would use — not a
# production domain.
app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://127.0.0.1",
        "http://localhost",
        "http://localhost:3000",
        "http://localhost:8080",
    ],
    allow_credentials=False,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["*"],
)

# In-memory job state store
JOBS: Dict[str, Dict[str, Any]] = {}
STORAGE_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "scans_storage"))
os.makedirs(STORAGE_ROOT, exist_ok=True)

#: How long a finished job and its captured frames are kept before being reaped.
JOB_TTL_SECONDS = 900.0

adapter = FaceAnythingAdapter()


def _sweep_jobs() -> None:
    """Drops finished jobs and their stored frames once they are past their TTL.

    Without this both the in-memory store and ``scans_storage`` grew for the
    lifetime of the process, and every captured face stayed on disk forever.
    """
    now = time.time()
    for scan_id, job in list(JOBS.items()):
        finished_at = job.get("completed_at") or job.get("created_at", now)
        if now - finished_at <= JOB_TTL_SECONDS:
            continue
        JOBS.pop(scan_id, None)
        shutil.rmtree(os.path.join(STORAGE_ROOT, scan_id), ignore_errors=True)


class HealthResponse(BaseModel):
    status: str
    faceanything: Dict[str, Any]
    timestamp: float


def _async_process_scan(scan_id: str, job_dir: str):
    """Background worker for 3D reconstruction and measurement calculation."""
    try:
        job = JOBS[scan_id]

        # Validate frontal image presence and integrity
        front_path = os.path.join(job_dir, "01_front.jpg")
        if not os.path.isfile(front_path) or os.path.getsize(front_path) < 128:
            job["status"] = "failed"
            job["is_face_detected"] = False
            job["error"] = "No face detected in frontal frame. Please capture a clear, well-lit photo."
            return

        try:
            from PIL import Image
            with Image.open(front_path) as img:
                w, h = img.size
                if w < 64 or h < 64:
                    job["status"] = "failed"
                    job["is_face_detected"] = False
                    job["error"] = "Frontal frame resolution too low. Face not detectable."
                    return
        except Exception:
            pass

        job["status"] = "analyzing"
        job["progress"] = 40
        job["status_message"] = "Extracting 478 facial landmarks..."

        # Extract 478 MediaPipe 3D facial landmarks from the frontal frame.
        landmarks_3d_data = None
        try:
            landmarker = FaceLandmarkerEngine.get_instance()
            lm_result = landmarker.process_image(front_path)
            if lm_result.get("face_detected"):
                landmarks_3d_data = lm_result
        except Exception as e:
            job["status"] = "failed"
            job["is_face_detected"] = False
            job["error"] = f"Facial landmark extraction failed: {e}"
            job["completed_at"] = time.time()
            return

        # A face has to be found *before* anything is measured. This check used
        # to be absent and the completion branch asserted is_face_detected=True
        # unconditionally, so an empty or unusable frame came back as a
        # successful scan with a score attached to it.
        if landmarks_3d_data is None:
            job["status"] = "failed"
            job["is_face_detected"] = False
            job["error"] = (
                "No face detected in the frontal frame. Please capture a clear, "
                "well-lit photo with your face inside the frame."
            )
            job["completed_at"] = time.time()
            return

        # Structural reconstruction is optional and only used for the PLY
        # download; it must never influence the measurements.
        recon_out_dir = os.path.join(job_dir, "output")
        recon_result = adapter.run_reconstruction(
            frames_dir=job_dir,
            output_dir=recon_out_dir,
        )

        job["status"] = "analyzing"
        job["progress"] = 80
        job["status_message"] = "Computing measurements from the extracted landmarks..."

        try:
            engine_points = FacialMeasurementEngine.from_mediapipe_landmarks(
                landmarks_3d_data["landmarks_3d"]
            )
        except (KeyError, TypeError, ValueError) as e:
            job["status"] = "failed"
            job["is_face_detected"] = False
            job["error"] = f"The extracted landmarks could not be measured: {e}"
            job["completed_at"] = time.time()
            return

        # Measured from the subject's own landmarks. Not a canonical template:
        # that previously made these numbers identical for every user.
        analysis = FacialMeasurementEngine.compute_measurements(
            landmarks_3d=engine_points,
            # A photograph carries no scale reference, so distances come back in
            # normalized units and never claim to be millimetres.
            has_absolute_scale=False,
        )

        ply_file = recon_result.get("ply_path")
        has_mesh = bool(recon_result.get("reconstruction_available")) and (
            ply_file is not None and os.path.isfile(ply_file)
        )

        job["status"] = "complete"
        job["progress"] = 100
        job["is_face_detected"] = True
        job["status_message"] = "Biometric evaluation complete."
        job["measurements"] = analysis["measurements"]
        job["overall_score"] = analysis["overall_biometric_score"]
        job["summary_insights"] = analysis["summary_insights"]
        # Only the sub-scores this pipeline actually derives are reported. The
        # others are left out rather than copied from the overall score, so the
        # client's own fallback (not an invented number) is what the user sees.
        job["symmetry_score"] = round(
            float(analysis["measurements"]["bilateral_symmetry"]["value"]) / 10.0, 1
        )
        job["ply_url"] = f"/api/face-scan/{scan_id}/ply" if has_mesh else None
        job["landmarks_3d"] = landmarks_3d_data
        job["reconstruction_meta"] = {
            "engine": recon_result.get("engine", "Unavailable"),
            "reconstruction_available": has_mesh,
            "ply_path": ply_file if has_mesh else None,
        }
        job["completed_at"] = time.time()

    except Exception as e:
        if scan_id in JOBS:
            JOBS[scan_id]["status"] = "failed"
            JOBS[scan_id]["is_face_detected"] = False
            JOBS[scan_id]["error"] = str(e)
            JOBS[scan_id]["completed_at"] = time.time()


@app.get("/api/health")
def health_check():
    """Returns server status, hardware capabilities, and FaceAnything availability."""
    caps = adapter.inspect_capabilities()
    return {
        "status": "healthy",
        "faceanything": caps,
        "active_jobs": len(JOBS),
        "timestamp": time.time(),
    }


@app.post("/api/face-scan")
async def create_face_scan(
    background_tasks: BackgroundTasks,
    front: UploadFile = File(...),
    slight_left: Optional[UploadFile] = File(None),
    left_profile: Optional[UploadFile] = File(None),
    slight_right: Optional[UploadFile] = File(None),
    right_profile: Optional[UploadFile] = File(None),
    device_platform: Optional[str] = Form(None),
    device_model: Optional[str] = Form(None),
):
    """Initiates an asynchronous multi-angle 3D face scan reconstruction."""
    _sweep_jobs()
    scan_id = str(uuid.uuid4())
    job_dir = os.path.join(STORAGE_ROOT, scan_id)
    os.makedirs(job_dir, exist_ok=True)

    # Save incoming frames
    frames = {
        "01_front.jpg": front,
        "02_slight_left.jpg": slight_left,
        "03_left_profile.jpg": left_profile,
        "04_slight_right.jpg": slight_right,
        "05_right_profile.jpg": right_profile,
    }

    saved_count = 0
    for filename, upload_file in frames.items():
        if upload_file is not None:
            dest = os.path.abspath(os.path.join(job_dir, filename))
            # Containment guard: every frame must land inside STORAGE_ROOT.
            # Legitimate requests always satisfy this; anything escaping it is
            # rejected instead of being written outside the storage directory.
            if os.path.commonpath([STORAGE_ROOT, dest]) != STORAGE_ROOT:
                shutil.rmtree(job_dir, ignore_errors=True)
                raise HTTPException(
                    status_code=400,
                    detail="Invalid frame storage path.",
                )
            if os.path.isdir(dest):
                shutil.rmtree(job_dir, ignore_errors=True)
                raise HTTPException(
                    status_code=400,
                    detail="Invalid frame storage path.",
                )
            content = await upload_file.read()
            Path(dest).write_bytes(content)
            saved_count += 1

    if saved_count == 0:
        shutil.rmtree(job_dir, ignore_errors=True)
        raise HTTPException(status_code=400, detail="At least one frontal face frame is required.")

    JOBS[scan_id] = {
        "scan_id": scan_id,
        "status": "uploading",
        "progress": 15,
        "status_message": f"Received {saved_count} multi-angle frames. Starting pipeline...",
        "frame_count": saved_count,
        "device_platform": device_platform or device_model,
        "created_at": time.time(),
        # Present-and-null from the start so every poll has the same shape,
        # whether the job ends in a result or in a failure. A failed job used to
        # omit these keys entirely, and a client reading `ply_url` off it got a
        # KeyError instead of "unavailable".
        "is_face_detected": False,
        "measurements": None,
        "overall_score": None,
        "ply_url": None,
    }

    # Launch asynchronous background processing
    background_tasks.add_task(_async_process_scan, scan_id, job_dir)

    return {
        "scan_id": scan_id,
        "status": "queued",
        "frame_count": saved_count,
        "poll_url": f"/api/face-scan/{scan_id}",
    }


@app.get("/api/face-scan/{scan_id}")
def get_face_scan_status(scan_id: str):
    """Poll the status and retrieve results of a 3D face reconstruction scan."""
    if scan_id not in JOBS:
        raise HTTPException(status_code=404, detail="Scan ID not found.")
    return JOBS[scan_id]


@app.get("/api/face-scan/{scan_id}/ply")
def get_face_scan_ply(scan_id: str):
    """Download the reconstructed 3D point cloud file (.ply)."""
    if scan_id not in JOBS:
        raise HTTPException(status_code=404, detail="Scan ID not found.")

    job = JOBS[scan_id]
    ply_path = job.get("reconstruction_meta", {}).get("ply_path")
    if not ply_path or not os.path.isfile(ply_path):
        raise HTTPException(status_code=404, detail="3D PLY mesh not ready or failed to generate.")

    return FileResponse(
        path=ply_path,
        media_type="application/octet-stream",
        filename=f"face_scan_3d_{scan_id}.ply",
    )


@app.post("/api/face-landmarks-3d")
async def extract_face_landmarks_3d(image: UploadFile = File(...)):
    """Extracts dense 478 3D facial landmarks and biometric vectors using MediaPipe Tasks-Vision."""
    content = await image.read()
    if len(content) < 128:
        raise HTTPException(status_code=400, detail="Invalid or empty image file.")

    try:
        landmarker = FaceLandmarkerEngine.get_instance()
        result = landmarker.process_image_bytes(content)
        if not result.get("success") or not result.get("face_detected"):
            raise HTTPException(status_code=422, detail=result.get("error", "No face detected in the image."))
        return result
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"3D landmark extraction error: {str(e)}")



if __name__ == "__main__":
    import uvicorn

    # Loopback by default. Binding 0.0.0.0 put an unauthenticated endpoint that
    # accepts photos of faces on every network the machine joined; a caller who
    # really needs that can opt in explicitly.
    host = os.environ.get("FACE_SCAN_HOST", "127.0.0.1")
    port = int(os.environ.get("FACE_SCAN_PORT", "8000"))
    uvicorn.run(app, host=host, port=port)
