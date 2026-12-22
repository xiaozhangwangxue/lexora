"use client";

import { ReactNode, useEffect, useRef, useState } from "react";

/* === Libraries.dev / Motion Primitives: GPU Scroll Progress Hairline === */
export function ScrollProgressBar() {
  const barRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const el = barRef.current;
    if (!el) return;
    let raf = 0;
    const update = () => {
      raf = 0;
      const max = document.documentElement.scrollHeight - window.innerHeight;
      const ratio = max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0;
      el.style.transform = `scaleX(${ratio})`;
    };
    const onScroll = () => {
      if (!raf) raf = window.requestAnimationFrame(update);
    };
    update();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll, { passive: true });
    return () => {
      if (raf) window.cancelAnimationFrame(raf);
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
    };
  }, []);

  return (
    <div className="scrollProgressTrack" aria-hidden="true">
      <div className="scrollProgressBar" ref={barRef} />
    </div>
  );
}

/* === React Bits: ShinyText Pill Badge === */
export function ShinyBadge({
  children,
  accent,
}: {
  children: ReactNode;
  accent?: string;
}) {
  return (
    <div className="shinyBadge">
      <span className="shinyDot" aria-hidden="true" />
      {accent && <b className="shinyAccent">{accent}</b>}
      <span className="shinyText">{children}</span>
    </div>
  );
}

/* === React Bits / Motion Primitives: CountUpMetric === */
export function CountUpMetric({
  target,
  suffix = "",
  label,
  sublabel,
}: {
  target: number;
  suffix?: string;
  label: string;
  sublabel: string;
}) {
  const [value, setValue] = useState(target);
  const ref = useRef<HTMLDivElement | null>(null);
  const animatedRef = useRef(false);

  useEffect(() => {
    const el = ref.current;
    if (!el || animatedRef.current) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const observer = new IntersectionObserver(
      (entries) => {
        if (!entries[0]?.isIntersecting || animatedRef.current) return;
        animatedRef.current = true;
        observer.disconnect();
        const duration = 950;
        const start = performance.now();
        const tick = (now: number) => {
          const progress = Math.min(1, (now - start) / duration);
          const eased = 1 - Math.pow(1 - progress, 3);
          setValue(Math.round(target * eased));
          if (progress < 1) requestAnimationFrame(tick);
        };
        setValue(0);
        requestAnimationFrame(tick);
      },
      { threshold: 0.25 },
    );
    observer.observe(el);
    return () => observer.disconnect();
  }, [target]);

  return (
    <div className="metricTile" ref={ref}>
      <strong>
        {value.toLocaleString("en-US")}
        <span>{suffix}</span>
      </strong>
      <b>{label}</b>
      <small>{sublabel}</small>
    </div>
  );
}

/* === Aceternity UI: SpotlightCard with pointer-following radial light & subtle 3D tilt === */
export function SpotlightCard({
  children,
  className = "",
  beam = false,
  ...rest
}: {
  children: ReactNode;
  className?: string;
  beam?: boolean;
} & React.HTMLAttributes<HTMLElement>) {
  const cardRef = useRef<HTMLElement | null>(null);

  function handlePointerMove(event: React.PointerEvent<HTMLElement>) {
    const el = cardRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    const x = event.clientX - rect.left;
    const y = event.clientY - rect.top;
    el.style.setProperty("--mx", `${x}px`);
    el.style.setProperty("--my", `${y}px`);
    const rx = ((y / rect.height) - 0.5) * -2.2;
    const ry = ((x / rect.width) - 0.5) * 2.2;
    el.style.setProperty("--rx", `${rx.toFixed(2)}deg`);
    el.style.setProperty("--ry", `${ry.toFixed(2)}deg`);
  }

  function handlePointerLeave() {
    const el = cardRef.current;
    if (!el) return;
    el.style.setProperty("--rx", "0deg");
    el.style.setProperty("--ry", "0deg");
  }

  return (
    <article
      ref={cardRef}
      onPointerMove={handlePointerMove}
      onPointerLeave={handlePointerLeave}
      className={`spotlightCard${beam ? " hasBeam" : ""} ${className}`.trim()}
      {...rest}
    >
      {children}
    </article>
  );
}

