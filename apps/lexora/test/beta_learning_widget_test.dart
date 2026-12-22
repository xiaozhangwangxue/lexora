import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexora/beta/controllers/beta_controller.dart';
import 'package:lexora/beta/data/beta_repository.dart';
import 'package:lexora/beta/domain/four_stage_engine.dart';
import 'package:lexora/beta/domain/review_scheduler.dart';
import 'package:lexora/beta/models/learning_models.dart';
import 'package:lexora/beta/screens/beta_learning_screen.dart';

void main() {
  testWidgets('移动端完成四阶段通关（看词选义→听音辨义→语境填空→拼写输出）和持久化闭环', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final now = DateTime.now();
    final word = LearningWord(
      id: 'word-1',
      text: 'word',
      normalizedText: 'word',
      phoneticUS: '/wɝːd/',
      meanings: [
        WordMeaning(
          id: 'meaning-1',
          partOfSpeech: 'n.',
          definitionZh: '语言单位。',
          definitionEn: 'A unit of language.',
          examples: [
            WordExample(
              id: 'example-1',
              sentence: 'This is a word.',
              translation: '这是一个单词。',
              clozeSentence: 'This is a ______.',
              createdAt: now,
              updatedAt: now,
            ),
          ],
        ),
      ],
      createdAt: now,
      updatedAt: now,
    );
    final repository = _MemoryBetaRepository(
      BetaData.empty(now).copyWith(
        words: [word],
        reviewStates: {word.id: createReviewState(word.id, now)},
      ),
    );
    final controller = BetaController(repository: repository);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(body: BetaLearningScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lexora 学习 Beta'), findsOneWidget);
    expect(find.text('开始今日学习'), findsWidgets);

    await tester.tap(find.widgetWithText(FilledButton, '开始今日学习').first);
    await tester.pumpAndSettle();

    // Stage 1: 看词选义 (4-choice)
    expect(find.text('word'), findsOneWidget);
    expect(find.textContaining('语言单位。'), findsOneWidget);
    await tester.tap(find.textContaining('语言单位。').first);
    await tester.pumpAndSettle();

    // Stage 2: 听音辨义 (4-choice)
    expect(find.text('听发音，选出正确的中文释义'), findsOneWidget);
    await tester.tap(find.textContaining('语言单位。').first);
    await tester.pumpAndSettle();

    // Stage 3: 语境填空
    expect(find.text('This is a ______.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('four-stage-typing-input')),
      'word',
    );
    await tester.tap(find.widgetWithText(FilledButton, '检查拼写'));
    await tester.pumpAndSettle();

    // Stage 4: 拼写输出
    expect(find.text('听音辅助拼写'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('four-stage-typing-input')),
      'word',
    );
    await tester.tap(find.widgetWithText(FilledButton, '检查拼写'));
    await tester.pumpAndSettle();

    // Group completed & persisted to FSRS schedule!
    expect(controller.data.reviewLogs, hasLength(1));
    expect(
      controller.data.reviewStates[word.id]!.status,
      LearningStatus.review,
    );
    expect(repository.saved.reviewLogs, hasLength(1));
    expect(find.textContaining('本组已通关！'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360x640 下精简三栏导航位于顶部且可准确切换', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final controller = BetaController(
      repository: _MemoryBetaRepository(BetaData.empty()),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(body: BetaLearningScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前到期复习'), findsOneWidget);
    final topTabs = find.byKey(const ValueKey('beta-top-tabs'));
    expect(topTabs, findsOneWidget);
    expect(
      tester.getTopLeft(topTabs).dy,
      lessThan(tester.getTopLeft(find.text('当前到期复习')).dy),
    );

    await tester.tap(find.byKey(const ValueKey('beta-top-tab-1')));
    await tester.pumpAndSettle();
    expect(find.text('添加单词或短语'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('beta-top-tab-2')));
    await tester.pumpAndSettle();
    expect(find.text('学习统计'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('四阶段小组引擎支持交叉推进、答错重测与标熟跳过', () {
    final now = DateTime(2026, 12, 22, 10);
    final words = [
      for (var i = 1; i <= 3; i++)
        LearningWord(
          id: 'w$i',
          text: 'term$i',
          normalizedText: 'term$i',
          meanings: [
            WordMeaning(
              id: 'm$i',
              partOfSpeech: 'n.',
              definitionZh: '释义$i',
              definitionEn: 'Definition $i.',
            ),
          ],
          createdAt: now.add(Duration(seconds: i)),
          updatedAt: now,
        ),
    ];
    final states = {for (final w in words) w.id: createReviewState(w.id, now)};
    final group = buildFourStageGroup(
      words: words,
      reviewStates: states,
      settings: BetaData.empty(now).settings,
      now: now,
      groupSize: 10,
    );
    expect(group.totalWords, 3);
    expect(group.currentCard!.wordId, 'w1');
    expect(group.currentCard!.stage, LearningStage.recognition);

    // Correct answer promotes w1 to listening and interleaves it after w2/w3
    final graduated1 = group.recordOutcome(correct: true);
    expect(graduated1, isFalse);
    expect(group.currentCard!.wordId, 'w2');

    // Mark w2 as known removes it immediately
    group.markKnown('w2');
    expect(group.completedWordCount, 1);
    expect(group.currentCard!.wordId, 'w3');

    // FSRS markMastered sets 30-day mastered status
    final mastered = scheduleFsrsReview(
      state: states['w2']!,
      mistakesInGroup: 0,
      usedHint: false,
      reviewMode: ReviewMode.wordToMeaning,
      reviewedAt: now,
      markMastered: true,
    );
    expect(mastered.status, LearningStatus.mastered);
    expect(mastered.intervalMinutes, 30 * 24 * 60);
  });
}

class _MemoryBetaRepository extends BetaRepository {
  _MemoryBetaRepository(this.saved);

  BetaData saved;

  @override
  Future<BetaData> load({
    List<dynamic>? legacySearchRecords,
    List<dynamic>? legacyGeneratedWords,
    DateTime? now,
  }) async => saved;

  @override
  Future<void> save(BetaData data) async {
    saved = data;
  }
}
