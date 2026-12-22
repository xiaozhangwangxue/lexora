"use client";

import { useEffect } from "react";

const SPOTLIGHT_SELECTOR = [
  "[data-spotlight]",
  ".feature",
  ".platformGrid a",
  ".recommendedDownload",
  ".betaReleaseGrid article",
  ".releaseNotesGrid article",
  ".homeQrGrid > a",
  "[class*='card']",
  "[class*='heroCard']",
  "[class*='panel']",
  "[class*='metric']",
  "[class*='settingsSection']",
  "[class*='lookupBar']",
].join(",");

/**
 * Lightweight Aceternity/React Bits style pointer spotlight controller.
 * Updates --spot-x / --spot-y CSS variables directly on hovered cards
 * with zero React re-renders and respects prefers-reduced-motion.
 */
export function SpotlightTracker({ selector = SPOTLIGHT_SELECTOR }: { selector?: string }) {
  useEffect(() => {
    if (typeof window === "undefined") return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    if (!window.matchMedia("(hover: hover) and (pointer: fine)").matches) return;

    let activeEl: HTMLElement | null = null;
    let rafId = 0;
    let lastEvent: PointerEvent | null = null;

    const flush = () => {
      rafId = 0;
      const event = lastEvent;
      if (!event) return;
      const target = event.target instanceof Element
        ? (event.target.closest(selector) as HTMLElement | null)
        : null;
      if (activeEl && activeEl !== target) {
        activeEl.style.setProperty("--spot-opacity", "0");
      }
      activeEl = target;
      if (!target) return;
      const rect = target.getBoundingClientRect();
      target.style.setProperty("--spot-x", `${(event.clientX - rect.left).toFixed(1)}px`);
      target.style.setProperty("--spot-y", `${(event.clientY - rect.top).toFixed(1)}px`);
      target.style.setProperty("--spot-opacity", "1");
    };

    const onPointerMove = (event: PointerEvent) => {
      lastEvent = event;
      if (!rafId) rafId = window.requestAnimationFrame(flush);
    };

    const onPointerLeave = () => {
      if (activeEl) {
        activeEl.style.setProperty("--spot-opacity", "0");
        activeEl = null;
      }
    };

    window.addEventListener("pointermove", onPointerMove, { passive: true });
    document.addEventListener("pointerleave", onPointerLeave, { passive: true });
    return () => {
      if (rafId) window.cancelAnimationFrame(rafId);
      window.removeEventListener("pointermove", onPointerMove);
      document.removeEventListener("pointerleave", onPointerLeave);
    };
  }, [selector]);

  return null;
}
