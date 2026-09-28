// lib/features/looksmaxing/data/look_photo_service.dart

import 'dart:convert';

import '../domain/models/face_depth_relief.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../domain/models/face_scan_result.dart';
import '../domain/models/look_photo_entry.dart';

/// Reactive service that manages persistence and retrieval of look photo entries.
class LookPhotoService extends ChangeNotifier {
  static final LookPhotoService instance = LookPhotoService._();
  LookPhotoService._();

  static const String _storageKey = 'trainlibre_look_photo_entries';
  List<LookPhotoEntry> _entries = [];
  bool _initialized = false;
  Future<void>? _initFuture;

  List<LookPhotoEntry> get allEntries => List.unmodifiable(_entries);
  LookPhotoEntry? get latestEntry => _entries.isNotEmpty ? _entries.first : null;

  Future<void> init() {
    if (_initialized) return Future.value();
    _initFuture ??= _loadEntries();
    return _initFuture!;
  }

  Future<void> _loadEntries() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
        final parsed = list
            .map((e) => LookPhotoEntry.fromJson(e as Map<String, dynamic>))
            .toList();
        // Discard only entries that are bogus by content (the removed sample
        // scan). Entries whose image file is missing are kept: a file can be
        // temporarily unavailable (iCloud eviction, an in-progress restore), and
        // dropping the entry erased the scan history permanently. The UI renders
        // a placeholder for a file it cannot load.
        _entries = parsed.where((e) {
          final isMock = e.imagePath.contains('sample_face') ||
              e.summary.contains('Outstanding facial harmony and strong jaw definition');
          return !isMock;
        }).toList();
        _entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));

        // If bogus entries were stripped, sync the cleaned list back to prefs
        if (_entries.length != parsed.length) {
          await _persist();
        }
      }

      // Ensure any legacy sample face avatar file in look_photos directory is removed
      try {
        final docDir = await getApplicationDocumentsDirectory();
        final sampleFile = File(p.join(docDir.path, 'look_photos', 'sample_face_avatar.png'));
        if (await sampleFile.exists()) {
          await sampleFile.delete();
        }
      } catch (_) {}
    } catch (e) {
      debugPrint('[LookPhotoService] Failed to load entries: $e');
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  List<LookPhotoEntry> getEntriesForDate(DateTime date) {
    return _entries.where((e) {
      return e.createdAt.year == date.year &&
          e.createdAt.month == date.month &&
          e.createdAt.day == date.day;
    }).toList();
  }

  LookPhotoEntry? getLatestEntryForDate(DateTime date) {
    final list = getEntriesForDate(date);
    return list.isNotEmpty ? list.first : null;
  }

  @visibleForTesting
  void resetForTesting([List<LookPhotoEntry>? initialEntries]) {
    _entries = initialEntries != null ? List.from(initialEntries) : [];
    _initialized = true;
    _initFuture = null;
    notifyListeners();
  }

  Future<LookPhotoEntry> addEntry({
    required File imageFile,
    required double overallScore,
    required String summary,
    required List<String> recommendations,
    double? symmetryScore,
    double? skinClarityScore,
    double? eyeHarmonyScore,
    String? aestheticTier,
    String? archetype,
    List<String>? strengths,
    String? engine,
    String? engineDetail,
    Map<String, dynamic>? measurements,
    FaceScanResult? meshScan,
    DateTime? date,
  }) async {
    await init();
    final docDir = await getApplicationDocumentsDirectory();
    final lookDir = Directory(p.join(docDir.path, 'look_photos'));
    if (!await lookDir.exists()) {
      await lookDir.create(recursive: true);
    }

    final id = const Uuid().v4();
    final targetPath = p.join(lookDir.path, 'look_$id.jpg');
    final savedFile = await imageFile.copy(targetPath);

    // The reconstruction is written beside the photo rather than into the entry:
    // it is a 478-vertex mesh with per-vertex counts, which has no business in a
    // preferences string, and a scan that produced no geometry writes no sidecar
    // at all rather than an empty one.
    //
    // The display-only relief rides in the same sidecar — it lives inside the
    // scan result — so a scan whose frames never fused but whose photoreal
    // view exists still writes one. A sidecar with a relief and no
    // reconstruction has an empty summary: nothing was measured, and the entry
    // says so by carrying none.
    String? meshPath;
    Map<String, dynamic>? meshMeta;
    final reconstruction = meshScan?.reconstruction;
    final relief = meshScan?.relief;
    if (reconstruction != null || relief != null) {
      final sidecar = File(p.join(lookDir.path, 'look_$id.mesh.json'));
      await sidecar.writeAsString(jsonEncode(meshScan!.toJson()));
      meshPath = sidecar.path;
      meshMeta = reconstruction != null
          ? reconstructionSummary(reconstruction, limits: meshScan.limits)
          : const {
              'scale_source': 'display-only',
              'scale_note': FaceDepthRelief.limitNote,
            };
    }

    final entry = LookPhotoEntry(
      id: id,
      imagePath: savedFile.path,
      createdAt: date ?? DateTime.now(),
      overallScore: overallScore,
      symmetryScore: symmetryScore,
      skinClarityScore: skinClarityScore,
      summary: summary,
      recommendations: recommendations,
      eyeHarmonyScore: eyeHarmonyScore,
      aestheticTier: aestheticTier,
      archetype: archetype,
      strengths: strengths,
      engine: engine,
      engineDetail: engineDetail,
      measurements: measurements,
      meshPath: meshPath,
      meshMeta: meshMeta,
    );

    _entries.insert(0, entry);
    await _persist();
    notifyListeners();
    return entry;
  }

  Future<void> deleteEntry(String id) async {
    await init();
    final index = _entries.indexWhere((e) => e.id == id);
    if (index != -1) {
      final entry = _entries.removeAt(index);
      try {
        final f = File(entry.imagePath);
        if (await f.exists()) {
          await f.delete();
        }
        // The geometry goes with the entry: keeping an orphaned sidecar would
        // leave a mesh on disk with nothing to explain whose it was.
        final mesh = entry.meshPath;
        if (mesh != null) {
          final meshFile = File(mesh);
          if (await meshFile.exists()) {
            await meshFile.delete();
          }
        }
      } catch (_) {}
      await _persist();
      notifyListeners();
    }
  }

  /// No-op: Mock and demo face scans have been removed from the codebase.
  Future<void> seedSampleEntries({bool force = false}) async {
    return;
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonEncode(_entries.map((e) => e.toJson()).toList());
      await prefs.setString(_storageKey, raw);
    } catch (e) {
      debugPrint('[LookPhotoService] Failed to persist entries: $e');
    }
  }
}
