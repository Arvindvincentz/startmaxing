import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/look_photo_service.dart';
import 'package:train_libre/features/looksmaxing/domain/models/look_photo_entry.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/psl_progress_hero_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('psl_hero_avatar_test_');
    LookPhotoService.instance.resetForTesting([]);
  });

  tearDown(() async {
    LookPhotoService.instance.resetForTesting([]);
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('PslProgressHeroCard displays scan_face placeholder icon when no recent scan exists', (tester) async {
    LookPhotoService.instance.resetForTesting([]);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PslProgressHeroCard(showChallenges: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No permanent profile image should be shown
    expect(find.byType(Image), findsNothing);
    // Face scan placeholder icon is rendered cleanly
    expect(find.byIcon(LucideIcons.scan_face), findsOneWidget);
  });

  testWidgets('PslProgressHeroCard displays scanned FileImage when recent scan exists', (tester) async {
    final dummyScan = File('${tempDir.path}/scanned_face.png')..writeAsBytesSync([1, 2, 3]);

    final entry = LookPhotoEntry(
      id: 'test_look_1',
      imagePath: dummyScan.path,
      createdAt: DateTime.now(),
      overallScore: 8.2,
      symmetryScore: 8.5,
      skinClarityScore: 8.0,
      summary: 'Biometric scan complete',
      recommendations: const ['Hydration'],
    );

    LookPhotoService.instance.resetForTesting([entry]);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PslProgressHeroCard(showChallenges: false),
        ),
      ),
    );
    await tester.pump();

    final imageFinder = find.byType(Image);
    expect(imageFinder, findsOneWidget);

    final imageWidget = tester.widget<Image>(imageFinder);
    expect(imageWidget.image, isA<FileImage>());
    expect((imageWidget.image as FileImage).file.path, equals(dummyScan.path));
  });
}
