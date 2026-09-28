// lib/features/diary/data/sources/diary_custom_protocol_service.dart

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DiaryCustomProtocol {
  final String id;
  final String title;
  final String tag;
  final String frequency;
  final bool isCompleted;

  const DiaryCustomProtocol({
    required this.id,
    required this.title,
    this.tag = 'Habit',
    this.frequency = 'Daily',
    this.isCompleted = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'tag': tag,
        'frequency': frequency,
      };

  factory DiaryCustomProtocol.fromJson(Map<String, dynamic> json) =>
      DiaryCustomProtocol(
        id: json['id'] as String,
        title: json['title'] as String,
        tag: json['tag'] as String? ?? 'Habit',
        frequency: json['frequency'] as String? ?? 'Daily',
      );

  DiaryCustomProtocol copyWith({
    String? id,
    String? title,
    String? tag,
    String? frequency,
    bool? isCompleted,
  }) =>
      DiaryCustomProtocol(
        id: id ?? this.id,
        title: title ?? this.title,
        tag: tag ?? this.tag,
        frequency: frequency ?? this.frequency,
        isCompleted: isCompleted ?? this.isCompleted,
      );
}

/// Reactive local persistence service for custom diary protocols & habits.
class DiaryCustomProtocolService extends ChangeNotifier {
  static final DiaryCustomProtocolService instance =
      DiaryCustomProtocolService._();
  DiaryCustomProtocolService._();

  static const String _protocolsKey = 'trainlibre_diary_custom_protocols';
  static const String _completedKeyPrefix =
      'trainlibre_diary_custom_completed_';

  List<DiaryCustomProtocol> _protocols = [];
  Set<String> _completedTodayIds = {};
  bool _initialized = false;

  List<DiaryCustomProtocol> get protocols =>
      _protocols.map((p) => p.copyWith(isCompleted: _completedTodayIds.contains(p.id))).toList();

  int get completedTodayCount =>
      _protocols.where((p) => _completedTodayIds.contains(p.id)).length;

  String _getTodayKey() {
    final now = DateTime.now();
    return '$_completedKeyPrefix${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> init() async {
    if (_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final todayKey = _getTodayKey();

      // Load protocols list
      final rawProtocols = prefs.getString(_protocolsKey);
      if (rawProtocols != null && rawProtocols.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(rawProtocols) as List<dynamic>;
        _protocols = decoded
            .map((item) =>
                DiaryCustomProtocol.fromJson(item as Map<String, dynamic>))
            .toList();
      } else {
        // High-value defaults if brand new
        _protocols = [
          const DiaryCustomProtocol(
            id: 'default_ice_facial',
            title: 'Morning Ice Water Facial Immersion',
            tag: 'Vascular / Puffiness',
            frequency: 'Daily • Morning',
          ),
          const DiaryCustomProtocol(
            id: 'default_mewing',
            title: 'Submental Palate Suction Posture',
            tag: 'Orthotropics',
            frequency: 'Continuous',
          ),
        ];
        await _saveProtocolsToPrefs(prefs);
      }

      // Load today's completed ids
      final rawCompleted = prefs.getString(todayKey);
      if (rawCompleted != null && rawCompleted.isNotEmpty) {
        final List<dynamic> decodedCompleted =
            jsonDecode(rawCompleted) as List<dynamic>;
        _completedTodayIds = decodedCompleted.map((e) => e.toString()).toSet();
      } else {
        _completedTodayIds = {};
      }
    } catch (e) {
      debugPrint('[DiaryCustomProtocolService] init error: $e');
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  Future<void> addProtocol({
    required String title,
    String tag = 'Skincare',
    String frequency = 'Daily',
  }) async {
    await init();
    final newProtocol = DiaryCustomProtocol(
      id: 'proto_${DateTime.now().millisecondsSinceEpoch}',
      title: title.trim(),
      tag: tag.trim().isEmpty ? 'Habit' : tag.trim(),
      frequency: frequency.trim().isEmpty ? 'Daily' : frequency.trim(),
    );
    _protocols.add(newProtocol);
    final prefs = await SharedPreferences.getInstance();
    await _saveProtocolsToPrefs(prefs);
    notifyListeners();
  }

  Future<void> deleteProtocol(String id) async {
    await init();
    _protocols.removeWhere((p) => p.id == id);
    _completedTodayIds.remove(id);
    final prefs = await SharedPreferences.getInstance();
    await _saveProtocolsToPrefs(prefs);
    await _saveCompletedToPrefs(prefs);
    notifyListeners();
  }

  Future<void> toggleCompletion(String id) async {
    await init();
    if (_completedTodayIds.contains(id)) {
      _completedTodayIds.remove(id);
    } else {
      _completedTodayIds.add(id);
    }
    final prefs = await SharedPreferences.getInstance();
    await _saveCompletedToPrefs(prefs);
    notifyListeners();
  }

  Future<void> _saveProtocolsToPrefs(SharedPreferences prefs) async {
    final raw = jsonEncode(_protocols.map((p) => p.toJson()).toList());
    await prefs.setString(_protocolsKey, raw);
  }

  Future<void> _saveCompletedToPrefs(SharedPreferences prefs) async {
    final todayKey = _getTodayKey();
    final raw = jsonEncode(_completedTodayIds.toList());
    await prefs.setString(todayKey, raw);
  }
}
