import { normalizeAnswer } from "./answers";
import { isStudyReady, learningSourceEnabled } from "./queue";
import { createReviewState, scheduleNextReview } from "./scheduler";
import type { BetaSettings, ReviewMode, ReviewState, SessionFocus, Word } from "./types";

const oneDay = 24 * 60;
const threeDays = 3 * 24 * 60;
const masteredInterval = 21 * 24 * 60;
const maxInterval = 60 * 24 * 60;

export type LearningStage = "recognition" | "listening" | "context" | "spelling";

export const LEARNING_STAGES: readonly LearningStage[] = [
  "recognition",
  "listening",
  "context",
  "spelling",
] as const;

export const STAGE_LABELS: Record<LearningStage, string> = {
  recognition: "看词选义",
  listening: "听音辨义",
  context: "语境填空",
  spelling: "拼写输出",
};

export function stageToReviewMode(stage: LearningStage): ReviewMode {
  if (stage === "context") return "cloze";
  if (stage === "spelling") return "spelling";
  return "wordToMeaning";
}

export function nextStageOf(stage: LearningStage): LearningStage | null {
  if (stage === "recognition") return "listening";
  if (stage === "listening") return "context";
  if (stage === "context") return "spelling";
  return null;
}

export type FourStageCard = {
  cardId: string;
  wordId: string;
  stage: LearningStage;
  isReviewWord: boolean;
  mistakesOnWord: number;
  usedHintOnWord: boolean;
};

export type ChoiceOption = {
  id: string;
  label: string;
  isCorrect: boolean;
  partOfSpeech?: string;
};

export type SpellingDiffChar = {
  char: string;
  correct: boolean;
};

export type FourStageGroupState = {
  focus: SessionFocus;
  queue: FourStageCard[];
  totalWords: number;
  startedAt: number;
  totalAttempts: number;
  correctAttempts: number;
  graduatedWords: number;
  markedKnownWords: number;
  completedWordIds: string[];
  sequence: number;
};

export function chooseReviewStage(word: Word, review: ReviewState): LearningStage {
  const hasCloze = word.meanings.some((m) =>
    m.examples.some((e) => e.clozeSentence?.includes("______")),
  );
  if (review.intervalMinutes >= 5 * 24 * 60) return "spelling";
  if (review.intervalMinutes >= 24 * 60 && hasCloze) return "context";
  return "listening";
}

export function buildFourStageGroup(params: {
  words: Word[];
  reviewStates: Record<string, ReviewState>;
  settings: BetaSettings;
  now?: Date;
  focus?: SessionFocus;
  restrictToWordIds?: string[];
  groupSize?: number;
}): FourStageGroupState {
  const now = params.now ?? new Date();
  const focus = params.focus ?? "mixed";
  const groupSize = params.groupSize ?? 10;
  const restrict = params.restrictToWordIds ? new Set(params.restrictToWordIds) : null;

  const ready = params.words.filter((word) => {
    if (!isStudyReady(word)) return false;
    if (restrict && !restrict.has(word.id)) return false;
    return learningSourceEnabled(word, params.settings);
  });

  const due: Word[] = [];
  const fresh: Word[] = [];
  for (const word of ready) {
    const review = params.reviewStates[word.id] ?? createReviewState(word.id, word.createdAt);
    if (review.status === "new") {
      if (focus !== "review") fresh.push(word);
    } else if (new Date(review.dueAt) <= now) {
      if (focus !== "new") due.push(word);
    }
  }

  due.sort((a, b) => {
    const left = params.reviewStates[a.id]?.dueAt ?? a.createdAt;
    const right = params.reviewStates[b.id]?.dueAt ?? b.createdAt;
    return new Date(left).getTime() - new Date(right).getTime();
  });
  fresh.sort((a, b) => new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime());

  const queue: FourStageCard[] = [];
  let seq = 0;
  for (const word of due.slice(0, groupSize)) {
    const review = params.reviewStates[word.id] ?? createReviewState(word.id, word.createdAt);
    queue.push({
      cardId: `${word.id}-rev-${++seq}`,
      wordId: word.id,
      stage: chooseReviewStage(word, review),
      isReviewWord: true,
      mistakesOnWord: 0,
      usedHintOnWord: false,
    });
  }
  const remaining = Math.max(0, groupSize - queue.length);
  const newCap = Math.min(remaining, params.settings.dailyNewWordLimit);
  for (const word of fresh.slice(0, newCap)) {
    queue.push({
      cardId: `${word.id}-new-${++seq}`,
      wordId: word.id,
      stage: "recognition",
      isReviewWord: false,
      mistakesOnWord: 0,
      usedHintOnWord: false,
    });
  }

  return {
    focus,
    queue,
    totalWords: queue.length,
    startedAt: now.getTime(),
    totalAttempts: 0,
    correctAttempts: 0,
    graduatedWords: 0,
    markedKnownWords: 0,
    completedWordIds: [],
    sequence: seq,
  };
}

