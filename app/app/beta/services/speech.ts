import type { BetaSettings, Word } from "../domain/types";

let activeAudio: HTMLAudioElement | null = null;

export function stopSpeech() {
  activeAudio?.pause();
  activeAudio = null;
  if (typeof speechSynthesis !== "undefined") speechSynthesis.cancel();
}

export function humanAudioUrl(text: string, accent: "us" | "uk"): string {
  const type = accent === "uk" ? "1" : "2";
  return `https://dict.youdao.com/dictvoice?audio=${encodeURIComponent(text.trim())}&type=${type}`;
}

async function playAudioUrl(url: string, rate: number): Promise<void> {
  stopSpeech();
  const audio = new Audio(url);
  audio.playbackRate = Math.max(0.6, Math.min(1.6, rate || 1));
  activeAudio = audio;
  await audio.play();
}

export async function speakText(text: string, settings: BetaSettings, locale?: string) {
  stopSpeech();
  const accent = locale === "en-GB" ? "uk" : settings.preferredAccent === "uk" ? "uk" : "us";
  // 1. Try real human studio audio first.
  try {
    await playAudioUrl(humanAudioUrl(text, accent), settings.speechRate);
    return;
  } catch {
    // Fall back to browser speechSynthesis when offline or blocked.
  }
  if (typeof speechSynthesis === "undefined") throw new Error("当前浏览器无法朗读");
  const utterance = new SpeechSynthesisUtterance(text);
  utterance.lang = locale ?? (accent === "uk" ? "en-GB" : "en-US");
  utterance.rate = settings.speechRate;
  await new Promise<void>((resolve, reject) => {
    utterance.onend = () => resolve();
    utterance.onerror = () => reject(new Error("朗读失败，请稍后重试"));
    speechSynthesis.speak(utterance);
  });
}

export async function playWord(word: Word, settings: BetaSettings, accent = settings.preferredAccent) {
  stopSpeech();
  const normalizedAccent: "us" | "uk" = accent === "uk" ? "uk" : "us";
  const primary = normalizedAccent === "uk" ? word.audioUK : word.audioUS;
  const secondary = normalizedAccent === "uk" ? word.audioUS : word.audioUK;
  const candidates = [primary, secondary, humanAudioUrl(word.text, normalizedAccent)].filter(
    (url): url is string => Boolean(url && url.startsWith("http")),
  );
  for (const url of candidates) {
    try {
      await playAudioUrl(url, settings.speechRate);
      return;
    } catch {
      // Try next human-audio candidate.
    }
  }
  return speakText(word.text, settings, normalizedAccent === "uk" ? "en-GB" : "en-US");
}
