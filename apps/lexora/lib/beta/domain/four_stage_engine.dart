import 'dart:math' as math;

import '../models/learning_models.dart';
import 'answer_evaluator.dart';
import 'review_scheduler.dart';

/// Four-stage mastery progression for new words in a focused learning group.
enum LearningStage {
  recognition, // 1. 看词选义（四选一）
  listening, // 2. 听音辨义（四选一）
  context, // 3. 语境填空（缺例句时自动降级为看义选词）
  spelling, // 4. 拼写输出
}

extension LearningStageX on LearningStage {
  int get stepNumber => index + 1;

  String get labelZh => switch (this) {
    LearningStage.recognition => '看词选义',
    LearningStage.listening => '听音辨义',
    LearningStage.context => '语境填空',
    LearningStage.spelling => '拼写输出',
  };

  ReviewMode get toReviewMode => switch (this) {
    LearningStage.recognition => ReviewMode.wordToMeaning,
    LearningStage.listening => ReviewMode.wordToMeaning,
    LearningStage.context => ReviewMode.cloze,
    LearningStage.spelling => ReviewMode.spelling,
  };

  LearningStage? get next => switch (this) {
    LearningStage.recognition => LearningStage.listening,
    LearningStage.listening => LearningStage.context,
    LearningStage.context => LearningStage.spelling,
    LearningStage.spelling => null,
  };
}

class ChoiceOption {
  const ChoiceOption({
    required this.id,
    required this.label,
    required this.isCorrect,
    this.partOfSpeech,
  });

  final String id;
  final String label;
  final bool isCorrect;
  final String? partOfSpeech;
}

class SpellingDiffChar {
  const SpellingDiffChar({required this.char, required this.correct});

  final String char;
  final bool correct;
}

/// A single active card inside a 10-word interleaved four-stage group.
class FourStageCard {
  const FourStageCard({
    required this.cardId,
    required this.wordId,
    required this.stage,
    required this.isReviewWord,
    required this.mistakesOnWord,
    required this.usedHintOnWord,
  });

  final String cardId;
  final String wordId;
  final LearningStage stage;
  final bool isReviewWord;
  final int mistakesOnWord;
  final bool usedHintOnWord;

  FourStageCard copyWith({
    String? cardId,
    LearningStage? stage,
    int? mistakesOnWord,
    bool? usedHintOnWord,
  }) => FourStageCard(
    cardId: cardId ?? this.cardId,
    wordId: wordId,
    stage: stage ?? this.stage,
    isReviewWord: isReviewWord,
    mistakesOnWord: mistakesOnWord ?? this.mistakesOnWord,
    usedHintOnWord: usedHintOnWord ?? this.usedHintOnWord,
  );
}

class FourStageGroupSummary {
  const FourStageGroupSummary({
    required this.totalWords,
    required this.graduatedWords,
    required this.markedKnownWords,
    required this.totalAttempts,
    required this.correctAttempts,
    required this.elapsed,
  });

  final int totalWords;
  final int graduatedWords;
  final int markedKnownWords;
  final int totalAttempts;
  final int correctAttempts;
  final Duration elapsed;

  double get accuracy =>
      totalAttempts == 0 ? 1.0 : correctAttempts / totalAttempts;
}

/// Stateful in-memory session engine for a 10-word interleaved 4-stage group.
class FourStageGroupSession {
  FourStageGroupSession({
    required this.focus,
    required List<FourStageCard> initialQueue,
    required this.totalWords,
    DateTime? startedAt,
  }) : _queue = List<FourStageCard>.of(initialQueue),
       startedAt = startedAt ?? DateTime.now();

  final SessionFocus focus;
  final List<FourStageCard> _queue;
  final int totalWords;
  final DateTime startedAt;

  int _totalAttempts = 0;
  int _correctAttempts = 0;
  int _graduatedWords = 0;
  int _markedKnownWords = 0;
  int _sequence = 0;
  final Set<String> _completedWordIds = {};

  bool get isCompleted => _queue.isEmpty;
  FourStageCard? get currentCard => _queue.isEmpty ? null : _queue.first;
  int get remainingCards => _queue.length;
  int get completedWordCount => _completedWordIds.length;
  int get totalAttempts => _totalAttempts;
  int get correctAttempts => _correctAttempts;

  /// Overall group progress from 0.0 to 1.0 accounting for stages remaining.
  double get progress {
    if (totalWords == 0) return 1.0;
    if (_queue.isEmpty) return 1.0;
    var remainingWeight = 0.0;
    for (final card in _queue) {
      remainingWeight += card.isReviewWord
          ? 1.0
          : (4 - card.stage.index) / 4.0;
    }
    return (1.0 - (remainingWeight / totalWords)).clamp(0.0, 0.98);
  }