/* === Aceternity UI: Infinite Moving Vocabulary Marquee === */
type MarqueeWord = {
  word: string;
  ipa: string;
  level: string;
  pos: string;
  zh: string;
  en: string;
};

const marqueeWords: MarqueeWord[] = [
  {
    word: "serendipity",
    ipa: "/ˌserənˈdɪpəti/",
    level: "C1",
    pos: "n.",
    zh: "意外发现珍奇事物的机缘",
    en: "Finding valuable things not sought for",
  },
  {
    word: "lucid",
    ipa: "/ˈluːsɪd/",
    level: "B2",
    pos: "adj.",
    zh: "清晰易懂的；头脑清醒的",
    en: "Expressed clearly; easy to understand",
  },
  {
    word: "resilient",
    ipa: "/rɪˈzɪliənt/",
    level: "B2",
    pos: "adj.",
    zh: "有韧性的；能迅速恢复的",
    en: "Able to recover quickly from difficulty",
  },
  {
    word: "ephemeral",
    ipa: "/ɪˈfemərəl/",
    level: "C1",
    pos: "adj.",
    zh: "短暂的；朝生暮死的",
    en: "Lasting for a very short time",
  },
  {
    word: "eloquent",
    ipa: "/ˈeləkwənt/",
    level: "C1",
    pos: "adj.",
    zh: "雄辩的；有说服力的",
    en: "Fluent or persuasive in speaking or writing",
  },
  {
    word: "pragmatic",
    ipa: "/præɡˈmætɪk/",
    level: "C1",
    pos: "adj.",
    zh: "务实的；实用主义的",
    en: "Dealing with things sensibly and realistically",
  },
  {
    word: "catalyst",
    ipa: "/ˈkætəlɪst/",
    level: "B2",
    pos: "n.",
    zh: "催化剂；促成变化的因素",
    en: "A person or thing that precipitates an event",
  },
  {
    word: "ubiquitous",
    ipa: "/juːˈbɪkwɪtəs/",
    level: "C1",
    pos: "adj.",
    zh: "无处不在的；普遍存在的",
    en: "Present, appearing, or found everywhere",
  },
];

export function VocabularyMarquee({ zh }: { zh: boolean }) {
  const doubled = [...marqueeWords, ...marqueeWords];
  return (
    <section
      className="marqueeSection"
      aria-label={zh ? "词条卡片预览" : "Vocabulary card stream"}
    >
      <div className="marqueeTrack">
        {doubled.map((item, idx) => (
          <div className="marqueeCard" key={`${item.word}-${idx}`}>
            <div className="marqueeCardTop">
              <strong>{item.word}</strong>
              <span className="marqueeLevel">{item.level}</span>
            </div>
            <p className="marqueeIpa">
              {item.pos} · {item.ipa}
            </p>
            <p className="marqueeSense">{zh ? item.zh : item.en}</p>
          </div>
        ))}
      </div>
    </section>
  );
}

/* === Cult UI + Animate UI: Interactive 4-Stage Learning Preview === */
const demoStages = [
  {
    key: "meaning",
    num: "01",
    zh: "看词选义",
    en: "Recognition",
    descZh: "首轮建立词形与核心中文释义的直觉连接，答错自动进入巩固队列。",
    descEn: "Connect word form to core meaning first; misses automatically re-queue.",
  },
  {
    key: "listening",
    num: "02",
    zh: "听音辨义",
    en: "Listening",
    descZh: "真人美/英音播报，脱离拼写视觉提示，强化真实听力反应。",
    descEn: "Real US/UK studio voice without spelling cues to train real ear recognition.",
  },
  {
    key: "cloze",
    num: "03",
    zh: "语境填空",
    en: "Context Cloze",
    descZh: "把单词放回地道双语例句中，在真实上下文里完成语义回想。",
    descEn: "Place the word back into an authentic bilingual sentence for contextual recall.",
  },
  {
    key: "spelling",
    num: "04",
    zh: "拼写输出",
    en: "Active Recall",
    descZh: "逐字母红绿 Diff 校验 + 渐进提示，把短期记忆转化为长期主动输出。",
    descEn: "Letter-level diff + progressive hints turn passive recognition into active recall.",
  },
] as const;

