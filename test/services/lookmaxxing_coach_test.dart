// test/services/lookmaxxing_coach_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/services/ai/coach_context_builder.dart';
import 'package:train_libre/services/ai/lookmaxxing_ai.dart';

/// The coach is a deterministic, on-device guideline responder. These tests pin
/// the two properties that matter: it is reproducible without any provider, and
/// it never invents user data (goals, scores) that the context does not carry.
void main() {
  final service = LookMaxxingAIService.instance;

  test('is deterministic for the same query and context', () async {
    const context = CoachContext(name: 'Sam', weightKg: 80.0);

    final first = await service.consultCoach(query: 'How do I define my jawline?', context: context);
    final second = await service.consultCoach(query: 'How do I define my jawline?', context: context);

    expect(first, isNotEmpty);
    expect(first, second);
  });

  test('routes different topics to different guidance', () async {
    const context = CoachContext();

    final jaw = await service.consultCoach(query: 'jawline mewing', context: context);
    final skin = await service.consultCoach(query: 'skin texture collagen', context: context);

    expect(jaw, isNot(equals(skin)));
  });

  test('does not fabricate nutrition goals when none are set', () async {
    const context = CoachContext();

    final answer = await service.consultCoach(query: 'what macros should I eat?', context: context);

    expect(answer, contains('No nutrition targets'));
    // The old responder quoted 2400 kcal / 160 g protein for everyone.
    expect(answer, isNot(contains('2400')));
  });

  test('uses the goals that are actually set', () async {
    const context = CoachContext(calorieGoal: 2100, proteinGoalGrams: 150);

    final answer = await service.consultCoach(query: 'what macros should I eat?', context: context);

    expect(answer, contains('2100'));
    expect(answer, contains('150'));
  });
}
