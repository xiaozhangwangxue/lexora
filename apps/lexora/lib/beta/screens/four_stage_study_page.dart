import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/lexora_glass.dart';
import '../controllers/beta_controller.dart';
import '../domain/answer_evaluator.dart';
import '../domain/four_stage_engine.dart';
import '../models/learning_models.dart';
import '../services/beta_speech_service.dart';
import '../widgets/beta_ui.dart';

class FourStageStudyPage extends StatefulWidget {
  const FourStageStudyPage({
    super.key,
    required this.controller,
    required this.session,
    required this.title,
    required this.onExit,
    required this.onStartNextGroup,
  });

  final BetaController controller;
  final FourStageGroupSession session;
  final String title;
  final VoidCallback onExit;
  final VoidCallback onStartNextGroup;

  @override
  State<FourStageStudyPage> createState() => _FourStageStudyPageState();
}

class _FourStageStudyPageState extends State<FourStageStudyPage> {
  final _textController = TextEditingController();
  final _inputFocus = FocusNode();
  String? _activeCardId;
  List<ChoiceOption> _choices = const [];
  String? _selectedOptionId;
  bool? _lastCorrect;
  bool _showDetails = false;
  int _hintLevel = 0;
  List<SpellingDiffChar>? _spellingDiff;
  bool _autoPronounce = true;
  final bool _autoAdvance = true;
  bool _speaking = false;
  Timer? _advanceTimer;

  @override
  void dispose() {
    _advanceTimer?.cancel();
    _textController.dispose();
    _inputFocus.dispose();
    unawaited(BetaSpeechService.instance.stop());
    super.dispose();
  }