  FourStageGroupSummary buildSummary([DateTime? now]) => FourStageGroupSummary(
    totalWords: totalWords,
    graduatedWords: _graduatedWords,
    markedKnownWords: _markedKnownWords,
    totalAttempts: _totalAttempts,
    correctAttempts: _correctAttempts,
    elapsed: (now ?? DateTime.now()).difference(startedAt),
  );

  /// Records the outcome for the current card.
  /// Returns `true` if the word just graduated from the group and should be
  /// persisted to the FSRS review schedule.
  bool recordOutcome({
    required bool correct,
    bool usedHint = false,
  }) {
    if (_queue.isEmpty) return false;
    final card = _queue.removeAt(0);
    _totalAttempts += 1;
    if (correct) _correctAttempts += 1;

    final mistakes = card.mistakesOnWord + (correct ? 0 : 1);
    final hinted = card.usedHintOnWord || usedHint;

    if (!correct) {
      // Re-insert 2-3 cards later at the same stage for spaced reinforcement.
      final retryCard = card.copyWith(
        cardId: '${card.wordId}-retry-${++_sequence}',
        mistakesOnWord: mistakes,
        usedHintOnWord: hinted,
      );
      final insertAt = math.min(2, _queue.length);
      _queue.insert(insertAt, retryCard);
      return false;
    }

    if (card.isReviewWord) {
      _graduatedWords += 1;
      _completedWordIds.add(card.wordId);
      return true;
    }

    final nextStage = card.stage.next;
    if (nextStage == null) {
      // Completed Stage 4 (spelling): word graduates!
      _graduatedWords += 1;
      _completedWordIds.add(card.wordId);
      return true;
    }

    // Interleave next stage 3-5 cards later so the learner retrieves after delay.
    final nextCard = card.copyWith(
      cardId: '${card.wordId}-${nextStage.name}-${++_sequence}',
      stage: nextStage,
      mistakesOnWord: mistakes,
      usedHintOnWord: hinted,
    );
    final insertAt = math.min(4, _queue.length);
    _queue.insert(insertAt, nextCard);
    return false;
  }

  /// Immediately marks the current word as already known ("标熟") and removes
  /// it from the group.
  void markKnown(String wordId) {
    _queue.removeWhere((card) => card.wordId == wordId);
    if (_completedWordIds.add(wordId)) {
      _markedKnownWords += 1;
    }
  }
}

/// Chooses the single best precision stage for a due review word based on its
/// current stability interval (FSRS-inspired).
LearningStage chooseReviewStage(LearningWord word, ReviewState state) {
  final hasCloze = word.meanings.any(
    (m) => m.examples.any((e) => e.clozeSentence?.contains('______') == true),
  );
  if (state.intervalMinutes >= 5 * 24 * 60) {
    return LearningStage.spelling;
  }
  if (state.intervalMinutes >= 24 * 60 && hasCloze) {
    return LearningStage.context;
  }
  return LearningStage.listening;
}

/// Builds a 10-word focused four-stage group from the learner's vocabulary.
FourStageGroupSession buildFourStageGroup({
  required List<LearningWord> words,
  required Map<String, ReviewState> reviewStates,
  required BetaSettings settings,
  required DateTime now,
  SessionFocus focus = SessionFocus.mixed,
  Set<String>? restrictToWordIds,
  int groupSize = 10,
}) {
  final readyWords = words.where((word) {
    if (!word.isStudyReady) return false;
    if (restrictToWordIds != null && !restrictToWordIds.contains(word.id)) {
      return false;
    }
    return _sourceEnabled(word, settings);
  }).toList();

  final due = <LearningWord>[];
  final fresh = <LearningWord>[];
  for (final word in readyWords) {
    final state = reviewStates[word.id];
    if (state == null) continue;
    if (state.status == LearningStatus.newWord) {
      if (focus != SessionFocus.reviews) fresh.add(word);
    } else if (!state.dueAt.isAfter(now)) {
      if (focus != SessionFocus.newWords) due.add(word);
    }
  }

  due.sort((a, b) {
    final left = reviewStates[a.id]!;
    final right = reviewStates[b.id]!;
    return left.dueAt.compareTo(right.dueAt);
  });
  fresh.sort((a, b) => a.createdAt.compareTo(b.createdAt));

  final cards = <FourStageCard>[];
  var seq = 0;
  for (final word in due.take(groupSize)) {
    final state = reviewStates[word.id]!;
    cards.add(
      FourStageCard(
        cardId: '${word.id}-rev-${++seq}',
        wordId: word.id,
        stage: chooseReviewStage(word, state),
        isReviewWord: true,
        mistakesOnWord: 0,
        usedHintOnWord: false,
      ),
    );
  }
  final remainingSlots = math.max(0, groupSize - cards.length);
  final newCap = math.min(remainingSlots, settings.dailyNewWordLimit);
  for (final word in fresh.take(newCap)) {
    cards.add(
      FourStageCard(
        cardId: '${word.id}-new-${++seq}',
        wordId: word.id,
        stage: LearningStage.recognition,
        isReviewWord: false,
        mistakesOnWord: 0,
        usedHintOnWord: false,
      ),
    );
  }

  return FourStageGroupSession(
    focus: focus,
    initialQueue: cards,
    totalWords: cards.length,
    startedAt: now,
  );
}

