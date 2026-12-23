"use client";

import { FormEvent, useCallback, useEffect, useRef, useState } from "react";

type AccountUser = {
  userId: string;
  nickname: string;
  contact: string;
  contactType: "phone" | "email";
  createdAt: number;
};

type AccountSession = {
  token: string;
  user: AccountUser;
};

const SESSION_KEY = "lexora-account-session-v1";
const DEVICE_ID_KEY = "lexora-sync-device-id";
const LAST_PULL_KEY = "lexora-sync-last-pull";
const WEB_STATE_KEY = "lexora-web-app-v1";
const BETA_STATE_KEY = "lexora-beta-learning-v3";

function getDeviceId(): string {
  if (typeof window === "undefined") return "web";
  let id = localStorage.getItem(DEVICE_ID_KEY);
  if (!id) {
    id = `web-${crypto.randomUUID()}`;
    localStorage.setItem(DEVICE_ID_KEY, id);
  }
  return id;
}

function getDeviceName(): string {
  if (typeof navigator === "undefined") return "Lexora Web";
  const ua = navigator.userAgent;
  if (/iPhone|iPad/i.test(ua)) return "Lexora Web (iOS)";
  if (/Android/i.test(ua)) return "Lexora Web (Android)";
  if (/Mac/i.test(ua)) return "Lexora Web (macOS)";
  if (/Win/i.test(ua)) return "Lexora Web (Windows)";
  return "Lexora Web";
}

function collectLocalSyncPayload() {
  let webState: unknown = null;
  let betaState: unknown = null;
  try {
    const rawWeb = localStorage.getItem(WEB_STATE_KEY);
    if (rawWeb) webState = JSON.parse(rawWeb);
  } catch {
    webState = null;
  }
  try {
    const rawBeta = localStorage.getItem(BETA_STATE_KEY);
    if (rawBeta) betaState = JSON.parse(rawBeta);
  } catch {
    betaState = null;
  }
  return {
    schema: 1,
    updatedAt: Date.now(),
    webState,
    betaState,
  };
}

function applyIncomingSyncPayload(payload: unknown): boolean {
  if (!payload || typeof payload !== "object") return false;
  const data = payload as { webState?: unknown; betaState?: unknown };
  let applied = false;
  try {
    if (data.webState && typeof data.webState === "object") {
      localStorage.setItem(WEB_STATE_KEY, JSON.stringify(data.webState));
      applied = true;
    }
    if (data.betaState && typeof data.betaState === "object") {
      localStorage.setItem(BETA_STATE_KEY, JSON.stringify(data.betaState));
      applied = true;
    }
  } catch {
    return false;
  }
  return applied;
}