export function applyFourStageOutcome(
  group: FourStageGroupState,
  correct: boolean,
  usedHint = false,
): { next: FourStageGroupState; graduatedCard: FourStageCard | null } {
  if (!group.queue.length) return { next: group, graduatedCard: null };
  const [card, ...rest] = group.queue;
  const mistakes = card.mistakesOnWord + (correct ? 0 : 1);
  const hinted = card.usedHintOnWord || usedHint;
  const totalAttempts = group.totalAttempts + 1;
  const correctAttempts = group.correctAttempts + (correct ? 1 : 0);

  if (!correct) {
    const seq = group.sequence + 1;
    const retry: FourStageCard = {
      ...card,
      cardId: `${card.wordId}-retry-${seq}`,
      mistakesOnWord: mistakes,
      usedHintOnWord: hinted,
    };
    const nextQueue = [...rest];
    nextQueue.splice(Math.min(2, nextQueue.length), 0, retry);
    return {
      next: { ...group, queue: nextQueue, totalAttempts, correctAttempts, sequence: seq },
      graduatedCard: null,
    };
  }

  const nextStage = card.isReviewWord ? null : nextStageOf(card.stage);
  if (!nextStage) {
    const completedWordIds = group.completedWordIds.includes(card.wordId)
      ? group.completedWordIds
      : [...group.completedWordIds, card.wordId];
    return {
      next: {
        ...group,
        queue: rest,
        totalAttempts,
        correctAttempts,
        graduatedWords: group.graduatedWords + 1,
        completedWordIds,
      },
      graduatedCard: { ...card, mistakesOnWord: mistakes, usedHintOnWord: hinted },
    };
  }

  const seq = group.sequence + 1;
  const promoted: FourStageCard = {
    ...card,
    cardId: `${card.wordId}-${nextStage}-${seq}`,
    stage: nextStage,
    mistakesOnWord: mistakes,
    usedHintOnWord: hinted,
  };
  const nextQueue = [...rest];
  nextQueue.splice(Math.min(4, nextQueue.length), 0, promoted);
  return {
    next: { ...group, queue: nextQueue, totalAttempts, correctAttempts, sequence: seq },
    graduatedCard: null,
  };
}

export function markFourStageKnown(group: FourStageGroupState, wordId: string): FourStageGroupState {
  const queue = group.queue.filter((c) => c.wordId !== wordId);
  const already = group.completedWordIds.includes(wordId);
  return {
    ...group,
    queue,
    markedKnownWords: already ? group.markedKnownWords : group.markedKnownWords + 1,
    completedWordIds: already ? group.completedWordIds : [...group.completedWordIds, wordId],
  };
}

export function groupProgress(group: FourStageGroupState): number {
  if (group.totalWords === 0 || group.queue.length === 0) return 1;
  let remaining = 0;
  for (const card of group.queue) {
    const idx = LEARNING_STAGES.indexOf(card.stage);
    remaining += card.isReviewWord ? 1 : (4 - idx) / 4;
  }
  return Math.max(0, Math.min(0.98, 1 - remaining / group.totalWords));
}

const FALLBACK_ZH = [
  "临时调整；适应变化",
  "持续的；坚持不懈的",
  "显著的；引人注目的",
  "仔细评估；权衡利弊",
  "简明扼要地表达",
  "潜在的；尚未显现的",
];
const FALLBACK_EN = ["resilient", "pragmatic", "coherent", "ambiguous", "substantial", "inevitable"];

