// test/features/looksmaxing/look_photo_entry_retention_test.dart

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/looksmaxing/data/look_photo_service.dart';

/// A stored scan whose image file cannot currently be opened must survive. The
/// loader used to delete any entry whose `imagePath` did not `existsSync()`,
/// which permanently erased scan history while a file was merely unavailable
/// (iCloud eviction, restore in progress). Bogus sample scans are still dropped.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps a missing-file entry but drops the removed sample scan', () async {
    final entries = <Map<String, dynamic>>[
      {
        'id': 'missing-file',
        'imagePath': 'C:/definitely/not/here/face.png',
        'createdAt': DateTime(2026, 1, 1).toIso8601String(),
        'overallScore': 7.4,
        'summary': 'Measured on-device',
        'recommendations': <String>[],
      },
      {
        'id': 'sample',
        'imagePath': 'C:/definitely/not/here/sample_face_avatar.png',
        'createdAt': DateTime(2026, 1, 2).toIso8601String(),
        'overallScore': 9.0,
        'summary': 'Outstanding facial harmony and strong jaw definition',
        'recommendations': <String>[],
      },
    ];

    SharedPreferences.setMockInitialValues({
      'trainlibre_look_photo_entries': jsonEncode(entries),
    });

    final service = LookPhotoService.instance;
    await service.init();

    final ids = service.allEntries.map((e) => e.id).toList();
    expect(ids, contains('missing-file'));
    expect(ids, isNot(contains('sample')));
  });
}
