"use client";

import { FormEvent, useEffect, useMemo, useRef, useState } from "react";
import Image from "next/image";
import Link from "next/link";
import type { IconType } from "react-icons";
import { FaAndroid, FaApple, FaDownload, FaLinux, FaWindows } from "react-icons/fa6";
import releaseManifest from "../public/version.json";
import betaReleaseManifest from "../public/beta-version.json";
import { LexoraWordmark } from "./lexora-wordmark";
import { useSiteLanguage } from "./use-site-language";
import {
  CountUpMetric,
  InteractiveFourStageDemo,
  playStudioAudio,
  ScrollProgressBar,
  ShinyBadge,
  SpotlightCard,
  VocabularyMarquee,
} from "./components/motion-primitives";

type SortMode = "custom" | "alphabetical" | "length" | "difficulty";
type PlatformKey = "macos" | "windows" | "linux" | "android" | "ios";
type DetectedPlatform = PlatformKey | "unknown";
type DragPreview = { word: string; x: number; y: number; width: number; grabOffsetY: number };

const seedWords = ["serendipity", "lucid", "resilient", "wanderlust"];
const donationCodes = {
  wechat: "https://photo.12323456.xyz/api/rfile/%E5%BE%AE%E4%BF%A1.png",
  alipay: "https://photo.12323456.xyz/api/rfile/%E6%94%AF%E4%BB%98%E5%AE%9D.jpg",
};

const currentVersion = `v${releaseManifest.version}`;
const betaVersion = `v${betaReleaseManifest.version}`;
type PlatformDownload = { key: PlatformKey; name: string; noteZh: string; noteEn: string; Icon: IconType; file: string };
const stablePlatforms: PlatformDownload[] = [
  { key: "macos", name: "macOS", noteZh: "macOS 12+ · 拖动安装 DMG", noteEn: "macOS 12+ · Drag-to-install DMG", Icon: FaApple, file: `lexora-macos-${currentVersion}.dmg` },
  { key: "windows", name: "Windows", noteZh: "Windows 10 / 11 · 安装程序", noteEn: "Windows 10 / 11 · Installer", Icon: FaWindows, file: `lexora-windows-${currentVersion}-setup.exe` },
  { key: "android", name: "Android", noteZh: "Android 8+ · APK", noteEn: "Android 8+ · APK", Icon: FaAndroid, file: `lexora-android-${currentVersion}.apk` },
  { key: "ios", name: "iPhone / iPad", noteZh: "iOS 15+ · IPA · 需要自签名", noteEn: "iOS 15+ · IPA · Self-signing required", Icon: FaApple, file: `lexora-ios-${currentVersion}.ipa` },
  { key: "linux", name: "Linux", noteZh: "64 位 Linux · tar.gz", noteEn: "64-bit Linux · tar.gz", Icon: FaLinux, file: `lexora-linux-${currentVersion}.tar.gz` },
];
const betaPlatforms: PlatformDownload[] = stablePlatforms.map((platform) => ({
  ...platform,
  noteZh: `${platform.noteZh} · Beta`,
  noteEn: `${platform.noteEn} · Beta`,
  file: platform.file.replace(currentVersion, betaVersion),
}));

function detectPlatform(): DetectedPlatform {
  const nav = navigator as Navigator & { userAgentData?: { platform?: string } };
  const userAgent = nav.userAgent.toLowerCase();
  const platform = (nav.userAgentData?.platform || nav.platform || "").toLowerCase();
  if (/android/.test(userAgent)) return "android";
  if (/iphone|ipad|ipod/.test(userAgent) || (platform === "macintel" && nav.maxTouchPoints > 1)) return "ios";
  if (/win/.test(platform) || /windows/.test(userAgent)) return "windows";
  if (/mac/.test(platform) || /macintosh/.test(userAgent)) return "macos";
  if (/linux|x11/.test(platform) || /linux/.test(userAgent)) return "linux";
  return "unknown";
}

const installGuides: Record<PlatformKey, { zh: string[]; en: string[] }> = {
  macos: {
    zh: ["打开 DMG，按背景箭头将 Lexora 拖到 Applications 文件夹。", "首次启动时进入“应用程序”，按住 Control 点击 Lexora，选择“打开”。", "若 macOS 提示未验证开发者，在确认文件来自本官网后再选择打开。"],
    en: ["Open the DMG and follow the background arrow to drag Lexora into Applications.", "Control-click Lexora in Applications the first time, then choose Open.", "If macOS warns about an unidentified developer, verify this official site first, then confirm Open."],
  },
  windows: {
    zh: ["双击安装程序并按向导完成安装，最后可选择立即启动 Lexora（默认勾选）。", "若 SmartScreen 出现提示，先确认下载域名为 lexora.12323456.xyz。", "点击“更多信息”，然后选择“仍要运行”。"],
    en: ["Open the installer and follow the setup wizard; the final Launch Lexora option is checked by default.", "If SmartScreen appears, first verify that the file came from lexora.12323456.xyz.", "Choose More info, then Run anyway."],
  },
  linux: {
    zh: ["解压 tar.gz 文件。", "若无法启动，在文件属性中允许作为程序执行，或使用 chmod +x。", "启动 lexora 可执行文件。"],
    en: ["Extract the tar.gz archive.", "If needed, allow the lexora file to run as a program or use chmod +x.", "Launch the lexora executable."],
  },
  android: {
    zh: [`从 v0.3.0 或更高版本可直接覆盖安装 ${currentVersion}；只有 v0.2.0 需先卸载一次。`, "下载 APK，系统询问时允许浏览器安装未知来源应用。", "确认文件来自本官网后，选择“仍要安装”；安装后可关闭该权限。"],
    en: [`v0.3.0 and newer can update directly to ${currentVersion}. Only v0.2.0 requires one uninstall first.`, "Download the APK and allow your browser to install unknown apps when Android asks.", "After verifying this official site, choose Install anyway. You can revoke that permission afterward."],
  },
  ios: {
    zh: ["下载 IPA 后，使用 AltStore、Sideloadly、AutoSign 或其他可信工具以自己的 Apple ID 签名。", "按照签名工具提示将应用安装到 iPhone 或 iPad。", "免费 Apple ID 签名通常需要每 7 天续签；IPA 本身不包含开发者账号或设备信息。"],
    en: ["Download the IPA and sign it with your Apple ID through AltStore, Sideloadly, AutoSign, or another trusted tool.", "Follow the signing tool's instructions to install Lexora on your iPhone or iPad.", "Free Apple ID signatures usually need renewal every seven days; the IPA contains no developer account or device information."],
  },
};