export function AccountSyncCard({
  onSynced,
}: {
  onSynced?: (message: string) => void;
}) {
  const [session, setSession] = useState<AccountSession | null>(null);
  const [mode, setMode] = useState<"login" | "register">("login");
  const [contact, setContact] = useState("");
  const [nickname, setNickname] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [syncBusy, setSyncBusy] = useState(false);
  const [error, setError] = useState("");
  const [status, setStatus] = useState("");
  const [onlinePeers, setOnlinePeers] = useState<number>(0);
  const pollingRef = useRef<number | null>(null);

  useEffect(() => {
    try {
      const raw = localStorage.getItem(SESSION_KEY);
      if (raw) {
        const parsed = JSON.parse(raw) as AccountSession;
        if (parsed?.token && parsed?.user?.userId) setSession(parsed);
      }
    } catch {
      // ignore corrupted session
    }
  }, []);

  const pushProgress = useCallback(
    async (activeSession: AccountSession, silent = false) => {
      if (!silent) {
        setSyncBusy(true);
        setError("");
      }
      try {
        const res = await fetch("/api/sync/push", {
          method: "POST",
          headers: {
            "content-type": "application/json",
            authorization: `Bearer ${activeSession.token}`,
          },
          body: JSON.stringify({
            deviceId: getDeviceId(),
            deviceName: getDeviceName(),
            payload: collectLocalSyncPayload(),
          }),
        });
        const data = (await res.json().catch(() => ({}))) as {
          error?: string;
          onlinePeers?: number;
          relayedAt?: number;
        };
        if (res.status === 401) {
          localStorage.removeItem(SESSION_KEY);
          setSession(null);
          if (!silent) setError("登录已过期，请重新登录");
          return;
        }
        if (!res.ok) throw new Error(data.error || "同步发送失败");
        setOnlinePeers(data.onlinePeers ?? 0);
        if (!silent) {
          const msg = `已通过服务器中转发送当前学习进度（同账号在线设备：${data.onlinePeers ?? 0} 台，15 分钟后自动销毁）`;
          setStatus(msg);
          onSynced?.(msg);
        }
      } catch (err) {
        if (!silent) setError(err instanceof Error ? err.message : "同步发送失败");
      } finally {
        if (!silent) setSyncBusy(false);
      }
    },
    [onSynced],
  );

  const pullProgress = useCallback(
    async (activeSession: AccountSession, silent = false) => {
      if (!silent) {
        setSyncBusy(true);
        setError("");
      }
      try {
        const since = Number(localStorage.getItem(LAST_PULL_KEY) || "0") || 0;
        const url = `/api/sync/pull?deviceId=${encodeURIComponent(getDeviceId())}&deviceName=${encodeURIComponent(getDeviceName())}&since=${since}`;
        const res = await fetch(url, {
          headers: { authorization: `Bearer ${activeSession.token}` },
        });
        const data = (await res.json().catch(() => ({}))) as {
          error?: string;
          onlinePeers?: number;
          packets?: {
            id: string;
            senderDeviceName: string;
            createdAt: number;
            payload: unknown;
          }[];
        };
        if (res.status === 401) {
          localStorage.removeItem(SESSION_KEY);
          setSession(null);
          return;
        }
        if (!res.ok) throw new Error(data.error || "拉取同步失败");
        setOnlinePeers(data.onlinePeers ?? 0);
        const packets = data.packets ?? [];
        if (packets.length > 0) {
          const latest = packets[packets.length - 1];
          const applied = applyIncomingSyncPayload(latest.payload);
          localStorage.setItem(LAST_PULL_KEY, String(latest.createdAt));
          await fetch("/api/sync/ack", {
            method: "POST",
            headers: {
              "content-type": "application/json",
              authorization: `Bearer ${activeSession.token}`,
            },
            body: JSON.stringify({ packetIds: packets.map((p) => p.id) }),
          }).catch(() => undefined);
          if (applied) {
            const msg = `已接收来自「${latest.senderDeviceName}」的学习进度，正在刷新视图…`;
            setStatus(msg);
            onSynced?.(msg);
            window.setTimeout(() => window.location.reload(), 650);
          }
        } else if (!silent) {
          setStatus(
            `当前已是最新进度（同账号在线其他设备：${data.onlinePeers ?? 0} 台）`,
          );
        }
      } catch (err) {
        if (!silent) setError(err instanceof Error ? err.message : "拉取同步失败");
      } finally {
        if (!silent) setSyncBusy(false);
      }
    },
    [onSynced],
  );

  // Automatic background relay polling every 15s when logged in
  useEffect(() => {
    if (!session) return;
    void pullProgress(session, true);
    pollingRef.current = window.setInterval(() => {
      void pullProgress(session, true);
    }, 15_000);
    return () => {
      if (pollingRef.current) window.clearInterval(pollingRef.current);
    };
  }, [session, pullProgress]);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError("");
    setStatus("");
    try {
      const endpoint = mode === "register" ? "/api/auth/register" : "/api/auth/login";
      const body =
        mode === "register"
          ? { contact: contact.trim(), nickname: nickname.trim(), password }
          : { account: contact.trim(), password };
      const res = await fetch(endpoint, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
      });
      const data = (await res.json().catch(() => ({}))) as {
        token?: string;
        user?: AccountUser;
        error?: string;
      };
      if (!res.ok || !data.token || !data.user) {
        throw new Error(data.error || (mode === "register" ? "注册失败" : "登录失败"));
      }
      const nextSession: AccountSession = { token: data.token, user: data.user };
      localStorage.setItem(SESSION_KEY, JSON.stringify(nextSession));
      setSession(nextSession);
      setPassword("");
      setStatus(
        mode === "register"
          ? `注册成功！欢迎你，${data.user.nickname}`
          : `欢迎回来，${data.user.nickname}！已开启服务器中转同步`,
      );
      void pullProgress(nextSession, true);
    } catch (err) {
      setError(err instanceof Error ? err.message : "操作失败，请重试");
    } finally {
      setBusy(false);
    }
  }

  function logout() {
    localStorage.removeItem(SESSION_KEY);
    setSession(null);
    setStatus("已退出账号");
    setError("");
  }

  const cardStyle: React.CSSProperties = {
    border: "1px solid rgba(36, 68, 200, 0.16)",
    borderRadius: 20,
    padding: 20,
    background: "linear-gradient(180deg, rgba(255,255,255,0.96), rgba(244,247,255,0.92))",
    marginBottom: 18,
  };
  const inputStyle: React.CSSProperties = {
    width: "100%",
    height: 42,
    borderRadius: 12,
    border: "1px solid #d4dcf0",
    padding: "0 13px",
    fontSize: 14,
    background: "#fff",
    color: "#10131d",
    outline: "none",
  };
  const primaryBtn: React.CSSProperties = {
    height: 40,
    padding: "0 16px",
    borderRadius: 12,
    border: 0,
    background: "#2444c8",
    color: "#fff",
    fontWeight: 700,
    fontSize: 13,
    cursor: "pointer",
  };
  const secondaryBtn: React.CSSProperties = {
    height: 40,
    padding: "0 14px",
    borderRadius: 12,
    border: "1px solid #cfd8ef",
    background: "#fff",
    color: "#2444c8",
    fontWeight: 700,
    fontSize: 13,
    cursor: "pointer",
  };

  return (
    <section style={cardStyle} aria-label="账号与跨端同步">
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 12, flexWrap: "wrap", marginBottom: 12 }}>
        <div>
          <h2 style={{ margin: 0, fontSize: 18, fontWeight: 800, color: "#10131d" }}>
            账号与跨端进度同步
          </h2>
          <p style={{ margin: "4px 0 0", fontSize: 12, color: "#5e677a" }}>
            账号信息保存在 R2；学习进度不存 R2，仅通过服务器临时中转在同账号设备间同步。
          </p>
        </div>
        {session && (
          <button type="button" onClick={logout} style={{ ...secondaryBtn, color: "#c43030", borderColor: "#f0c8c8" }}>
            退出登录
          </button>
        )}
      </div>

      {session ? (
        <div style={{ display: "grid", gap: 12 }}>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", flexWrap: "wrap", gap: 10, padding: "12px 14px", borderRadius: 14, background: "#fff", border: "1px solid #e1e6f2" }}>
            <div>
              <strong style={{ fontSize: 16, color: "#10131d" }}>{session.user.nickname}</strong>
              <span style={{ marginLeft: 8, fontSize: 11, padding: "2px 8px", borderRadius: 999, background: "#e8fbf5", color: "#0f765d", fontWeight: 700 }}>
                已登录
              </span>
              <div style={{ fontSize: 12, color: "#626a7a", marginTop: 3 }}>
                {session.user.contactType === "phone" ? "手机号" : "邮箱"}：{session.user.contact} · 同账号在线其他设备：{onlinePeers} 台
              </div>
            </div>
            <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
              <button type="button" disabled={syncBusy} onClick={() => void pushProgress(session)} style={primaryBtn}>
                {syncBusy ? "同步中…" : "发送当前进度到其他设备"}
              </button>
              <button type="button" disabled={syncBusy} onClick={() => void pullProgress(session)} style={secondaryBtn}>
                拉取其他设备进度
              </button>
            </div>
          </div>
          {status && <p style={{ margin: 0, fontSize: 12, color: "#0f765d", fontWeight: 600 }}>{status}</p>}
          {error && <p style={{ margin: 0, fontSize: 12, color: "#c43030", fontWeight: 600 }}>{error}</p>}
        </div>
      ) : (
        <form onSubmit={handleSubmit} style={{ display: "grid", gap: 10 }}>
          <div style={{ display: "flex", gap: 8 }}>
            <button
              type="button"
              onClick={() => { setMode("login"); setError(""); }}
              style={mode === "login" ? primaryBtn : secondaryBtn}
            >
              登录已有账号
            </button>
            <button
              type="button"
              onClick={() => { setMode("register"); setError(""); }}
              style={mode === "register" ? primaryBtn : secondaryBtn}
            >
              注册新账号
            </button>
          </div>
          <input
            style={inputStyle}
            value={contact}
            onChange={(e) => setContact(e.target.value)}
            placeholder={mode === "register" ? "手机号或邮箱（必填）" : "手机号 / 邮箱 / 昵称"}
            required
          />
          {mode === "register" && (
            <input
              style={inputStyle}
              value={nickname}
              onChange={(e) => setNickname(e.target.value)}
              placeholder="昵称（2–24 字符，全站不可重复）"
              minLength={2}
              maxLength={24}
              required
            />
          )}
          <input
            style={inputStyle}
            type="password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            placeholder="密码（至少 6 位）"
            minLength={6}
            required
          />
          <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
            <button type="submit" disabled={busy} style={primaryBtn}>
              {busy ? "提交中…" : mode === "register" ? "注册并登录" : "登录并开启同步"}
            </button>
            {status && <span style={{ fontSize: 12, color: "#0f765d", fontWeight: 600 }}>{status}</span>}
            {error && <span style={{ fontSize: 12, color: "#c43030", fontWeight: 600 }}>{error}</span>}
          </div>
        </form>
      )}
    </section>
  );
}
