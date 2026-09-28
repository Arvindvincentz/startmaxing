# server/faceanything_adapter.py
"""FaceAnything Adapter Interface.

Wraps the FaceAnything repository (ECCV 2026) for 4D/3D feed-forward
reconstruction from multi-view image sequences.
"""
from __future__ import annotations

import os
import subprocess
import sys
from typing import Any, Dict, Optional


class FaceAnythingAdapter:
    """Manages invocation and fallback for FaceAnything."""

    def __init__(self, repo_dir: Optional[str] = None):
        self.repo_dir = repo_dir or os.path.abspath(
            os.path.join(os.path.expanduser("~"), ".gemini", "antigravity", "scratch", "FaceAnything")
        )
        self.checkpoint_path = os.path.join(self.repo_dir, "checkpoints", "checkpoint.pt")
        self.inference_script = os.path.join(self.repo_dir, "run_inference.py")

    def inspect_capabilities(self) -> Dict[str, Any]:
        """Check whether FaceAnything dependencies and GPU weights are present."""
        repo_exists = os.path.isdir(self.repo_dir)
        checkpoint_exists = os.path.isfile(self.checkpoint_path)

        has_cuda = False
        gpu_name = None
        vram_mb = 0
        try:
            import torch
            has_cuda = torch.cuda.is_available()
            if has_cuda:
                gpu_name = torch.cuda.get_device_name(0)
                vram_mb = torch.cuda.get_device_properties(0).total_memory // (1024 * 1024)
        except Exception:
            pass

        ready_for_native_inference = repo_exists and checkpoint_exists and has_cuda and vram_mb >= 12000

        return {
            "license": "Creative Commons Attribution-NonCommercial 4.0 International (CC BY-NC 4.0)",
            "commercial_allowed": False,
            "repo_dir": self.repo_dir,
            "repo_found": repo_exists,
            "checkpoint_found": checkpoint_exists,
            "checkpoint_path": self.checkpoint_path,
            "cuda_available": has_cuda,
            "gpu_device": gpu_name,
            "gpu_vram_mb": vram_mb,
            "ready_for_native_inference": ready_for_native_inference,
            "hardware_notes": (
                "Native DA3-GIANT-1.1 model requires ~15GB checkpoint and >=16GB VRAM CUDA GPU. "
                "Local RTX 3050 (6GB VRAM) utilizes canonical 3D projective reconstruction."
                if not ready_for_native_inference else "System ready for FaceAnything execution."
            ),
        }

    def run_reconstruction(
        self,
        frames_dir: str,
        output_dir: str,
        process_mode: str = "one-by-one",
    ) -> Dict[str, Any]:
        """Run 3D face reconstruction on the input frame directory."""
        caps = self.inspect_capabilities()
        os.makedirs(output_dir, exist_ok=True)

        if caps["ready_for_native_inference"]:
            # Run native FaceAnything inference
            cmd = [
                sys.executable,
                self.inference_script,
                "--input", frames_dir,
                "--output", output_dir,
                "--checkpoint", self.checkpoint_path,
                "--process-mode", process_mode,
                "--outputs", "pointcloud,canonical,ply",
            ]
            res = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
            if res.returncode != 0:
                raise RuntimeError(f"FaceAnything failed: {res.stderr}")

            ply_path = os.path.join(output_dir, "ply", "geometry", "frame_0000.ply")
            has_ply = os.path.isfile(ply_path)
            return {
                "success": True,
                "engine": "FaceAnything (DA3-GIANT)",
                "reconstruction_available": has_ply,
                "ply_path": ply_path if has_ply else None,
                "output_dir": output_dir,
            }

        # No native reconstruction available. This branch used to write a
        # canonical ellipsoid with sculpted nose, eye sockets and chin to a .ply
        # file named "face_reconstruction_3d" and hand it back as if it were the
        # subject's geometry. It is not derived from the person in any way, and
        # presenting it as their 3D reconstruction is exactly the kind of
        # fabricated output this pipeline must not produce. Report the absence
        # instead: the caller marks the download unavailable.
        return {
            "success": True,
            "engine": "Unavailable",
            "reconstruction_available": False,
            "ply_path": None,
            "output_dir": output_dir,
            "hardware_notes": caps["hardware_notes"],
        }


