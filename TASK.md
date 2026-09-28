# TASK.md - Train Libre: real face scan, design cleanup, Razorpay check

Project: C:\Users\mrleo\Downloads\train-libre-main (Flutter app, Android/iOS)
Owner: Arvind (not technical; explain in plain language, report honestly)
Source of truth: this file. Do not replace requirements with new interpretations.

## Goal
Make the Scan page's Face tab a REAL 3D face scan that produces trustworthy
ratings, and make the app look simple, minimal and cohesive like the Diary page.

## User intent
- Main frustration: the Face scan page is completely broken. Success = the whole
  scan page works perfectly.
- Previous AI agent (Antigravity) fabricated UI mockups, added temporary code,
  removed existing things, and claimed "fixed" while the same problems came back.
  Nothing may be faked, and no claim of success without proof.

## Visual requirements
- Scan page: replace the violet theme with the Diary page theme (dark, simple,
  minimal). No neon, no fake HUD clutter.
- Diary (Today) page: remove the separate daily mission card. Replace the
  challenge chip (swords icon + number, right after "Stats" in the header) with a
  daily-streak style chip. Dark theme, NO yellow or other bright colours.
  Scope: Diary page only.
- Fix Today's Protocol (Skincare) and Log Intake cards so they follow the Diary
  design system (a few things there do not match today).
- User will judge from screenshots. Use the Diary page as the design reference.

## Behavioral requirements (INPUT -> PROCESS -> OUTPUT)
- Rotation flow like the Gemini avatar face scan: ask to turn right; the user
  turns; the app tracks the head in real time; on success show a tick; then ask
  left; then up and down.
- Live head pose (yaw/pitch) must come from real face landmarks on the phone
  camera, frame by frame. The on-screen guide must follow the real head.
- After all poses are verified, build the 3D measurements from the real landmarks
  and produce the rating (MediaPipe landmarks + AI vision model).
- PSL rating: show an empty state until a real scan exists.
- Everything runs on the phone. No dependency on a PC server or adb.
- On failure (no face, bad light, too far/close): show guided tips (light,
  distance, position) plus a Retry button. Never say "face detected" unless a
  real face is found in the current frame.
- REAL behavior only. No mock or placeholder results.

## Technical requirements
- Server-free: move landmark detection and rating fully on-device (Flutter).
  Remove the hard dependency on http://127.0.0.1:8000 for the scan.
- Findings from read-only inspection (verify before relying on them):
  * lib/features/scan/presentation/scan_hub_screen.dart: yaw is driven by an
    animation timer (_yawSweepController, 3200 ms, repeat/reverse), not by the head.
  * lib/features/looksmaxing/presentation/widgets/gemini_avatar_face_scanner.dart:
    wireframe is drawn from hardcoded coordinates.
  * lib/features/looksmaxing/data/face_3d_scan_service.dart: on server failure it
    returns fake data (478 identical landmarks, faceDetected true, fixed metrics)
    and fills missing scores with 7.0 plus canned text. This fake fallback must go.
  * server/ contains real MediaPipe landmark and geometry code that can guide the
    on-device logic.
- Inspect the Face tab camera source before changing it (screen imports a
  QR scanner camera library).

## Existing functionality to preserve
- Diary page (mostly working), Today's Protocol, Log Intake (design fixes only).
- Razorpay authentication and payment flow: do not change without reading first.
- Everything else that works today. Never remove a feature because the new
  implementation is easier.

## Explicitly forbidden
- Mockups, fake results, hardcoded ratings or default scores shown as real.
- Temporary implementations; silently deleting features; unrelated changes.
- Declaring success because the app builds.
- Bright/yellow colours in the mission chip; violet theme on the Scan page.

## Success criteria
- Turning the head is tracked live and each pose (right, left, up, down) is
  verified with a tick only when truly reached.
- A full scan produces a rating from real landmarks; no rating without a scan.
- Scan page matches the Diary theme; daily mission card removed; new streak chip
  in place; Protocol and Log Intake match the design system.
- No fake "face detected" state anywhere.

## Failure cases
- No face / low light / too far or close: guided tips plus Retry.
- Camera permission denied: clear message with a way to open settings.
- Scan interrupted midway: safe restart, no partial fake result saved.

## Open questions
- Razorpay: which places are broken or lagging, and what exactly happens? Read
  the code and reproduce before any change.
- Which on-device AI vision model produces the rating (existing VisionPsy-Nano /
  LookMaxxingAI setup vs another)? Must be real and run offline.
- Exact look of the daily-streak chip (icon, text, tap action).
- Exact list and order of poses beyond right, left, up/down.
- Where the PSL formula and thresholds come from.