bool _sourceEnabled(LearningWord word, BetaSettings settings) {
  final enabled = settings.enabledLearningSources.toSet();
  if (enabled.contains('all')) return true;
  if (enabled.contains('manual') &&
      (word.sources.isEmpty ||
          word.sources.any((s) => s.title == 'Lexora 词典'))) {
    return true;
  }
  if (enabled.contains('generated') &&
      word.sources.any((s) => s.title.contains('词汇书生成记录'))) {
    return true;
  }
  if (enabled.contains('historySelected') &&
      settings.selectedHistoryWordIds.contains(word.id)) {
    return true;
  }
  for (final source in word.sources) {
    if (source.title.startsWith('预设词库:') &&
        enabled.contains('preset:${source.title.substring('预设词库:'.length)}')) {
      return true;
    }
  }
  return false;
}

const _fallbackZhDistractors = <String>[
  '临时调整；适应变化',
  '持续的；坚持不懈的',
  '显著的；引人注目的',
  '仔细评估；权衡利弊',
  '简明扼要地表达',
  '潜在的；尚未显现的',
];

const _fallbackEnDistractors = <String>[
  'resilient',
  'pragmatic',
  'coherent',
  'ambiguous',
  'substantial',
  'inevitable',
];

/// Builds 4 multiple-choice options (1 correct + 3 smart distractors).
/// When [chooseEnglish] is true, options are English words (fallback for
/// Stage 3 when no example sentence exists); otherwise Chinese meanings.
List<ChoiceOption> buildSmartChoices({
  required LearningWord target,
  required List<LearningWord> pool,
  required int seed,
  bool chooseEnglish = false,
}) {
  final targetPos = target.meanings.firstOrNull?.partOfSpeech.trim() ?? '';
  final targetLabel = chooseEnglish
      ? target.text
      : _compactMeaning(target);

  final samePos = <LearningWord>[];
  final others = <LearningWord>[];
  for (final candidate in pool) {
    if (candidate.id == target.id || !candidate.isStudyReady) continue;
    final label = chooseEnglish ? candidate.text : _compactMeaning(candidate);
    if (label.isEmpty || label == targetLabel) continue;
    final pos = candidate.meanings.firstOrNull?.partOfSpeech.trim() ?? '';
    if (targetPos.isNotEmpty && pos == targetPos) {
      samePos.add(candidate);
    } else {
      others.add(candidate);
    }
  }

  final rng = math.Random(seed);
  samePos.shuffle(rng);
  others.shuffle(rng);

  final distractors = <ChoiceOption>[];
  final seenLabels = <String>{targetLabel};
  for (final candidate in [...samePos, ...others]) {
    if (distractors.length >= 3) break;
    final label = chooseEnglish ? candidate.text : _compactMeaning(candidate);
    if (seenLabels.add(label)) {
      distractors.add(
        ChoiceOption(
          id: candidate.id,
          label: label,
          isCorrect: false,
          partOfSpeech: chooseEnglish
              ? null
              : candidate.meanings.firstOrNull?.partOfSpeech,
        ),
      );
    }
  }

  final fallbacks = chooseEnglish
      ? _fallbackEnDistractors
      : _fallbackZhDistractors;
  for (var i = 0; i < fallbacks.length && distractors.length < 3; i++) {
    final label = fallbacks[(seed + i) % fallbacks.length];
    if (seenLabels.add(label)) {
      distractors.add(
        ChoiceOption(id: 'fallback-$i', label: label, isCorrect: false),
      );
    }
  }

  final options = [
    ChoiceOption(
      id: target.id,
      label: targetLabel,
      isCorrect: true,
      partOfSpeech: chooseEnglish
          ? null
          : target.meanings.firstOrNull?.partOfSpeech,
    ),
    ...distractors,
  ]..shuffle(rng);
  return options;
}

