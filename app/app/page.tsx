import type { Metadata } from "next";
import { BetaApp } from "./beta/beta-app";

export const metadata: Metadata = {
  title: "Lexora Web — 词典、个人词汇书与学习系统",
  description: "在一个页面使用 Lexora 双语词典、个人词汇书生成、历史记录、账号中转同步与四阶段间隔重复学习系统。",
  manifest: "/manifest.webmanifest",
  appleWebApp: {
    capable: true,
    statusBarStyle: "default",
    title: "Lexora",
  },
  alternates: { canonical: "/app" },
};

export default function AppPage() {
  return <BetaApp />;
}
