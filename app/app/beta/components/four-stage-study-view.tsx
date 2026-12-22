"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { FiArrowLeft, FiAward, FiCheck, FiCheckCircle, FiEye, FiPlay, FiStar, FiVolume2, FiVolumeX } from "react-icons/fi";
import { evaluateAnswer } from "../domain/answers";
import {
  applyFourStageOutcome,
  buildSmartChoices,
  computeSpellingDiff,
  groupProgress,
  LEARNING_STAGES,
  markFourStageKnown,
  progressiveSpellingHint,
  STAGE_LABELS,
  stageToReviewMode,
  type ChoiceOption,
  type FourStageGroupState,
} from "../domain/four-stage";
import { playWord } from "../services/speech";
import { useBetaStore } from "../store";
import styles from "../beta.module.css";

export function FourStageStudyView({
  initialGroup,
  title,
  onExit,
  onNextGroup,
}: {
  initialGroup: FourStageGroupState;
  title: string;
  onExit(): void;
  onNextGroup(): void;
}) {
  const { state, libraryWords, commitFourStageWord, toggleImportant, updateSettings } = useBetaStore();
  const [group, setGroup] = useState<FourStageGroupState>(initialGroup);
  const [selectedOptionId, setSelectedOptionId] = useState<string | null>(null);
  const [lastCorrect, setLastCorrect] = useState<boolean | null>(null);
  const [showDetails, setShowDetails] = useState(false);
  const [typed, setTyped] = useState("");
  const [hintLevel, setHintLevel] = useState(0);
  const [autoPronounce, setAutoPronounce] = useState(true);
  const timerRef = useRef<number | null>(null);
  const lastSpokenCardIdRef = useRef<string | null>(null);

  const card = group.queue[0] ?? null;
  const word = useMemo(
    () => (card ? libraryWords.find((w) => w.id === card.wordId) ?? null : null),
    [card, libraryWords],
  );
  const cloze = useMemo(
    () => word?.meanings.flatMap((m) => m.examples).find((e) => e.clozeSentence?.includes("______")) ?? null,
    [word],
  );
  const needsChoices = Boolean(
    card &&
      (card.stage === "recognition" ||
        card.stage === "listening" ||
        (card.stage === "context" && !cloze)),
  );
  const choices = useMemo<ChoiceOption[]>(() => {
    if (!card || !word || !needsChoices) return [];
    let hash = 0;
    for (let i = 0; i < card.cardId.length; i++) hash = (hash * 31 + card.cardId.charCodeAt(i)) | 0;
    return buildSmartChoices({
      target: word,
      pool: libraryWords,
      seed: Math.abs(hash) + 1,
      chooseEnglish: card.stage === "context" && !cloze,
    });
  }, [card, word, needsChoices, libraryWords, cloze]);

  const resetCardUi = useCallback(() => {
    if (timerRef.current) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
    setSelectedOptionId(null);
    setLastCorrect(null);
    setShowDetails(false);
    setTyped("");
    setHintLevel(0);
  }, []);

  useEffect(() => {
    if (!card || !word || !autoPronounce) return;
    if (lastSpokenCardIdRef.current === card.cardId) return;
    if (card.stage === "recognition" || card.stage === "listening" || card.stage === "spelling") {
      lastSpokenCardIdRef.current = card.cardId;
      void playWord(word, state.settings).catch(() => {});
    }
  }, [card?.cardId, word?.text, autoPronounce, card, word, state.settings]);

  useEffect(() => () => {
    if (timerRef.current) window.clearTimeout(timerRef.current);
  }, []);

  const advance = useCallback((correct: boolean) => {
    if (!card) return;
    const { next, graduatedCard } = applyFourStageOutcome(group, correct, hintLevel > 0);
    if (graduatedCard) {
      commitFourStageWord({
        wordId: graduatedCard.wordId,
        mistakesInGroup: graduatedCard.mistakesOnWord,
        usedHint: graduatedCard.usedHintOnWord,
        reviewMode: stageToReviewMode(graduatedCard.stage),
      });
    }
    setGroup(next);
    resetCardUi();
  }, [card, group, hintLevel, commitFourStageWord, resetCardUi]);

  const handleMarkKnown = useCallback(() => {
    if (!card) return;
    commitFourStageWord({
      wordId: card.wordId,
      mistakesInGroup: 0,
      usedHint: false,
      reviewMode: stageToReviewMode(card.stage),
      markMastered: true,
    });
    setGroup((prev) => markFourStageKnown(prev, card.wordId));
    resetCardUi();
  }, [card, commitFourStageWord, resetCardUi]);

  const pickOption = useCallback((option: ChoiceOption) => {
    if (lastCorrect !== null || !word) return;
    setSelectedOptionId(option.id);
    setLastCorrect(option.isCorrect);
    setShowDetails(!option.isCorrect);
    if (autoPronounce) {
      void playWord(word, state.settings).catch(() => {});
    }
    if (option.isCorrect) {
      timerRef.current = window.setTimeout(() => advance(true), 620);
    }
  }, [lastCorrect, word, autoPronounce, advance, state.settings]);

  const submitTyped = useCallback(() => {
    if (lastCorrect !== null || !word || !typed.trim()) return;
    const result = evaluateAnswer(typed, [word.text, word.normalizedText], hintLevel > 0);
    setLastCorrect(result.correct);
    setShowDetails(!result.correct);
    if (autoPronounce) {
      void playWord(word, state.settings).catch(() => {});
    }
    if (result.correct) {
      timerRef.current = window.setTimeout(() => advance(true), 650);
    }
  }, [lastCorrect, word, typed, hintLevel, autoPronounce, advance, state.settings]);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      const target = event.target as HTMLElement | null;
      const inInput = target?.tagName === "INPUT" || target?.tagName === "TEXTAREA";
      if (inInput) return;
      if (needsChoices && ["1", "2", "3", "4"].includes(event.key)) {
        const option = choices[Number(event.key) - 1];
        if (option) pickOption(option);
      } else if (event.key === " ") {
        event.preventDefault();
        if (lastCorrect !== null) advance(lastCorrect);
        else if (word) void playWord(word, state.settings).catch(() => {});
      } else if (event.key.toLowerCase() === "k") {
        handleMarkKnown();
      } else if (event.key.toLowerCase() === "s" && word) {
        toggleImportant(word.id);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [needsChoices, choices, pickOption, lastCorrect, advance, word, handleMarkKnown, toggleImportant, state.settings]);

  if (!card || !word) {
    const accuracy = group.totalAttempts === 0 ? 100 : Math.round((group.correctAttempts / group.totalAttempts) * 100);
    const elapsedSec = Math.max(1, Math.round((Date.now() - group.startedAt) / 1000));
    return (
      <div className={styles.page}>
        <section className={styles.heroCard} style={{ textAlign: "center", padding: "2.4rem" }}>
          <FiAward size={44} color="#16b89a" style={{ margin: "0 auto" }} />
          <h2 style={{ margin: "0.4rem 0 0", fontSize: "1.8rem" }}>{title} · 本组已通关！</h2>
          <p style={{ color: "var(--muted)", margin: 0 }}>所有词条已通过四阶段记忆强化并写入 FSRS 自适应复习计划。</p>
          <div className={styles.heroNumbers}>
            <div className={styles.metric}><span>本组通关词</span><b>{group.totalWords}</b></div>
            <div className={styles.metric}><span>正确率</span><b>{accuracy}%</b></div>
            <div className={styles.metric}><span>标熟跳过</span><b>{group.markedKnownWords}</b></div>
            <div className={styles.metric}><span>用时</span><b>{elapsedSec}s</b></div>
          </div>
          <div style={{ display: "flex", gap: "0.75rem", justifyContent: "center", flexWrap: "wrap" }}>
            <button className={styles.primaryButton} onClick={onNextGroup}><FiPlay /> 继续下一组 (10 词)</button>
            <button className={styles.secondaryButton} onClick={onExit}>返回学习首页</button>
          </div>
        </section>
      </div>
    );
  }

  const pct = Math.round(groupProgress(group) * 100);
  const spellingDiff = lastCorrect === false && !needsChoices ? computeSpellingDiff(word.text, typed) : null;

  return (
    <div className={styles.page} style={{ maxWidth: "48rem" }}>
      <div style={{ display: "flex", alignItems: "center", gap: "0.75rem", marginBottom: "0.75rem" }}>
        <button className={styles.secondaryButton} onClick={onExit}><FiArrowLeft /> 返回</button>
        <strong style={{ flex: 1 }}>{title} · 已通关 {group.completedWordIds.length} / {group.totalWords} 词</strong>
        <button
          className={styles.secondaryButton}
          onClick={() => {
            const nextAccent = state.settings.preferredAccent === "uk" ? "us" : "uk";
            updateSettings({ preferredAccent: nextAccent });
            void playWord(word, { ...state.settings, preferredAccent: nextAccent }, nextAccent).catch(() => {});
          }}
          title="切换美式/英式真人发音"
        >
          {state.settings.preferredAccent === "uk" ? "UK 真人" : "US 真人"}
        </button>
        <button className={styles.secondaryButton} onClick={() => setAutoPronounce((v) => !v)} title={autoPronounce ? "关闭自动发音" : "开启自动发音"}>
          {autoPronounce ? <FiVolume2 /> : <FiVolumeX />}
        </button>
        <button className={styles.secondaryButton} onClick={() => toggleImportant(word.id)} title="标记重点 (S)">
          <FiStar color={word.isImportant ? "#d97706" : undefined} />
        </button>
      </div>
      <div style={{ height: 6, borderRadius: 999, background: "rgba(36,68,200,.12)", overflow: "hidden", marginBottom: "1.1rem" }}>
        <div style={{ width: `${pct}%`, height: "100%", background: "linear-gradient(90deg, #2444c8, #16b89a)", transition: "width 240ms ease" }} />
      </div>

      <section className={styles.heroCard} style={{ gap: "1.25rem" }}>
        <div style={{ display: "flex", flexWrap: "wrap", gap: "0.45rem" }}>
          {card.isReviewWord ? (
            <span className={styles.betaPill}>到期复习 · {STAGE_LABELS[card.stage]}</span>
          ) : (
            LEARNING_STAGES.map((stage, i) => {
              const currentIdx = LEARNING_STAGES.indexOf(card.stage);
              const done = i < currentIdx;
              const active = i === currentIdx;
              return (
                <span
                  key={stage}
                  className={styles.modePill}
                  style={{
                    opacity: active || done ? 1 : 0.55,
                    color: done ? "#128f78" : active ? "#2444c8" : undefined,
                    background: done ? "rgba(22,184,154,.14)" : active ? "rgba(36,68,200,.14)" : "rgba(15,23,42,.05)",
                  }}
                >
                  {done ? <FiCheck /> : `${i + 1}`} {STAGE_LABELS[stage]}
                </span>
              );
            })
          )}
        </div>

        <div style={{ textAlign: "center", padding: "0.6rem 0" }}>
          {card.stage === "recognition" && (
            <>
              <h2 style={{ fontSize: "clamp(2rem, 5vw, 2.8rem)", margin: "0 0 0.4rem", letterSpacing: "-0.04em" }}>{word.text}</h2>
              <p style={{ color: "var(--muted)", margin: "0 0 0.9rem" }}>{[word.phoneticUS && `US ${word.phoneticUS}`, word.phoneticUK && `UK ${word.phoneticUK}`].filter(Boolean).join(" · ")}</p>
              <button className={styles.secondaryButton} onClick={() => void playWord(word, state.settings).catch(() => {})}><FiVolume2 /> 朗读发音</button>
            </>
          )}
          {card.stage === "listening" && (
            <>
              <button className={styles.primaryButton} style={{ borderRadius: 999, padding: "1.1rem 1.4rem" }} onClick={() => void playWord(word, state.settings).catch(() => {})}><FiVolume2 size={24} /> 点击重播发音</button>
              <p style={{ color: "var(--muted)", marginTop: "0.8rem" }}>听发音，选出正确的中文释义</p>
            </>
          )}
          {card.stage === "context" && (
            cloze ? (
              <>
                <h2 style={{ fontSize: "1.45rem", lineHeight: 1.5, margin: "0 0 0.6rem" }}>{cloze.clozeSentence}</h2>
                {cloze.translation && <p style={{ color: "var(--muted)", margin: 0 }}>{cloze.translation}</p>}
              </>
            ) : (
              <>
                <span className={styles.betaPill}>看义选词（无例句自动切换）</span>
                <h2 style={{ fontSize: "1.6rem", margin: "0.75rem 0 0" }}>{word.meanings[0]?.definitionZh}</h2>
              </>
            )
          )}
          {card.stage === "spelling" && (
            <>
              <h2 style={{ fontSize: "1.65rem", margin: "0 0 0.4rem" }}>{word.meanings[0]?.partOfSpeech} {word.meanings[0]?.definitionZh}</h2>
              <p style={{ color: "var(--muted)", margin: "0 0 0.8rem" }}>{[word.phoneticUS && `US ${word.phoneticUS}`, word.phoneticUK && `UK ${word.phoneticUK}`].filter(Boolean).join(" · ")}</p>
              <button className={styles.secondaryButton} onClick={() => void playWord(word, state.settings).catch(() => {})}><FiVolume2 /> 听音辅助拼写</button>
            </>
          )}
        </div>

        {needsChoices ? (
          <div style={{ display: "grid", gap: "0.6rem" }}>
            {choices.map((option, idx) => {
              const answered = lastCorrect !== null;
              const picked = selectedOptionId === option.id;
              const border = answered && option.isCorrect
                ? "1.5px solid #16b89a"
                : answered && picked && !option.isCorrect
                  ? "1.5px solid #dc2626"
                  : "1px solid var(--line)";
              const bg = answered && option.isCorrect
                ? "rgba(22,184,154,.14)"
                : answered && picked && !option.isCorrect
                  ? "rgba(220,38,38,.11)"
                  : "rgba(255,255,255,.78)";
              return (
                <button
                  key={option.id}
                  disabled={answered}
                  onClick={() => pickOption(option)}
                  style={{
                    display: "flex",
                    alignItems: "center",
                    gap: "0.75rem",
                    padding: "0.9rem 1rem",
                    borderRadius: "1rem",
                    border,
                    background: bg,
                    textAlign: "left",
                    font: "inherit",
                    fontWeight: 650,
                    cursor: answered ? "default" : "pointer",
                  }}
                >
                  <span style={{ width: 26, height: 26, borderRadius: 8, display: "grid", placeItems: "center", background: "rgba(36,68,200,.11)", color: "#2444c8", fontSize: 12, fontWeight: 800 }}>{idx + 1}</span>
                  <span style={{ flex: 1 }}>{option.partOfSpeech ? `${option.partOfSpeech} ${option.label}` : option.label}</span>
                </button>
              );
            })}
          </div>
        ) : (
          <form onSubmit={(e) => { e.preventDefault(); submitTyped(); }} style={{ display: "grid", gap: "0.75rem" }}>
            {hintLevel > 0 && (
              <div style={{ textAlign: "center", fontSize: "1.35rem", fontWeight: 800, letterSpacing: "0.22em", color: "#2444c8" }}>
                {progressiveSpellingHint(word.text, hintLevel)}
              </div>
            )}
            <input
              value={typed}
              disabled={lastCorrect !== null}
              onChange={(e) => setTyped(e.target.value)}
              placeholder={card.stage === "context" ? "输入填入空白处的英文单词" : "输入完整英文拼写，按回车提交"}
              style={{ padding: "0.95rem 1.1rem", borderRadius: "1rem", border: "1px solid var(--line)", background: "#fff", fontSize: "1.05rem" }}
            />
            {lastCorrect === null && (
              <div style={{ display: "flex", justifyContent: "space-between", gap: "0.6rem" }}>
                <button type="button" className={styles.secondaryButton} disabled={hintLevel >= 2} onClick={() => setHintLevel((v) => v + 1)}>
                  {hintLevel === 0 ? "首尾字母提示" : "显示更多字母"}
                </button>
                <button type="submit" className={styles.primaryButton}><FiCheck /> 检查拼写</button>
              </div>
            )}
          </form>
        )}

        {lastCorrect !== null ? (
          <div style={{ padding: "1rem", borderRadius: "1rem", background: lastCorrect ? "rgba(22,184,154,.12)" : "rgba(220,38,38,.10)", border: `1px solid ${lastCorrect ? "rgba(22,184,154,.35)" : "rgba(220,38,38,.3)"}` }}>
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: "0.5rem" }}>
              <strong style={{ color: lastCorrect ? "#128f78" : "#dc2626" }}>
                {lastCorrect ? "回答正确！已推进至下一记忆阶段" : `再记一次 · 正确答案：${word.text}`}
              </strong>
              <button className={styles.secondaryButton} onClick={() => { if (timerRef.current) window.clearTimeout(timerRef.current); setShowDetails((v) => !v); }}>
                {showDetails ? "收起详解" : "看详解"}
              </button>
            </div>
            {spellingDiff && (
              <div style={{ marginTop: "0.6rem", fontSize: "1.35rem", fontWeight: 800, letterSpacing: "0.08em" }}>
                {spellingDiff.map((item, idx) => (
                  <span key={idx} style={{ color: item.correct ? "#16b89a" : "#dc2626" }}>{item.char}</span>
                ))}
              </div>
            )}
            {showDetails && (
              <div style={{ marginTop: "0.75rem", paddingTop: "0.75rem", borderTop: "1px solid var(--line)", display: "grid", gap: "0.45rem" }}>
                {word.meanings.slice(0, 2).map((m) => (
                  <div key={m.id}>
                    <strong>{m.partOfSpeech} {m.definitionZh}</strong>
                    {m.examples[0] && <p style={{ margin: "0.25rem 0 0", color: "var(--muted)", fontSize: "0.88rem" }}>{m.examples[0].sentence} {m.examples[0].translation}</p>}
                  </div>
                ))}
              </div>
            )}
            <button className={styles.primaryButton} style={{ width: "100%", marginTop: "0.85rem" }} onClick={() => advance(lastCorrect)}>
              {lastCorrect ? "下一张" : "继续（稍后重测）"}
            </button>
          </div>
        ) : (
          <div style={{ display: "flex", justifyContent: "space-between", gap: "0.6rem", flexWrap: "wrap" }}>
            <button className={styles.secondaryButton} onClick={() => { setLastCorrect(false); setShowDetails(true); if (autoPronounce) void playWord(word, state.settings).catch(() => {}); }}>
              <FiEye /> 不太确定 · 看答案
            </button>
            <button className={styles.secondaryButton} onClick={handleMarkKnown}>
              <FiCheckCircle /> 已熟知 · 标熟跳过 (K)
            </button>
          </div>
        )}
      </section>
    </div>
  );
}