function difficultyScore(word: string) {
  return word.length + [...word].filter((letter) => "qxzj".includes(letter)).length * 2;
}

export default function Home() {
  const [words, setWords] = useState(seedWords);
  const [input, setInput] = useState("");
  const [sort, setSort] = useState<SortMode>("custom");
  const { language, setLanguage, zh } = useSiteLanguage();
  const [progress, setProgress] = useState<number | null>(null);
  const [downloadChoice, setDownloadChoice] = useState<PlatformKey | null>(null);
  const [downloadChannel, setDownloadChannel] = useState<"stable" | "beta">("stable");
  const [installClosing, setInstallClosing] = useState(false);
  const [detectedPlatform, setDetectedPlatform] = useState<DetectedPlatform | null>(null);
  const [demoPage, setDemoPage] = useState<"search" | "book" | "learn" | "history">("book");
  const [scrolled, setScrolled] = useState(false);
  const [playingAccent, setPlayingAccent] = useState<"us" | "uk" | null>(null);
  const draggedWord = useRef<string | null>(null);
  const listRef = useRef<HTMLOListElement | null>(null);
  const dragPreviewRef = useRef<DragPreview | null>(null);
  const dragPreviewElementRef = useRef<HTMLDivElement | null>(null);
  const dragFrameRef = useRef<number | null>(null);
  const dropTargetRef = useRef<string | null>(null);
  const installDialogRef = useRef<HTMLElement | null>(null);
  const [draggingWord, setDraggingWord] = useState<string | null>(null);
  const [dropTargetWord, setDropTargetWord] = useState<string | null>(null);
  const [dragPreview, setDragPreview] = useState<DragPreview | null>(null);

  const platforms = downloadChannel === "beta" ? betaPlatforms : stablePlatforms;
  const selectedPlatform = platforms.find((platform) => platform.key === downloadChoice);
  const recommendedPlatform = platforms.find((platform) => platform.key === detectedPlatform);
  const RecommendedIcon = recommendedPlatform?.Icon ?? (detectedPlatform === "ios" ? FaApple : FaDownload);
  const orderedPlatforms = useMemo(() => {
    if (!recommendedPlatform) return platforms;
    return [recommendedPlatform, ...platforms.filter((platform) => platform.key !== recommendedPlatform.key)];
  }, [recommendedPlatform, platforms]);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => {
      const detected = detectPlatform();
      setDetectedPlatform(detected);
    });
    const onScroll = () => setScrolled(window.scrollY > 24);
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => {
      window.cancelAnimationFrame(frame);
      window.removeEventListener("scroll", onScroll);
    };
  }, []);

  useEffect(() => {
    if (!downloadChoice) return;
    const previousFocus = document.activeElement as HTMLElement | null;
    const dialog = installDialogRef.current;
    const focusable = () => Array.from(
      dialog?.querySelectorAll<HTMLElement>("a[href],button:not([disabled])") ?? [],
    );
    focusable()[0]?.focus();
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        setInstallClosing(true);
        window.setTimeout(() => {
          setDownloadChoice(null);
          setInstallClosing(false);
        }, 130);
        return;
      }
      if (event.key !== "Tab") return;
      const items = focusable();
      if (!items.length) return;
      const first = items[0];
      const last = items[items.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    };
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("keydown", onKeyDown);
      previousFocus?.focus();
    };
  }, [downloadChoice]);

  useEffect(() => {
    const root = document.documentElement;
    const items = Array.from(document.querySelectorAll<HTMLElement>("[data-reveal]"));
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    root.classList.add("motionEnabled");
    if (reduced || !("IntersectionObserver" in window)) {
      items.forEach((item) => item.classList.add("isRevealed"));
      return () => root.classList.remove("motionEnabled");
    }
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          (entry.target as HTMLElement).classList.add("isRevealed");
          observer.unobserve(entry.target);
        });
      },
      { rootMargin: "0px 0px -8%", threshold: 0.1 },
    );
    items.forEach((item) => observer.observe(item));
    return () => {
      observer.disconnect();
      root.classList.remove("motionEnabled");
    };
  }, []);

  const visibleWords = useMemo(() => {
    const next = [...words];
    if (sort === "alphabetical") next.sort();
    if (sort === "length") next.sort((a, b) => a.length - b.length);
    if (sort === "difficulty") next.sort((a, b) => difficultyScore(a) - difficultyScore(b));
    return next;
  }, [words, sort]);

  function addWord(event: FormEvent) {
    event.preventDefault();
    const word = input.trim().toLowerCase();
    if (!/^[a-z][a-z'-]*$/.test(word) || words.includes(word)) return;
    setWords((current) => [...current, word]);
    setInput("");
    setSort("custom");
  }

  function generate() {
    if (!words.length || progress !== null) return;
    setProgress(8);
    let value = 8;
    const timer = window.setInterval(() => {
      value += Math.max(3, (100 - value) * 0.16);
      if (value >= 100) {
        window.clearInterval(timer);
        setProgress(100);
        window.setTimeout(() => setProgress(null), 1200);
      } else setProgress(value);
    }, 180);
  }

  function triggerSampleAudio(word: string, accent: "us" | "uk") {
    setPlayingAccent(accent);
    playStudioAudio(word, accent);
    window.setTimeout(() => setPlayingAccent(null), 1100);
  }

  function captureListPositions() {
    const positions = new Map<string, number>();
    listRef.current?.querySelectorAll<HTMLElement>("[data-demo-word]").forEach((item) => {
      if (item.dataset.demoWord) positions.set(item.dataset.demoWord, item.getBoundingClientRect().top);
    });
    return positions;
  }

  function animateListFrom(positions: Map<string, number>) {
    window.requestAnimationFrame(() => {
      listRef.current?.querySelectorAll<HTMLElement>("[data-demo-word]").forEach((item) => {
        const word = item.dataset.demoWord;
        const previousTop = word ? positions.get(word) : undefined;
        if (previousTop === undefined) return;
        const delta = previousTop - item.getBoundingClientRect().top;
        if (Math.abs(delta) < 1) return;
        item.animate(
          [{ transform: `translateY(${delta}px)` }, { transform: "translateY(0)" }],
          { duration: 210, easing: "cubic-bezier(.22,1,.36,1)" },
        );
      });
    });
  }

  function beginReorder(word: string, preview: DragPreview) {
    if (sort !== "custom") {
      setWords(visibleWords);
      setSort("custom");
    }
    draggedWord.current = word;
    dropTargetRef.current = null;
    dragPreviewRef.current = preview;
    setDraggingWord(word);
    setDropTargetWord(null);
    setDragPreview(preview);
  }

  function reorderOver(targetWord: string) {
    const activeWord = draggedWord.current;
    if (!activeWord || activeWord === targetWord || dropTargetRef.current === targetWord) return;
    const previousPositions = captureListPositions();
    dropTargetRef.current = targetWord;
    setDropTargetWord(targetWord);
    setWords((current) => {
      const next = [...current];
      const from = next.indexOf(activeWord);
      const to = next.indexOf(targetWord);
      if (from < 0 || to < 0) return current;
      next.splice(from, 1);
      next.splice(to, 0, activeWord);
      return next;
    });
    animateListFrom(previousPositions);
  }

  function finishReorder() {
    if (dragFrameRef.current !== null) {
      window.cancelAnimationFrame(dragFrameRef.current);
      dragFrameRef.current = null;
    }
    draggedWord.current = null;
    dropTargetRef.current = null;
    dragPreviewRef.current = null;
    setDraggingWord(null);
    setDropTargetWord(null);
    setDragPreview(null);
  }

  function moveDragPreview(x: number, y: number) {
    const preview = dragPreviewRef.current;
    if (!preview) return;
    dragPreviewRef.current = { ...preview, x, y };
    if (dragFrameRef.current !== null) return;
    dragFrameRef.current = window.requestAnimationFrame(() => {
      dragFrameRef.current = null;
      const next = dragPreviewRef.current;
      const element = dragPreviewElementRef.current;
      if (!next || !element) return;
      element.style.transform =
        `translate3d(${next.x}px, ${next.y}px, 0) scale(1.025) rotate(.25deg)`;
    });
  }

  function closeInstallDialog() {
    if (installClosing) return;
    setInstallClosing(true);
    window.setTimeout(() => {
      setDownloadChoice(null);
      setInstallClosing(false);
    }, 130);
  }

  function moveWord(word: string, direction: -1 | 1) {
    const next = sort === "custom" ? [...words] : [...visibleWords];
    const from = next.indexOf(word);
    const to = from + direction;
    if (from < 0 || to < 0 || to >= next.length) return;
    const previousPositions = captureListPositions();
    next.splice(from, 1);
    next.splice(to, 0, word);
    setWords(next);
    setSort("custom");
    animateListFrom(previousPositions);
  }

  return (
    <main className="landingShell">
      {/* Cult UI Floating Glass Navigation + GPU Scroll Progress */}
      <header className={`floatingNavWrap${scrolled ? " isScrolled" : ""}`}>
        <ScrollProgressBar />
        <nav className="nav wrap floatingNavInner" aria-label="Primary navigation">
          <a className="brand" href="#top" aria-label="Lexora home">
            <Image src="/lexora-icon-192.png" alt="" width={36} height={36} priority unoptimized />
            <LexoraWordmark />
          </a>
          <div className="navLinks">
            <Link className="webAppNavButton" href="/app">{zh ? "网页版" : "Web app"}</Link>
            <Link className="betaNavButton" href="/app/beta">{zh ? "学习 Beta" : "Learning Beta"}</Link>
            <a className="navSecondary" href="#features">{zh ? "核心功能" : "Features"}</a>
            <a className="navSecondary" href="#beta">{zh ? "四阶段学习" : "Learning"}</a>
            <Link className="navMid" href="/guides">{zh ? "使用指南" : "Guides"}</Link>
            <Link className="navSecondary" href={zh ? "/vocabulary-book-generator" : "/en/vocabulary-book-generator"}>{zh ? "词汇书生成器" : "Generator"}</Link>
            <a className="navMid" href="#download">{zh ? "下载" : "Download"}</a>
            <Link className="navSecondary" href="/donate">{zh ? "捐款" : "Donate"}</Link>
            <a className="githubProfileButton" href="https://github.com/xiaozhangwangxue/lexora" target="_blank" rel="noreferrer">
              <span className="githubProfileIcon"><Image src="/github-mark.png" alt="" width={25} height={25} unoptimized /><Image src="/github-avatar.png" alt="" width={15} height={15} unoptimized /></span>
              GitHub
            </a>
            <button className="language" onClick={() => setLanguage(language === "zh" ? "en" : "zh")}>
              {zh ? "EN" : "中文"}
            </button>
          </div>
        </nav>
      </header>

      {/* React Bits Aurora + Aceternity Spotlight Hero */}
      <section className="hero heroElevated wrap" id="top">
        <div className="heroGridMesh" aria-hidden="true" />
        <ShinyBadge accent={currentVersion}>
          {zh
            ? "正式版发布 · 液态玻璃 · 四阶段学习 · 真人发音"
            : "Stable Release · Liquid Glass · 4-Stage Learning · Studio Voice"}
        </ShinyBadge>
        <LexoraWordmark hero />
        <p className="lexoraPronunciation" aria-label="Lexora pronunciation">/lɛkˈsɔːrə/</p>
        <div className="eyebrow"><span /> {zh ? "能生成个人词汇书的双语词典" : "The bilingual dictionary that becomes your book"}</div>
        <h1 className="heroBlurTitle">
          {zh
            ? <><span className="heroLine">每一次查词，都在写</span><br /><em className="heroLine heroGradientAccent">你自己的词汇书。</em></>
            : <>Every lookup builds<br /><em className="heroGradientAccent">your own vocabulary book.</em></>}
        </h1>
        <p className="heroCopy">
          {zh
            ? "集 75 万+ 边缘双语词典、美/英真人发音、四阶段沉浸式闯关记忆与五种格式词汇书排版于一身。喜欢的词一键收藏，随时导出为紧凑 PDF、EPUB、可编辑 DOCX、分页图片或长图。"
            : "Unifying a 750k+ edge bilingual dictionary, real US/UK studio pronunciation, 4-stage mastery learning, and five-format typesetting. Save what matters, master it, or export PDF, EPUB, editable DOCX, page images, or one long image."}
        </p>

        {/* Moving Border + Glass CTA Row */}
        <div className="heroActions">
          <Link className="primaryButton movingBorderBtn" href="/app">
            {zh ? "安装网页版" : "Install web app"} <span>↗</span>
          </Link>
          <Link className="betaHeroButton" href="/app/beta">
            {zh ? "体验四阶段学习 Beta" : "Try 4-stage learning"} <span>β</span>
          </Link>
          <a className="textButton" href="#download">{zh ? "下载全平台应用" : "Download app"} <span>↓</span></a>
          <a className="textButton" href="#demo">{zh ? "试试交互演示" : "Try live demo"} <span>↘</span></a>
        </div>

        {/* React Bits / Motion Primitives Animated Metrics Strip */}
        <div className="metricsStrip" data-reveal>
          <CountUpMetric
            target={759561}
            suffix="+"
            label={zh ? "边缘双语词条" : "Bilingual entries"}
            sublabel={zh ? "毫秒级联想与释义" : "Sub-second edge lookup"}
          />
          <CountUpMetric
            target={4}
            suffix={zh ? " 阶段" : " stages"}
            label={zh ? "交叉通关记忆" : "Interleaved mastery"}
            sublabel={zh ? "识义·听音·语境·拼写" : "Sense · Ear · Cloze · Spell"}
          />
          <CountUpMetric
            target={5}
            suffix={zh ? " 格式" : " formats"}
            label={zh ? "个人词汇书导出" : "Book export outputs"}
            sublabel={zh ? "PDF · EPUB · DOCX · 分页/长图" : "PDF · EPUB · DOCX · Images · Long PNG"}
          />
          <CountUpMetric
            target={6}
            suffix={zh ? " 平台" : " platforms"}
            label={zh ? "原生 + 离线 PWA" : "Native + Offline PWA"}
            sublabel="macOS · Win · iOS · Android · Linux · Web"
          />
        </div>

        {/* Aceternity Border Beam + Cult UI Interactive App Showcase */}
        <div className={`appWindow demo-${detectedPlatform ?? "macos"} ${detectedPlatform === "android" || detectedPlatform === "ios" ? "demoMobile" : "demoDesktop"}`} id="demo">
          <div className="windowBar">
            <div className="traffic" aria-label={detectedPlatform === "windows" ? "Windows window controls" : "macOS window controls"}>
              {detectedPlatform === "windows" ? <span className="windowsTitle">Lexora</span> : <><i /><i /><i /></>}
            </div>
            <div className="miniBrand"><LexoraWordmark /></div>
            <div className="windowMenu">{detectedPlatform === "windows" ? "—　□　×" : detectedPlatform === "android" || detectedPlatform === "ios" ? "9:41　●" : "Liquid Glass · " + currentVersion}</div>
          </div>
          <div className="appBody">
            <aside>
              <button className={demoPage === "search" ? "active" : undefined} onClick={() => setDemoPage("search")}><span>⌕</span> {zh ? "单词查词" : "Dictionary"}</button>
              <button className={demoPage === "book" ? "active" : undefined} onClick={() => setDemoPage("book")}><span>◫</span> {zh ? "词汇书" : "Vocabulary Book"}</button>
              <button className={demoPage === "learn" ? "active" : undefined} onClick={() => setDemoPage("learn")}><span>✦</span> {zh ? "四阶段学习" : "4-Stage Learn"}</button>
              <button className={demoPage === "history" ? "active" : undefined} onClick={() => setDemoPage("history")}><span>▤</span> {zh ? "生成记录" : "Generated"}</button>
              <div className="asideFoot">{currentVersion} · Open source</div>
            </aside>
            {demoPage === "search" && (
              <section className="demoSearchPage demoPagePanel" key="search">
                <LexoraWordmark hero />
                <div className="demoSearchBox">⌕ <span>serendipity</span><kbd>↵</kbd></div>
                <article className="demoResult">
                  <header>
                    <div>
                      <h2>serendipity</h2>
                      <div className="demoAudioButtons">
                        <button
                          type="button"
                          className={playingAccent === "us" ? "demoVoicePill isPlaying" : "demoVoicePill"}
                          onClick={() => triggerSampleAudio("serendipity", "us")}
                        >
                          🔊 US /ˌserənˈdɪpəti/
                        </button>
                        <button
                          type="button"
                          className={playingAccent === "uk" ? "demoVoicePill isPlaying" : "demoVoicePill"}
                          onClick={() => triggerSampleAudio("serendipity", "uk")}
                        >
                          🔊 UK /ˌserənˈdɪpəti/
                        </button>
                      </div>
                    </div>
                    <button aria-label={zh ? "添加到词汇书" : "Add to book"} onClick={() => setDemoPage("book")}>＋</button>
                  </header>
                  <div><b>B2–C1</b><b>freq 2.4</b><b>{zh ? "真人发音" : "Studio audio"}</b></div>
                  <h3>noun · {zh ? "名词" : "noun"}</h3>
                  <p>The occurrence of useful discoveries by chance.</p>
                  <p className="demoTranslation">因偶然而发现有价值事物的机缘。</p>
                  <p><a>chance discovery</a> · <a>happy accident</a> · <a>fortuity</a></p>
                </article>
              </section>
            )}
            {demoPage === "book" && <section className="composer demoPagePanel" key="book">
              <div className="composerHead">
                <h2>{zh ? "创建词汇书" : "Create a vocabulary book"}</h2>
                <p>{zh ? "输入一个英文单词并按下回车键，或批量导入 TXT / PDF / DOCX" : "Type an English word and press Enter, or batch import TXT / PDF / DOCX"}</p>
              </div>
              <form className="wordInput" onSubmit={addWord}>
                <span>⌕</span>
                <input value={input} onChange={(event) => setInput(event.target.value)} placeholder={zh ? "输入单词…" : "Enter a word…"} aria-label="English word" />
                <kbd>↵</kbd>
              </form>
              <button className="generate" onClick={generate} disabled={!words.length || progress !== null}>
                <span>✦</span> {progress === null ? (zh ? "开始生成" : "Start generating") : (zh ? "正在生成…" : "Generating…")}
              </button>
              {progress !== null && <div className="progress" aria-label="Generation progress"><i style={{ width: `${progress}%` }} /></div>}
              <div className="listHeader">
                <strong>{words.length} {zh ? "个单词" : words.length === 1 ? "word" : "words"}</strong>
                <span className="reorderHint">{zh ? "拖动手柄调整顺序" : "Drag the handle to reorder"}</span>
                <select value={sort} onChange={(event) => setSort(event.target.value as SortMode)} aria-label="Sort words">
                  <option value="custom">{zh ? "自定义顺序" : "Custom order"}</option>
                  <option value="alphabetical">A–Z</option>
                  <option value="length">{zh ? "单词长度" : "Word length"}</option>
                  <option value="difficulty">{zh ? "难度" : "Difficulty"}</option>
                </select>
              </div>
              <ol className="wordList" ref={listRef}>
                {visibleWords.map((word, index) => (
                  <li
                    key={word}
                    data-demo-word={word}
                    className={draggingWord === word ? "isDragging" : dropTargetWord === word ? "isDropTarget" : undefined}
                  >
                    <span className="wordIndex">{String(index + 1).padStart(2, "0")}</span>
                    <span className="wordName">{word}<small>{word.length} {zh ? "个字母" : "letters"}</small></span>
                    <button aria-label={`Delete ${word}`} onClick={() => setWords((current) => current.filter((item) => item !== word))}>×</button>
                    <button
                      className="dragHandle"
                      draggable={false}
                      aria-label={zh ? `调整 ${word} 的顺序` : `Reorder ${word}`}
                      title={zh ? "拖动调整顺序，或用上下方向键" : "Drag to reorder, or use the arrow keys"}
                      onDragStart={(event) => event.preventDefault()}
                      onPointerDown={(event) => {
                        event.preventDefault();
                        const item = event.currentTarget.closest("[data-demo-word]") as HTMLElement | null;
                        if (!item) return;
                        const rect = item.getBoundingClientRect();
                        beginReorder(word, {
                          word,
                          x: rect.left,
                          y: rect.top,
                          width: rect.width,
                          grabOffsetY: event.clientY - rect.top,
                        });
                        event.currentTarget.setPointerCapture(event.pointerId);
                      }}
                      onPointerMove={(event) => {
                        if (!draggedWord.current) return;
                        const preview = dragPreviewRef.current;
                        if (preview) {
                          moveDragPreview(
                            preview.x,
                            event.clientY - preview.grabOffsetY,
                          );
                        }
                        const target = document.elementFromPoint(event.clientX, event.clientY)?.closest("[data-demo-word]") as HTMLElement | null;
                        const targetWord = target?.dataset.demoWord;
                        if (targetWord) reorderOver(targetWord);
                      }}
                      onPointerUp={(event) => {
                        if (event.currentTarget.hasPointerCapture(event.pointerId)) {
                          event.currentTarget.releasePointerCapture(event.pointerId);
                        }
                        finishReorder();
                      }}
                      onPointerCancel={finishReorder}
                      onKeyDown={(event) => {
                        if (event.key === "ArrowUp" || event.key === "ArrowDown") {
                          event.preventDefault();
                          moveWord(word, event.key === "ArrowUp" ? -1 : 1);
                        }
                      }}
                    >⠿</button>
                  </li>
                ))}
              </ol>
              {dragPreview && (
                <div
                  ref={dragPreviewElementRef}
                  className="dragPreview"
                  aria-hidden="true"
                  style={{
                    width: dragPreview.width,
                    transform: `translate3d(${dragPreview.x}px, ${dragPreview.y}px, 0) scale(1.025) rotate(.25deg)`,
                  }}
                >
                  <span className="wordIndex">{String(visibleWords.indexOf(dragPreview.word) + 1).padStart(2, "0")}</span>
                  <span className="wordName">{dragPreview.word}<small>{dragPreview.word.length} {zh ? "个字母" : "letters"}</small></span>
                  <span className="dragPreviewHandle">⠿</span>
                </div>
              )}
            </section>}
            {demoPage === "learn" && (
              <section className="demoLearnPage demoPagePanel" key="learn">
                <InteractiveFourStageDemo zh={zh} />
              </section>
            )}
            {demoPage === "history" && (
              <section className="demoHistoryPage demoPagePanel" key="history">
                <div className="composerHead"><h2>{zh ? "生成记录" : "Generated"}</h2><p>{zh ? "随时打开、分享或导出你的词汇书（支持 5 种成品格式）" : "Open, share, or export your books anytime across 5 formats"}</p></div>
                {[
                  ["PDF", "lexora-ielts-core.pdf", zh ? "36 个词条 · 紧凑打印排版" : "36 entries · Print-ready"],
                  ["EPUB", "my-vocabulary-book.epub", zh ? "24 个词条 · Kindle / Apple Books 流式阅读" : "24 entries · Reflowable e-book"],
                  ["DOCX", "weekly-review.docx", zh ? "18 个词条 · Word 二次编辑" : "18 entries · Editable Word doc"],
                  ["PNG", "mobile-long-card.png", zh ? "分页图片或长图 · 一键存相册" : "Page images or one long image"],
                ].map(([tag, file, meta]) => (
                  <article key={file}><span>{tag}</span><div><strong>{file}</strong><small>{meta}</small></div><button>•••</button></article>
                ))}
              </section>
            )}
          </div>
          <nav className="demoBottomNav" aria-label={zh ? "演示页面" : "Demo pages"}>
            <button className={demoPage === "search" ? "active" : undefined} onClick={() => setDemoPage("search")}>⌕<small>{zh ? "单词" : "Words"}</small></button>
            <button className={demoPage === "book" ? "active" : undefined} onClick={() => setDemoPage("book")}>◫<small>{zh ? "词汇书" : "Book"}</small></button>
            <button className={demoPage === "learn" ? "active" : undefined} onClick={() => setDemoPage("learn")}>✦<small>{zh ? "学习" : "Learn"}</small></button>
            <button className={demoPage === "history" ? "active" : undefined} onClick={() => setDemoPage("history")}>▤<small>{zh ? "记录" : "Files"}</small></button>
          </nav>
        </div>
      </section>

      {/* Aceternity UI Infinite Vocabulary Marquee */}
      <VocabularyMarquee zh={zh} />

      {/* Editorial Dark Statement */}
      <section className="statement" id="how" data-reveal>
        <div className="wrap statementGrid">
          <p className="sectionLabel">{zh ? "从列表到词汇书" : "From list to lexicon"}</p>
          <h2>{zh ? "词典不该止步于查完即走。" : "A dictionary should remember what mattered."}</h2>
          <p>{zh ? "Lexora 把查词、真人听音、收藏整理、五格式排版导出与四阶段科学复习连成一条完整闭环。你可以逐个查词，也可以从 TXT、PDF、DOC 或 DOCX 批量导入，最后真正掌握属于自己的词库。" : "Lexora connects lookup, real human pronunciation, curation, five-format typesetting, and four-stage spaced repetition into one continuous loop. Search one word or import TXT, PDF, DOC, or DOCX, then truly master your own lexicon."}</p>
        </div>
      </section>

      {/* Aceternity Bento Grid — Full 6-Feature Spotlight Showcase */}
      <section className="features featuresBento wrap" id="features">
        <SpotlightCard className="feature featureLarge" beam data-reveal>
          <span className="featureNumber">01</span>
          <div>
            <p className="sectionLabel">{zh ? "极速查词并收藏" : "Look up & save"}</p>
            <h3>{zh ? "像搜索引擎一样快，比普通词典多走一步。" : "As fast as search, one step beyond a dictionary."}</h3>
            <p>{zh ? "75 万+ 边缘分片双语词库配合历史优先的实时联想，按词性呈现清晰双语释义、CEFR 难度、词频、近反义词、地道搭配与可点击关联词，顺手一键加入个人词汇书。" : "A 750k+ edge bilingual dictionary with history-first live suggestions, senses grouped by part of speech, CEFR levels, frequency, collocations, and linked related words—ready to save in one tap."}</p>
          </div>
          <div className="stackVisual">
            <span>serendipity <em>C1</em></span>
            <span>resilient <em>B2</em></span>
            <span>lucid <em>B2</em></span>
          </div>
        </SpotlightCard>

        <SpotlightCard className="feature" data-reveal>
          <span className="featureNumber">02</span>
          <div className={`soundVisual${playingAccent ? " isAnimating" : ""}`} aria-hidden="true">
            <i /><i /><i /><i /><i /><i /><i />
          </div>
          <div className="featureVoiceRow">
            <button type="button" className="demoVoicePill" onClick={() => triggerSampleAudio("eloquent", "us")}>
              🔊 {zh ? "试听美音 US" : "Play US"}
            </button>
            <button type="button" className="demoVoicePill" onClick={() => triggerSampleAudio("eloquent", "uk")}>
              🔊 {zh ? "试听英音 UK" : "Play UK"}
            </button>
          </div>
          <h3>{zh ? "美/英真人发音，离线也能秒播。" : "Real US & UK studio audio."}</h3>
          <p>{zh ? "接入美式/英式真人录音室音源与本地磁盘缓存，一键切换口音；无网环境下自动平滑回退系统 TTS，查词与听力训练不再机械生硬。" : "Real US and UK studio recordings cached locally for instant playback with one-tap accent switching and automatic offline TTS fallback."}</p>
        </SpotlightCard>

        <SpotlightCard className="feature darkFeature" beam data-reveal>
          <span className="featureNumber">03</span>
          <div className="pdfMini">
            <b>LEXORA · V4.1</b>
            <strong>lucid</strong>
            <small>/ˈluːsɪd/ · B2 · freq 3.8</small>
            <p>expressed clearly; easy to understand</p>
            <em>清晰的；易懂的</em>
          </div>
          <h3>{zh ? "五种成品，适合每一种阅读方式。" : "Five outputs for every way you read."}</h3>
          <p>{zh ? "PDF 适合紧凑打印，EPUB 支持流式电子书，DOCX 方便二次编辑；分页图片可批量存相册，长图适合在手机上连续刷词。所有格式都在生成记录中随时查阅和分享。" : "Print compact PDF, read reflowable EPUB, edit DOCX, save page images to Photos, or scroll one long image—all accessible from Generated."}</p>
        </SpotlightCard>

        <SpotlightCard className="feature featureCompact" data-reveal>
          <span className="featureNumber">04</span>
          <div className="bentoMiniVisual stageChainGrid" aria-hidden="true">
            <span><em>01</em> {zh ? "看词选义" : "Recognition"}</span>
            <span><em>02</em> {zh ? "听音辨义" : "Listening"}</span>
            <span><em>03</em> {zh ? "语境填空" : "Context Cloze"}</span>
            <span><em>04</em> {zh ? "拼写输出" : "Active Recall"}</span>
          </div>
          <h3>{zh ? "四阶段交叉通关，贴合真实记忆规律。" : "Four-stage interleaved mastery."}</h3>
          <p>{zh ? "每组 10 词四阶段递进通关，配字母级拼写 Diff 与渐进提示；到期词由 FSRS 启发式曲线精准调度复习，认识的词一键标熟（K）直接跳过。" : "10-word batches progress through recognition, listening, context cloze, and spelling with letter-level diff, FSRS-inspired review scheduling, and instant Mark Known (K)."}</p>
        </SpotlightCard>

        <SpotlightCard className="feature featureCompact" data-reveal>
          <span className="featureNumber">05</span>
          <div className="bentoMiniVisual formatChipsMini" aria-hidden="true">
            <span>TXT</span><span>PDF</span><span>DOC</span><span>DOCX</span><span>{zh ? "拖拽排序" : "Drag Reorder"}</span><span>{zh ? "离线词库" : "Offline Lexicon"}</span>
          </div>
          <h3>{zh ? "多源批量导入，自定义排版与离线词库。" : "Batch import, custom layouts & offline lexicon."}</h3>
          <p>{zh ? "支持从 TXT、PDF、DOC、DOCX 批量识别词表，长按拖拽或按难度/长度/A–Z 排序；内置可选离线词库下载与分类缓存清理，完全本地存储更隐私。" : "Import lists from TXT, PDF, DOC, or DOCX, drag-reorder or sort by difficulty/length/A–Z, download offline lexicons, and manage local cache cleanly."}</p>
        </SpotlightCard>

        <SpotlightCard className="feature featureWideGlass" beam data-reveal>
          <span className="featureNumber">06</span>
          <div className="platformShowcaseRow">
            <div>
              <p className="sectionLabel">{zh ? "原生液态玻璃与多端一致" : "Native Liquid Glass across devices"}</p>
              <h3>{zh ? "六大平台，一套清晰优雅的设计语言。" : "Six platforms, one cohesive craft."}</h3>
              <p>{zh ? "iOS 26 与 macOS 深度适配原生 SwiftUI 液态玻璃（Liquid Glass），Windows 遵循 Fluent/WinUI 规范，Linux 与 Android 原生流畅，更有无需安装应用商店的可离线 PWA 网页版。" : "Native SwiftUI Liquid Glass on iOS 26 & macOS, Fluent design on Windows, crisp builds for Android & Linux, plus installable offline-ready PWAs."}</p>
            </div>
            <div className="platformBadgeCluster" aria-hidden="true">
              <span><FaApple /> macOS · Liquid Glass</span>
              <span><FaApple /> iOS / iPadOS 26</span>
              <span><FaWindows /> Windows Fluent</span>
              <span><FaAndroid /> Android Material</span>
              <span><FaLinux /> Linux Desktop</span>
              <span>✦ Web PWA</span>
            </div>
          </div>
        </SpotlightCard>
      </section>

      {/* Dedicated Interactive 4-Stage Learning & Beta Showcase */}
      <section className="betaRelease wrap" id="beta" data-reveal>
        <div className="betaReleaseIntro">
          <p className="sectionLabel">Lexora {currentVersion} · {betaVersion}</p>
          <h2>{zh ? "从查词、整理，到真正记住。" : "From looking words up to truly remembering them."}</h2>
          <p>{zh ? "全新学习系统已将完整词典、个人词汇书、真人发音与四阶段间隔重复学习融为一体。点击右侧实时试玩四个学习阶段，或立即打开网页版开始背词。" : "The rebuilt learning experience unifies the dictionary, personal vocabulary books, studio pronunciation, and 4-stage spaced repetition. Try all four stages live on the right or launch the web app."}</p>
          <div className="betaReleaseActions">
            <Link href="/app/beta">{zh ? "打开网页端学习" : "Open web learning"} <span>↗</span></Link>
            <button onClick={() => { setDownloadChannel("stable"); document.querySelector("#download")?.scrollIntoView({ behavior: "smooth" }); }}>{zh ? `下载 ${currentVersion} 正式版` : `Download ${currentVersion}`} <span>↓</span></button>
          </div>
          <div className="betaReleaseGrid betaReleaseGridCompact">
            {(zh ? [
              ["01", "四阶段完整闭环", "看词选义 → 听音辨义 → 语境填空 → 拼写输出，答错自动复测。"],
              ["02", "自由组合词库", "支持从生成词汇书、搜索历史、收藏词条与四六级/考研/雅思词库自由选词。"],
              ["03", "全屏沉浸专注", "学习时自动隐去多余导航，支持键盘快捷键（1–4 / R / K）与一键切换美英音。"],
              ["04", "更安全的本地管理", "双语释义补全后才进入学习；缓存逐项显示占用大小，支持通道自动更新。"],
            ] : [
              ["01", "4-stage mastery loop", "Recognition, listening, context cloze, and active spelling with instant error re-queuing."],
              ["02", "Mix your own sources", "Study generated books, search history, individual entries, and preset exam packs."],
              ["03", "Distraction-free focus", "Full-screen study mode with keyboard shortcuts (1–4, R, K) and one-tap US/UK audio."],
              ["04", "Safer local management", "Learning waits for bilingual definitions, cache usage is transparent, and updates stay verified."],
            ]).map(([number, title, body]) => (
              <article key={number}><span>{number}</span><h3>{title}</h3><p>{body}</p></article>
            ))}
          </div>
        </div>
        <div className="betaInteractiveCol">
          <InteractiveFourStageDemo zh={zh} />
        </div>
      </section>

      {/* All-Platform Download Hub */}
      <section className="download wrap" id="download" data-reveal>
        <div>
          <p className="sectionLabel">{zh ? "所有设备" : "Every device"}</p>
          <h2>{zh ? "词汇跟着你走。" : "Your words go with you."}</h2>
          <p>{zh ? "Lexora 会在本地识别你的设备并推荐对应版本；设备信息不会上传。正式版现已完整支持 macOS、Windows、Android、iOS 与 Linux 五大平台。" : "Lexora detects your device locally and recommends the matching build without uploading device data. Stable now ships for macOS, Windows, Android, iOS, and Linux."}</p>
        </div>
        <div className="downloadChoices">
          <div className="downloadChannel" role="group" aria-label={zh ? "下载版本" : "Download channel"} data-active={downloadChannel}>
            <span className="channelThumb" aria-hidden="true" />
            <button className={downloadChannel === "stable" ? "active" : undefined} onClick={() => setDownloadChannel("stable")}>
              {zh ? `稳定版 ${currentVersion}` : `Stable ${currentVersion}`}
            </button>
            <button className={downloadChannel === "beta" ? "active" : undefined} onClick={() => setDownloadChannel("beta")}>
              Beta {betaVersion}
            </button>
          </div>
          <div className={`recommendedDownload${recommendedPlatform ? " isReady" : ""}`} aria-live="polite">
            <div className="recommendedDownloadCopy">
              <span className="recommendedBadge">{zh ? "为你的设备推荐" : "Recommended for your device"}</span>
              <span className="platformIcon recommendedPlatformIcon" aria-hidden="true"><RecommendedIcon /></span>
              <span>
                <strong>{recommendedPlatform
                  ? `Lexora for ${recommendedPlatform.name}`
                  : detectedPlatform === "unknown"
                    ? (zh ? "选择适合你的版本" : "Choose the right version")
                    : (zh ? "正在识别设备…" : "Detecting your device…")}</strong>
                <small>{recommendedPlatform
                  ? (zh ? recommendedPlatform.noteZh : recommendedPlatform.noteEn)
                  : (zh ? "macOS、Windows、Android、iOS 与 Linux" : "macOS, Windows, Android, iOS, and Linux")}</small>
              </span>
            </div>
            {recommendedPlatform ? (
              <button onClick={() => setDownloadChoice(recommendedPlatform.key)}>
                {zh ? `下载 ${recommendedPlatform.name} 版` : `Download for ${recommendedPlatform.name}`} <span>↓</span>
              </button>
            ) : (
              <a href="#all-downloads">{zh ? "查看全部版本" : "View all versions"} <span>↓</span></a>
            )}
          </div>
          <div className="platformGrid" id="all-downloads">
            {orderedPlatforms.map((platform) => {
              const PlatformIcon = platform.Icon;
              return (
                <a
                  className={platform.key === detectedPlatform ? "isRecommended" : undefined}
                  key={platform.name}
                  href={`/downloads/${platform.file}`}
                  onClick={(event) => { event.preventDefault(); setDownloadChoice(platform.key); }}
                >
                  <span className={`platformIcon platformIcon-${platform.key}`} aria-hidden="true"><PlatformIcon /></span>
                  <span><strong>{platform.name}</strong><small>{zh ? platform.noteZh : platform.noteEn}</small></span>
                  {platform.key === detectedPlatform && <span className="platformRecommendedLabel">{zh ? "推荐" : "Recommended"}</span>}
                  <span className="downloadArrow">↓</span>
                </a>
              );
            })}
          </div>
          <details className="historicalDownloads">
            <summary>{zh ? "历史版本" : "Previous versions"}</summary>
            <p>{zh ? "需要回退时，可继续下载以前的稳定版本。安装前请先备份重要生成文件。" : "Need to roll back? Previous stable versions remain available. Back up important generated files before installing."}</p>
            {releaseManifest.historicalDownloads.map((release) => (
              <div className="historicalGrid" key={release.version}>
                {stablePlatforms
                  .filter((platform) => platform.key in release.downloads)
                  .map((platform) => {
                    const PlatformIcon = platform.Icon;
                    const href = release.downloads[platform.key as keyof typeof release.downloads];
                    if (!href) return null;
                    return (
                      <a key={`${release.version}-${platform.key}`} href={href} download>
                        <PlatformIcon aria-hidden="true" />
                        <span>{platform.name}<small>Lexora {release.version}</small></span>
                        <b>↓</b>
                      </a>
                    );
                  })}
              </div>
            ))}
          </details>
        </div>
      </section>

      {selectedPlatform && downloadChoice && (
        <div className={`installOverlay${installClosing ? " isClosing" : ""}`} role="presentation" onMouseDown={closeInstallDialog}>
          <section ref={installDialogRef} className="installDialog" role="dialog" aria-modal="true" aria-labelledby="install-title" onMouseDown={(event) => event.stopPropagation()}>
            <button className="installClose" aria-label={zh ? "关闭" : "Close"} onClick={closeInstallDialog}>×</button>
            <p className="sectionLabel">{zh ? "安装说明" : "Installation guide"}</p>
            <h2 id="install-title">{zh ? `安装 Lexora for ${selectedPlatform.name}` : `Install Lexora for ${selectedPlatform.name}`}</h2>
            <div className="riskNotice">
              <strong>{zh ? "可能出现系统风险提示" : "Your system may show a risk warning"}</strong>
              <p>{zh ? "Lexora 尚未上架应用商店，也未购买所有平台的商业签名。请先确认当前域名和 GitHub 仓库，然后按下面步骤选择“仍要安装/运行”。" : "Lexora is not yet distributed through app stores and does not have commercial signing for every platform. Verify this domain and GitHub repository first, then follow the steps below to continue."}</p>
            </div>
            <ol>
              {installGuides[downloadChoice][zh ? "zh" : "en"].map((step) => <li key={step}>{step}</li>)}
            </ol>
            <div className="installActions">
              <button onClick={closeInstallDialog}>{zh ? "取消" : "Cancel"}</button>
              <a href={`/downloads/${selectedPlatform.file}`} download onClick={closeInstallDialog}>
                {zh ? "我已了解，继续下载" : "I understand, continue download"} <span>↓</span>
              </a>
            </div>
          </section>
        </div>
      )}

      {/* Release Notes (no data-reveal per SSR contract) */}
      <section className="releaseNotes wrap" id="release-notes">
        <div className="releaseNotesIntro">
          <p className="sectionLabel">
            {zh
              ? `版本 ${releaseManifest.version}`
              : `Version ${releaseManifest.version}`}
          </p>
          <h2>{zh ? "一次完整的跨平台升级。" : "One complete cross-platform upgrade."}</h2>
          <p>{zh ? "从液态玻璃界面、四阶段学习系统、真人发音到统一五平台发布链路，以下内容合并为一个完整正式版本。" : "From Liquid Glass UI, 4-stage learning, and real studio audio to one unified five-platform release pipeline, everything below ships as one complete stable version."}</p>
        </div>
        <div className="releaseNotesGrid">
          {releaseManifest.releaseNoteSections[zh ? "zh" : "en"].map((section) => (
            <SpotlightCard key={section.title} className="releaseNoteCard">
              <h3>{section.title}</h3>
              <ul>{section.items.map((item) => <li key={item}>{item}</li>)}</ul>
            </SpotlightCard>
          ))}
        </div>
      </section>

      <section className="homeDonateChannels wrap" aria-labelledby="donation-channels-title" data-reveal>
        <div className="homeDonateIntro">
          <p className="sectionLabel">{zh ? "捐款渠道" : "Donation channels"}</p>
          <h2 id="donation-channels-title">{zh ? "谢谢你支持 Lexora。" : "Thank you for supporting Lexora."}</h2>
          <p>{zh ? "捐款完全自愿，不会解锁额外付费功能。可直接扫码，或打开独立捐款页面查看大图。" : "Donations are entirely optional and never unlock paid features. Scan here, or open the donation page for full-size codes."}</p>
          <Link href="/donate">{zh ? "查看完整捐款页面 →" : "Open the full donation page →"}</Link>
        </div>
        <div className="homeQrGrid">
          <Link href="/donate" aria-label={zh ? "打开微信支付捐款二维码" : "Open WeChat Pay donation code"}>
            <Image src={donationCodes.wechat} alt="微信支付收款码" width={300} height={300} unoptimized />
            <span><b>微信支付</b><small>WeChat Pay</small></span>
          </Link>
          <Link href="/donate" aria-label={zh ? "打开支付宝捐款二维码" : "Open Alipay donation code"}>
            <Image src={donationCodes.alipay} alt="支付宝收款码" width={300} height={300} unoptimized />
            <span><b>支付宝</b><small>Alipay</small></span>
          </Link>
        </div>
      </section>

      <footer className="wrap">
        <a className="brand" href="#top"><LexoraWordmark /></a>
        <p>{zh ? "把单词变成值得保存的东西。" : "Make your words worth keeping."}</p>
        <span>© 2026 Lexora · <Link href="/app">{zh ? "安装网页版" : "Install web app"}</Link> · <Link href={zh ? "/vocabulary-book-generator" : "/en/vocabulary-book-generator"}>{zh ? "词汇书生成器" : "Vocabulary generator"}</Link> · <Link href="/guides">{zh ? "使用指南" : "Guides"}</Link> · <Link href="/donate">{zh ? "支持项目" : "Support"}</Link></span>
      </footer>
    </main>
  );
}