  void _syncCard(FourStageCard card, LearningWord word) {
    if (_activeCardId == card.cardId) return;
    _advanceTimer?.cancel();
    _activeCardId = card.cardId;
    _selectedOptionId = null;
    _lastCorrect = null;
    _showDetails = false;
    _hintLevel = 0;
    _spellingDiff = null;
    _textController.clear();

    final hasCloze = _clozeExample(word) != null;
    final needsChoices =
        card.stage == LearningStage.recognition ||
        card.stage == LearningStage.listening ||
        (card.stage == LearningStage.context && !hasCloze);
    _choices = needsChoices
        ? buildSmartChoices(
            target: word,
            pool: widget.controller.data.words,
            seed: card.cardId.hashCode,
            chooseEnglish: card.stage == LearningStage.context && !hasCloze,
          )
        : const [];

    if (_autoPronounce &&
        !LexoraPalette.isWidgetTest &&
        (card.stage == LearningStage.recognition ||
            card.stage == LearningStage.listening ||
            card.stage == LearningStage.spelling)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_speak(word.text, word: word));
      });
    }
    if (!LexoraPalette.isWidgetTest) {
      final accent = widget.controller.data.settings.preferredAccent;
      final preferredUrl = accent == PreferredAccent.uk
          ? word.audioUK
          : word.audioUS;
      unawaited(
        BetaSpeechService.instance.prefetch(
          word.text,
          accent: accent,
          preferredAudioUrl: preferredUrl,
        ),
      );
    }
  }

  WordExample? _clozeExample(LearningWord word) {
    for (final m in word.meanings) {
      for (final e in m.examples) {
        if (e.clozeSentence?.contains('______') == true) return e;
      }
    }
    return null;
  }

  Future<void> _speak(String text, {LearningWord? word}) async {
    if (_speaking || LexoraPalette.isWidgetTest) return;
    setState(() => _speaking = true);
    try {
      final settings = widget.controller.data.settings;
      final preferredUrl = word == null
          ? null
          : (settings.preferredAccent == PreferredAccent.uk
                ? word.audioUK
                : word.audioUS);
      await BetaSpeechService.instance.speak(
        text,
        accent: settings.preferredAccent,
        rate: settings.speechRate,
        preferredAudioUrl: preferredUrl,
      );
    } catch (_) {
      // Ignore TTS unavailability in headless or offline devices.
    } finally {
      if (mounted) setState(() => _speaking = false);
    }
  }

  Future<void> _toggleAccent(LearningWord word) async {
    final current = widget.controller.data.settings;
    final next = current.preferredAccent == PreferredAccent.uk
        ? PreferredAccent.us
        : PreferredAccent.uk;
    await widget.controller.updateSettings(
      current.copyWith(preferredAccent: next),
    );
    if (mounted) unawaited(_speak(word.text, word: word));
  }

  void _pickChoice(ChoiceOption option, FourStageCard card, LearningWord word) {
    if (_lastCorrect != null) return;
    final correct = option.isCorrect;
    setState(() {
      _selectedOptionId = option.id;
      _lastCorrect = correct;
      _showDetails = !correct;
    });
    if (_autoPronounce && !LexoraPalette.isWidgetTest) {
      unawaited(_speak(word.text, word: word));
    }
    if (correct && _autoAdvance && !LexoraPalette.isWidgetTest) {
      _advanceTimer = Timer(const Duration(milliseconds: 620), () {
        if (mounted && _lastCorrect == true) {
          unawaited(_commitAndNext(card, correct: true));
        }
      });
    } else if (correct && LexoraPalette.isWidgetTest) {
      unawaited(_commitAndNext(card, correct: true));
    }
  }

  void _submitTyped(FourStageCard card, LearningWord word) {
    if (_lastCorrect != null) return;
    final input = _textController.text.trim();
    if (input.isEmpty) return;
    final eval = evaluateAnswer(
      input: input,
      expected: word.text,
      acceptedAnswers: [word.normalizedText],
      usedHint: _hintLevel > 0,
    );
    final diff = computeSpellingDiff(word.text, input);
    setState(() {
      _lastCorrect = eval.correct;
      _spellingDiff = diff;
      _showDetails = !eval.correct;
    });
    if (_autoPronounce && !LexoraPalette.isWidgetTest) {
      unawaited(_speak(word.text, word: word));
    }
    if (eval.correct && _autoAdvance && !LexoraPalette.isWidgetTest) {
      _advanceTimer = Timer(const Duration(milliseconds: 650), () {
        if (mounted && _lastCorrect == true) {
          unawaited(_commitAndNext(card, correct: true));
        }
      });
    } else if (eval.correct && LexoraPalette.isWidgetTest) {
      unawaited(_commitAndNext(card, correct: true));
    }
  }

  Future<void> _commitAndNext(
    FourStageCard card, {
    required bool correct,
  }) async {
    _advanceTimer?.cancel();
    final graduated = widget.session.recordOutcome(
      correct: correct,
      usedHint: _hintLevel > 0,
    );
    if (graduated) {
      await widget.controller.commitFourStageWord(
        wordId: card.wordId,
        mistakesInGroup: card.mistakesOnWord + (correct ? 0 : 1),
        usedHint: card.usedHintOnWord || _hintLevel > 0,
        reviewMode: card.stage.toReviewMode,
      );
    }
    if (mounted) {
      setState(() {
        _activeCardId = null;
        _selectedOptionId = null;
        _lastCorrect = null;
        _showDetails = false;
        _hintLevel = 0;
        _spellingDiff = null;
      });
    }
  }

  Future<void> _markKnown(FourStageCard card) async {
    _advanceTimer?.cancel();
    widget.session.markKnown(card.wordId);
    await widget.controller.commitFourStageWord(
      wordId: card.wordId,
      mistakesInGroup: 0,
      usedHint: false,
      reviewMode: card.stage.toReviewMode,
      markMastered: true,
    );
    if (mounted) {
      setState(() {
        _activeCardId = null;
        _selectedOptionId = null;
        _lastCorrect = null;
        _showDetails = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session.isCompleted) {
      return _GroupSummaryView(
        title: widget.title,
        summary: session.buildSummary(),
        onNextGroup: widget.onStartNextGroup,
        onExit: widget.onExit,
      );
    }
    final card = session.currentCard!;
    final word = widget.controller.wordForId(card.wordId);
    if (word == null) {
      session.markKnown(card.wordId);
      return const Center(child: CircularProgressIndicator());
    }
    _syncCard(card, word);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cloze = _clozeExample(word);
    final isChoiceStage = _choices.isNotEmpty;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1): () {
          if (!_inputFocus.hasFocus && isChoiceStage && _choices.isNotEmpty) {
            _pickChoice(_choices[0], card, word);
          }
        },
        const SingleActivator(LogicalKeyboardKey.digit2): () {
          if (!_inputFocus.hasFocus && isChoiceStage && _choices.length > 1) {
            _pickChoice(_choices[1], card, word);
          }
        },
        const SingleActivator(LogicalKeyboardKey.digit3): () {
          if (!_inputFocus.hasFocus && isChoiceStage && _choices.length > 2) {
            _pickChoice(_choices[2], card, word);
          }
        },
        const SingleActivator(LogicalKeyboardKey.digit4): () {
          if (!_inputFocus.hasFocus && isChoiceStage && _choices.length > 3) {
            _pickChoice(_choices[3], card, word);
          }
        },
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (!_inputFocus.hasFocus) {
            if (_lastCorrect != null) {
              unawaited(_commitAndNext(card, correct: _lastCorrect!));
            } else {
              unawaited(_speak(word.text));
            }
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyK): () {
          if (!_inputFocus.hasFocus) unawaited(_markKnown(card));
        },
        const SingleActivator(LogicalKeyboardKey.keyS): () {
          if (!_inputFocus.hasFocus) {
            unawaited(widget.controller.toggleImportant(word.id));
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Column(
                  children: [
                    _TopFocusBar(
                      title: widget.title,
                      completedWords: session.completedWordCount,
                      totalWords: session.totalWords,
                      progress: session.progress,
                      isImportant: word.isImportant,
                      autoPronounce: _autoPronounce,
                      accent: widget.controller.data.settings.preferredAccent,
                      onExit: widget.onExit,
                      onToggleImportant: () =>
                          widget.controller.toggleImportant(word.id),
                      onToggleAutoPronounce: () =>
                          setState(() => _autoPronounce = !_autoPronounce),
                      onToggleAccent: () => _toggleAccent(word),
                      onMarkKnown: () => _markKnown(card),
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: SingleChildScrollView(
                        child: LexoraGlassSurface(
                          elevated: true,
                          borderBeam: true,
                          padding: const EdgeInsets.all(24),
                          borderRadius: BorderRadius.circular(24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _StageStepper(
                                current: card.stage,
                                isReviewWord: card.isReviewWord,
                              ),
                              const SizedBox(height: 22),
                              _buildPromptHeader(
                                context,
                                card: card,
                                word: word,
                                cloze: cloze,
                              ),
                              const SizedBox(height: 24),
                              if (isChoiceStage)
                                _buildChoices(context, card, word)
                              else
                                _buildTypingInput(context, card, word),
                              if (_lastCorrect != null) ...[
                                const SizedBox(height: 18),
                                _FeedbackBanner(
                                  correct: _lastCorrect!,
                                  word: word,
                                  spellingDiff: _spellingDiff,
                                  showDetails: _showDetails,
                                  onToggleDetails: () {
                                    _advanceTimer?.cancel();
                                    setState(
                                      () => _showDetails = !_showDetails,
                                    );
                                  },
                                  onContinue: () => _commitAndNext(
                                    card,
                                    correct: _lastCorrect!,
                                  ),
                                ),
                              ],
                              if (_lastCorrect == null) ...[
                                const SizedBox(height: 18),
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    TextButton.icon(
                                      onPressed: () {
                                        setState(() {
                                          _lastCorrect = false;
                                          _showDetails = true;
                                        });
                                        if (_autoPronounce) {
                                          unawaited(_speak(word.text));
                                        }
                                      },
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('不太确定 · 看答案'),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _markKnown(card),
                                      icon: Icon(
                                        Icons.check_circle_outline_rounded,
                                        size: 18,
                                        color: scheme.secondary,
                                      ),
                                      label: const Text('已熟知 · 标熟跳过'),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPromptHeader(
    BuildContext context, {
    required FourStageCard card,
    required LearningWord word,
    required WordExample? cloze,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final firstMeaning = word.meanings.firstOrNull;
    final phonetic = [
      if (word.phoneticUS?.isNotEmpty == true) 'US ${word.phoneticUS}',
      if (word.phoneticUK?.isNotEmpty == true) 'UK ${word.phoneticUK}',
    ].join('  ·  ');

    switch (card.stage) {
      case LearningStage.recognition:
        return Column(
          children: [
            Text(
              word.text,
              textAlign: TextAlign.center,
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -1.1,
              ),
            ),
            if (phonetic.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                phonetic,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _speaking ? null : () => _speak(word.text),
              icon: Icon(
                _speaking ? Icons.graphic_eq_rounded : Icons.volume_up_rounded,
                size: 18,
              ),
              label: Text(_speaking ? '正在朗读…' : '朗读发音'),
            ),
          ],
        );

      case LearningStage.listening:
        return Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: _speaking ? null : () => _speak(word.text),
              child: Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      scheme.primary.withValues(alpha: .18),
                      scheme.secondary.withValues(alpha: .16),
                    ],
                  ),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: .32),
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  _speaking
                      ? Icons.graphic_eq_rounded
                      : Icons.volume_up_rounded,
                  size: 36,
                  color: scheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '听发音，选出正确的中文释义',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (phonetic.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                phonetic,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        );

      case LearningStage.context:
        if (cloze != null) {
          return Column(
            children: [
              Text(
                cloze.clozeSentence ?? cloze.sentence,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                ),
              ),
              if (cloze.translation?.isNotEmpty == true) ...[
                const SizedBox(height: 10),
                Text(
                  cloze.translation!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );
        }
        // Graceful fallback when no example exists: choose English from Chinese.
        return Column(
          children: [
            LexoraBadgePill(
              label: '看义选词（无例句自动切换）',
              icon: Icons.translate_rounded,
              highlighted: true,
            ),
            const SizedBox(height: 14),
            Text(
              firstMeaning?.definitionZh ?? word.text,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        );

      case LearningStage.spelling:
        return Column(
          children: [
            if (firstMeaning?.partOfSpeech.isNotEmpty == true)
              LexoraBadgePill(
                label: firstMeaning!.partOfSpeech,
                highlighted: true,
              ),
            const SizedBox(height: 10),
            Text(
              firstMeaning?.definitionZh ?? '',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (phonetic.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                phonetic,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _speaking ? null : () => _speak(word.text),
              icon: Icon(
                _speaking ? Icons.graphic_eq_rounded : Icons.volume_up_rounded,
                size: 18,
              ),
              label: const Text('听音辅助拼写'),
            ),
          ],
        );
    }
  }

  Widget _buildChoices(
    BuildContext context,
    FourStageCard card,
    LearningWord word,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final answered = _lastCorrect != null;
    return Column(
      children: [
        for (var i = 0; i < _choices.length; i++) ...[
          Builder(
            builder: (context) {
              final option = _choices[i];
              final isSelected = _selectedOptionId == option.id;
              Color? borderColor;
              Color? bgColor;
              if (answered) {
                if (option.isCorrect) {
                  borderColor = const Color(0xFF16B89A);
                  bgColor = const Color(0xFF16B89A).withValues(alpha: .14);
                } else if (isSelected && !option.isCorrect) {
                  borderColor = scheme.error;
                  bgColor = scheme.error.withValues(alpha: .12);
                }
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  key: ValueKey('choice-option-$i'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: answered ? null : () => _pickChoice(option, card, word),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color:
                          bgColor ??
                          scheme.surfaceContainerLow.withValues(alpha: .72),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color:
                            borderColor ??
                            scheme.outlineVariant.withValues(alpha: .75),
                        width: borderColor != null ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: .11),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            option.partOfSpeech?.isNotEmpty == true
                                ? '${option.partOfSpeech}  ${option.label}'
                                : option.label,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (answered && option.isCorrect)
                          const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF16B89A),
                          )
                        else if (answered && isSelected && !option.isCorrect)
                          Icon(Icons.cancel_rounded, color: scheme.error),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildTypingInput(
    BuildContext context,
    FourStageCard card,
    LearningWord word,
  ) {
    final answered = _lastCorrect != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hintLevel > 0) ...[
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                progressiveSpellingHint(word.text, _hintLevel),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  letterSpacing: 3,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        ],
        TextField(
          key: const ValueKey('four-stage-typing-input'),
          controller: _textController,
          focusNode: _inputFocus,
          enabled: !answered,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitTyped(card, word),
          decoration: InputDecoration(
            hintText: card.stage == LearningStage.context
                ? '输入填入空白处的英文单词'
                : '输入完整英文拼写，按回车提交',
            suffixIcon: IconButton(
              tooltip: '提交答案',
              onPressed: answered ? null : () => _submitTyped(card, word),
              icon: const Icon(Icons.keyboard_return_rounded),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (!answered)
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _hintLevel >= 2
                    ? null
                    : () => setState(() => _hintLevel += 1),
                icon: const Icon(Icons.lightbulb_outline_rounded, size: 18),
                label: Text(_hintLevel == 0 ? '首尾字母提示' : '显示更多字母'),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _submitTyped(card, word),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('检查拼写'),
              ),
            ],
          ),
      ],
    );
  }
}

class _TopFocusBar extends StatelessWidget {
  const _TopFocusBar({
    required this.title,
    required this.completedWords,
    required this.totalWords,
    required this.progress,
    required this.isImportant,
    required this.autoPronounce,
    required this.accent,
    required this.onExit,
    required this.onToggleImportant,
    required this.onToggleAutoPronounce,
    required this.onToggleAccent,
    required this.onMarkKnown,
  });

  final String title;
  final int completedWords;
  final int totalWords;
  final double progress;
  final bool isImportant;
  final bool autoPronounce;
  final PreferredAccent accent;
  final VoidCallback onExit;
  final VoidCallback onToggleImportant;
  final VoidCallback onToggleAutoPronounce;
  final VoidCallback onToggleAccent;
  final VoidCallback onMarkKnown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '返回学习首页',
              onPressed: onExit,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '$title · 已通关 $completedWords / $totalWords 词',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onToggleAccent,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(
                accent == PreferredAccent.uk ? 'UK 真人' : 'US 真人',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: autoPronounce ? '关闭自动发音' : '开启自动发音',
              onPressed: onToggleAutoPronounce,
              icon: Icon(
                autoPronounce
                    ? Icons.volume_up_rounded
                    : Icons.volume_off_rounded,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: isImportant ? '取消重点' : '标记重点 (S)',
              onPressed: onToggleImportant,
              icon: Icon(
                isImportant ? Icons.star_rounded : Icons.star_outline_rounded,
                color: isImportant ? Colors.amber.shade700 : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            minHeight: 6,
            value: progress,
            backgroundColor: scheme.outlineVariant.withValues(alpha: .35),
          ),
        ),
      ],
    );
  }
}

class _StageStepper extends StatelessWidget {
  const _StageStepper({required this.current, required this.isReviewWord});

  final LearningStage current;
  final bool isReviewWord;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (isReviewWord) {
      return Row(
        children: [
          LexoraBadgePill(
            label: '到期复习 · ${current.labelZh}',
            icon: Icons.replay_rounded,
            highlighted: true,
          ),
        ],
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final stage in LearningStage.values)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: stage == current
                  ? scheme.primary.withValues(alpha: .15)
                  : stage.index < current.index
                  ? const Color(0xFF16B89A).withValues(alpha: .14)
                  : scheme.surfaceContainerHighest.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: stage == current
                    ? scheme.primary.withValues(alpha: .38)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stage.index < current.index)
                  const Icon(
                    Icons.check_rounded,
                    size: 13,
                    color: Color(0xFF16B89A),
                  )
                else
                  Text(
                    '${stage.stepNumber}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: stage == current
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(width: 5),
                Text(
                  stage.labelZh,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: stage == current
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: stage == current
                        ? scheme.primary
                        : stage.index < current.index
                        ? const Color(0xFF16B89A)
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
    required this.correct,
    required this.word,
    required this.spellingDiff,
    required this.showDetails,
    required this.onToggleDetails,
    required this.onContinue,
  });

  final bool correct;
  final LearningWord word;
  final List<SpellingDiffChar>? spellingDiff;
  final bool showDetails;
  final VoidCallback onToggleDetails;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = correct ? const Color(0xFF16B89A) : scheme.error;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: .32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                correct ? Icons.check_circle_rounded : Icons.info_rounded,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  correct
                      ? '回答正确！已推进至下一记忆阶段'
                      : '再记一次 · 正确答案：${word.text}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: accent),
                ),
              ),
              TextButton(
                onPressed: onToggleDetails,
                child: Text(showDetails ? '收起详解' : '看详解'),
              ),
            ],
          ),
          if (!correct && spellingDiff != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 3,
              children: [
                for (final item in spellingDiff!)
                  Text(
                    item.char,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: item.correct
                          ? const Color(0xFF16B89A)
                          : scheme.error,
                    ),
                  ),
              ],
            ),
          ],
          if (showDetails) ...[
            const Divider(height: 20),
            for (final meaning in word.meanings.take(2))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${meaning.partOfSpeech} ${meaning.definitionZh}'.trim(),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (meaning.examples.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        meaning.examples.first.sentence,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (meaning.examples.first.translation?.isNotEmpty ==
                          true)
                        Text(
                          meaning.examples.first.translation!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ],
                ),
              ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: onContinue,
              child: Text(correct ? '下一张' : '继续（稍后重测）'),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupSummaryView extends StatelessWidget {
  const _GroupSummaryView({
    required this.title,
    required this.summary,
    required this.onNextGroup,
    required this.onExit,
  });

  final String title;
  final FourStageGroupSummary summary;
  final VoidCallback onNextGroup;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final pct = (summary.accuracy * 100).round();
    final mins = summary.elapsed.inMinutes;
    final secs = summary.elapsed.inSeconds % 60;
    final timeText = mins > 0 ? '$mins分$secs秒' : '$secs秒';
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: LexoraGlassSurface(
              elevated: true,
              borderBeam: true,
              padding: const EdgeInsets.all(28),
              borderRadius: BorderRadius.circular(26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.emoji_events_rounded,
                    size: 52,
                    color: Color(0xFF16B89A),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '$title · 本组已通关！',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '所有词条已通过四阶段记忆强化并写入 FSRS 复习计划。',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: BetaMetric(
                          label: '本组通关词',
                          value: '${summary.totalWords}',
                          icon: Icons.task_alt_rounded,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: BetaMetric(
                          label: '正确率',
                          value: '$pct%',
                          icon: Icons.track_changes_rounded,
                          accent: const Color(0xFF16B89A),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: BetaMetric(
                          label: '标熟跳过',
                          value: '${summary.markedKnownWords}',
                          icon: Icons.bolt_rounded,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: BetaMetric(
                          label: '本组用时',
                          value: timeText,
                          icon: Icons.timer_outlined,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: onNextGroup,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('继续下一组 (10 词)'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: onExit,
                      child: const Text('返回学习首页'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