String _compactMeaning(LearningWord word) {
  final first = word.meanings.firstOrNull;
  if (first == null) return '';
  final zh = first.definitionZh.trim();
  if (zh.isNotEmpty) return zh;
  return first.definitionEn?.trim() ?? '';
}

/// Character-level diff for spelling output feedback.
List<SpellingDiffChar> computeSpellingDiff(String expected, String actual) {
  final target = normalizeAnswer(expected);
  final input = normalizeAnswer(actual);
  final result = <SpellingDiffChar>[];
  for (var i = 0; i < target.length; i++) {
    final expectedChar = target[i];
    final matched = i < input.length && input[i] == expectedChar;
    result.add(SpellingDiffChar(char: expectedChar, correct: matched));
  }
  return result;
}

/// Two-step progressive spelling hint without spoiling the entire word.
String progressiveSpellingHint(String word, int level) {
  final clean = word.trim();
  if (clean.length <= 2) return clean;
  if (level <= 1) {
    final buffer = StringBuffer();
    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      if (ch == ' ' || ch == '-' || i == 0 || i == clean.length - 1) {
        buffer.write(ch);
      } else {
        buffer.write('_');
      }
      if (i < clean.length - 1) buffer.write(' ');
    }
    return buffer.toString();
  }
  final buffer = StringBuffer();
  for (var i = 0; i < clean.length; i++) {
    final ch = clean[i];
    if (ch == ' ' || ch == '-' || i == 0 || i == clean.length - 1 || i.isEven) {
      buffer.write(ch);
    } else {
      buffer.write('_');
    }
    if (i < clean.length - 1) buffer.write(' ');
  }
  return buffer.toString();
}

/// FSRS-inspired adaptive memory stability scheduler that stays 100% compatible
/// with existing [ReviewState] serialization.
ReviewState scheduleFsrsReview({
  required ReviewState state,
  required int mistakesInGroup,
  required bool usedHint,
  required ReviewMode reviewMode,
  required DateTime reviewedAt,
  bool markMastered = false,
}) {
  if (markMastered) {
    const thirtyDays = 30 * 24 * 60;
    return ReviewState(
      wordId: state.wordId,
      status: LearningStatus.mastered,
      dueAt: reviewedAt.add(const Duration(minutes: thirtyDays)),
      lastReviewedAt: reviewedAt,
      intervalMinutes: thirtyDays,
      consecutiveGoodCount: math.max(3, state.consecutiveGoodCount + 1),
      totalReviews: state.totalReviews + 1,
      againCount: state.againCount,
      hardCount: state.hardCount,
      goodCount: state.goodCount + 1,
      lapseCount: state.lapseCount,
      lastRating: ReviewRating.good,
      lastReviewMode: reviewMode,
      createdAt: state.createdAt,
      updatedAt: reviewedAt,
    );
  }

  // Derive FSRS-inspired rating & stability multiplier from group performance.
  final rating = mistakesInGroup >= 2
      ? ReviewRating.again
      : (mistakesInGroup == 1 || usedHint)
      ? ReviewRating.hard
      : ReviewRating.good;

  final base = scheduleNextReview(
    state: state,
    rating: rating,
    reviewMode: reviewMode,
    reviewedAt: reviewedAt,
  );

  // Adaptive stability boost when a word has zero lapses and high accuracy.
  if (rating == ReviewRating.good &&
      state.status != LearningStatus.newWord &&
      state.lapseCount == 0 &&
      state.intervalMinutes >= oneDay) {
    final boosted = (state.intervalMinutes * 2.75).round().clamp(
      threeDays,
      maxInterval,
    );
    return ReviewState(
      wordId: base.wordId,
      status: base.consecutiveGoodCount >= 3 && boosted >= masteredInterval
          ? LearningStatus.mastered
          : base.status,
      dueAt: reviewedAt.add(Duration(minutes: boosted)),
      lastReviewedAt: base.lastReviewedAt,
      intervalMinutes: boosted,
      consecutiveGoodCount: base.consecutiveGoodCount,
      totalReviews: base.totalReviews,
      againCount: base.againCount,
      hardCount: base.hardCount,
      goodCount: base.goodCount,
      lapseCount: base.lapseCount,
      lastRating: base.lastRating,
      lastReviewMode: base.lastReviewMode,
      createdAt: base.createdAt,
      updatedAt: base.updatedAt,
    );
  }
  return base;
}