function seededShuffle<T>(items: T[], seed: number): T[] {
  const arr = [...items];
  let s = Math.abs(seed) || 1;
  for (let i = arr.length - 1; i > 0; i--) {
    s = (s * 1664525 + 1013904223) % 4294967296;
    const j = s % (i + 1);
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  return arr;
}

function compactMeaning(word: Word): string {
  const first = word.meanings[0];
  if (!first) return "";
  return first.definitionZh.trim() || first.definitionEn?.trim() || "";
}

export function buildSmartChoices(params: {
  target: Word;
  pool: Word[];
  seed: number;
  chooseEnglish?: boolean;
}): ChoiceOption[] {
  const { target, pool, seed, chooseEnglish = false } = params;
  const targetPos = target.meanings[0]?.partOfSpeech?.trim() ?? "";
  const targetLabel = chooseEnglish ? target.text : compactMeaning(target);

  const samePos: Word[] = [];
  const others: Word[] = [];
  for (const candidate of pool) {
    if (candidate.id === target.id || !isStudyReady(candidate)) continue;
    const label = chooseEnglish ? candidate.text : compactMeaning(candidate);
    if (!label || label === targetLabel) continue;
    const pos = candidate.meanings[0]?.partOfSpeech?.trim() ?? "";
    if (targetPos && pos === targetPos) samePos.push(candidate);
    else others.push(candidate);
  }

  const distractors: ChoiceOption[] = [];
  const seen = new Set<string>([targetLabel]);
  for (const candidate of [...seededShuffle(samePos, seed), ...seededShuffle(others, seed + 7)]) {
    if (distractors.length >= 3) break;
    const label = chooseEnglish ? candidate.text : compactMeaning(candidate);
    if (seen.has(label)) continue;
    seen.add(label);
    distractors.push({
      id: candidate.id,
      label,
      isCorrect: false,
      partOfSpeech: chooseEnglish ? undefined : candidate.meanings[0]?.partOfSpeech,
    });
  }

  const fallbacks = chooseEnglish ? FALLBACK_EN : FALLBACK_ZH;
  for (let i = 0; i < fallbacks.length && distractors.length < 3; i++) {
    const label = fallbacks[(Math.abs(seed) + i) % fallbacks.length];
    if (!seen.has(label)) {
      seen.add(label);
      distractors.push({ id: `fallback-${i}`, label, isCorrect: false });
    }
  }

  return seededShuffle(
    [
      {
        id: target.id,
        label: targetLabel,
        isCorrect: true,
        partOfSpeech: chooseEnglish ? undefined : target.meanings[0]?.partOfSpeech,
      },
      ...distractors,
    ],
    seed + 31,
  );
}

export function computeSpellingDiff(expected: string, actual: string): SpellingDiffChar[] {
  const target = normalizeAnswer(expected);
  const input = normalizeAnswer(actual);
  return [...target].map((ch, i) => ({
    char: ch,
    correct: i < input.length && input[i] === ch,
  }));
}

export function progressiveSpellingHint(word: string, level: number): string {
  const clean = word.trim();
  if (clean.length <= 2) return clean;
  return [...clean]
    .map((ch, i) => {
      if (ch === " " || ch === "-" || i === 0 || i === clean.length - 1) return ch;
      if (level >= 2 && i % 2 === 0) return ch;
      return "_";
    })
    .join(" ");
}

export function scheduleFsrsReview(params: {
  state: ReviewState;
  mistakesInGroup: number;
  usedHint: boolean;
  reviewMode: ReviewMode;
  reviewedAt: Date;
  markMastered?: boolean;
}): ReviewState {
  const { state, mistakesInGroup, usedHint, reviewMode, reviewedAt, markMastered = false } = params;
  if (markMastered) {
    const thirtyDays = 30 * 24 * 60;
    return {
      ...state,
      status: "mastered",
      dueAt: new Date(reviewedAt.getTime() + thirtyDays * 60_000).toISOString(),
      lastReviewedAt: reviewedAt.toISOString(),
      intervalMinutes: thirtyDays,
      consecutiveGoodCount: Math.max(3, state.consecutiveGoodCount + 1),
      totalReviews: state.totalReviews + 1,
      goodCount: state.goodCount + 1,
      lastRating: "good",
      lastReviewMode: reviewMode,
      updatedAt: reviewedAt.toISOString(),
    };
  }

  const rating = mistakesInGroup >= 2 ? "again" : mistakesInGroup === 1 || usedHint ? "hard" : "good";
  const base = scheduleNextReview({ state, rating, reviewMode, reviewedAt });
  if (rating === "good" && state.status !== "new" && state.lapseCount === 0 && state.intervalMinutes >= oneDay) {
    const boosted = Math.max(threeDays, Math.min(maxInterval, Math.round(state.intervalMinutes * 2.75)));
    return {
      ...base,
      intervalMinutes: boosted,
      dueAt: new Date(reviewedAt.getTime() + boosted * 60_000).toISOString(),
      status: base.consecutiveGoodCount >= 3 && boosted >= masteredInterval ? "mastered" : base.status,
    };
  }
  return base;
}