export function playStudioAudio(word: string, accent: "us" | "uk" = "us") {
  if (typeof window === "undefined") return;
  const type = accent === "uk" ? 1 : 2;
  const url = `https://dict.youdao.com/dictvoice?audio=${encodeURIComponent(word)}&type=${type}`;
  try {
    const audio = new Audio(url);
    audio.play().catch(() => {
      if ("speechSynthesis" in window) {
        const u = new SpeechSynthesisUtterance(word);
        u.lang = accent === "uk" ? "en-GB" : "en-US";
        window.speechSynthesis.cancel();
        window.speechSynthesis.speak(u);
      }
    });
  } catch {
    if ("speechSynthesis" in window) {
      const u = new SpeechSynthesisUtterance(word);
      u.lang = accent === "uk" ? "en-GB" : "en-US";
      window.speechSynthesis.cancel();
      window.speechSynthesis.speak(u);
    }
  }
}

export function InteractiveFourStageDemo({ zh }: { zh: boolean }) {
  const [stageIdx, setStageIdx] = useState(0);
  const [accent, setAccent] = useState<"us" | "uk">("us");
  const [picked, setPicked] = useState<number | null>(null);
  const [typed, setTyped] = useState("");
  const current = demoStages[stageIdx];

  function selectStage(idx: number) {
    setStageIdx(idx);
    setPicked(null);
    setTyped("");
    if (idx === 1) playStudioAudio("resilient", accent);
  }

  return (
    <div className="stageDemoShell">
      <div className="stageDemoHeader">
        <div className="stagePills" role="tablist" aria-label={zh ? "四阶段学习演示" : "Four-stage learning demo"}>
          {demoStages.map((s, idx) => (
            <button
              key={s.key}
              role="tab"
              aria-selected={stageIdx === idx}
              className={stageIdx === idx ? "active" : undefined}
              onClick={() => selectStage(idx)}
            >
              <span>{s.num}</span>
              <b>{zh ? s.zh : s.en}</b>
            </button>
          ))}
        </div>
        <div className="accentToggle" role="group" aria-label="Accent">
          <button
            className={accent === "us" ? "active" : undefined}
            onClick={() => {
              setAccent("us");
              playStudioAudio("resilient", "us");
            }}
          >
            US
          </button>
          <button
            className={accent === "uk" ? "active" : undefined}
            onClick={() => {
              setAccent("uk");
              playStudioAudio("resilient", "uk");
            }}
          >
            UK
          </button>
        </div>
      </div>

      <div className="stageDemoBody" key={current.key}>
        <div className="stageDemoPrompt">
          <span className="stageTag">
            {zh ? `阶段 ${current.num} / 04 · ${current.zh}` : `Stage ${current.num} / 04 · ${current.en}`}
          </span>
          {stageIdx === 0 && (
            <>
              <div className="stageWordRow">
                <h4>resilient</h4>
                <button
                  type="button"
                  className="studioPlayBtn"
                  onClick={() => playStudioAudio("resilient", accent)}
                  aria-label={zh ? "播放真人发音" : "Play studio pronunciation"}
                >
                  🔊 {accent.toUpperCase()} /rɪˈzɪliənt/
                </button>
              </div>
              <div className="stageOptions">
                {(zh
                  ? ["有韧性的；能迅速恢复的", "短暂的；转瞬即逝的", "模糊不清的；晦涩的", "傲慢的；目中无人的"]
                  : ["Able to recover quickly", "Lasting a very short time", "Unclear or obscure", "Overly proud or arrogant"]
                ).map((opt, idx) => (
                  <button
                    key={opt}
                    type="button"
                    className={
                      picked === null
                        ? "stageOpt"
                        : idx === 0
                          ? "stageOpt isCorrect"
                          : picked === idx
                            ? "stageOpt isWrong"
                            : "stageOpt isMuted"
                    }
                    onClick={() => setPicked(idx)}
                  >
                    <span>{String.fromCharCode(65 + idx)}</span>
                    <b>{opt}</b>
                  </button>
                ))}
              </div>
            </>
          )}

          {stageIdx === 1 && (
            <>
              <div className="stageAudioCenter">
                <button
                  type="button"
                  className="stageBigWaveBtn"
                  onClick={() => playStudioAudio("resilient", accent)}
                >
                  <span className="miniWaves" aria-hidden="true">
                    <i /><i /><i /><i /><i />
                  </span>
                  <b>{zh ? `点击听 ${accent === "us" ? "美式" : "英式"} 真人发音` : `Play ${accent.toUpperCase()} studio audio`}</b>
                </button>
                <p>{zh ? "不看拼写，直接根据真人读音选出正确中文释义" : "Listen without seeing the word and pick the matching meaning"}</p>
              </div>
              <div className="stageOptions">
                {(zh
                  ? ["有韧性的；能迅速恢复的", "无处不在的；普遍的"]
                  : ["Able to recover quickly", "Found everywhere"]
                ).map((opt, idx) => (
                  <button
                    key={opt}
                    type="button"
                    className={
                      picked === null
                        ? "stageOpt"
                        : idx === 0
                          ? "stageOpt isCorrect"
                          : picked === idx
                            ? "stageOpt isWrong"
                            : "stageOpt isMuted"
                    }
                    onClick={() => setPicked(idx)}
                  >
                    <span>{String.fromCharCode(65 + idx)}</span>
                    <b>{opt}</b>
                  </button>
                ))}
              </div>
            </>
          )}

          {stageIdx === 2 && (
            <>
              <p className="stageSentence">
                &ldquo;She proved remarkably <mark>{picked === 0 ? "resilient" : "________"}</mark> after the setback.&rdquo;
              </p>
              <p className="stageSentenceZh">
                {zh ? "挫折之后，她展现出了非凡的韧性。" : "Select the word that fits this authentic sentence."}
              </p>
              <div className="stageOptions">
                {["resilient", "ephemeral", "lucid", "catalyst"].map((opt, idx) => (
                  <button
                    key={opt}
                    type="button"
                    className={
                      picked === null
                        ? "stageOpt"
                        : idx === 0
                          ? "stageOpt isCorrect"
                          : picked === idx
                            ? "stageOpt isWrong"
                            : "stageOpt isMuted"
                    }
                    onClick={() => setPicked(idx)}
                  >
                    <span>{idx + 1}</span>
                    <b>{opt}</b>
                  </button>
                ))}
              </div>
            </>
          )}

          {stageIdx === 3 && (
            <>
              <p className="stageSentenceZh">
                {zh ? "释义：adj. 有韧性的；能迅速恢复的" : "Meaning: adj. Able to recover quickly from difficulty"}
              </p>
              <div className="stageSpellRow">
                <input
                  value={typed}
                  onChange={(e) => setTyped(e.target.value)}
                  placeholder={zh ? "试着拼写 resilient…" : "Type resilient…"}
                  aria-label="Spelling practice"
                />
                <button
                  type="button"
                  className="studioPlayBtn"
                  onClick={() => setTyped("resilient")}
                >
                  {zh ? "提示答案" : "Hint"}
                </button>
              </div>
              <div className="stageDiffPreview" aria-live="polite">
                {"resilient".split("").map((ch, i) => {
                  const userCh = typed[i]?.toLowerCase();
                  const cls = !userCh
                    ? "diffIdle"
                    : userCh === ch
                      ? "diffOk"
                      : "diffBad";
                  return (
                    <span key={i} className={cls}>
                      {userCh || "·"}
                    </span>
                  );
                })}
              </div>
            </>
          )}
        </div>
        <p className="stageDemoDesc">{zh ? current.descZh : current.descEn}</p>
      </div>
    </div>
  );
}
