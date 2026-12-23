export interface AccountSyncEnv {
  DOWNLOADS?: R2Bucket;
  DB: D1Database;
  WEB_IDENTITY_SALT?: string;
  DOWNLOAD_UPLOAD_TOKEN?: string;
}

type StoredUser = {
  userId: string;
  nickname: string;
  nicknameLower: string;
  contact: string;
  contactType: "phone" | "email";
  passwordHash: string;
  passwordSalt: string;
  createdAt: number;
  updatedAt: number;
};

type PublicUser = {
  userId: string;
  nickname: string;
  contact: string;
  contactType: "phone" | "email";
  createdAt: number;
};

const RELAY_TTL_MS = 15 * 60 * 1000; // 15 minutes transient relay window
const TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days
const MAX_RELAY_PAYLOAD_BYTES = 1_500_000;

const corsHeaders = {
  "access-control-allow-origin": "*",
  "cache-control": "no-store",
};

function jsonResponse(data: unknown, status = 200) {
  return Response.json(data, { status, headers: corsHeaders });
}

function toBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function fromBase64Url(input: string): Uint8Array {
  const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((input.length + 3) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function hashPassword(password: string, saltHex: string): Promise<string> {
  const enc = new TextEncoder();
  const keyMaterial = await crypto.subtle.importKey(
    "raw",
    enc.encode(password),
    "PBKDF2",
    false,
    ["deriveBits"],
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      salt: enc.encode(saltHex),
      iterations: 100_000,
      hash: "SHA-256",
    },
    keyMaterial,
    256,
  );
  return toHex(new Uint8Array(bits));
}

function signingSecret(env: AccountSyncEnv): string {
  return env.WEB_IDENTITY_SALT || env.DOWNLOAD_UPLOAD_TOKEN || "lexora-account-relay-v1";
}

async function signToken(user: StoredUser, env: AccountSyncEnv): Promise<string> {
  const payload = {
    uid: user.userId,
    nick: user.nickname,
    exp: Date.now() + TOKEN_TTL_MS,
  };
  const body = toBase64Url(new TextEncoder().encode(JSON.stringify(payload)));
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(signingSecret(env)),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
  return `${body}.${toBase64Url(new Uint8Array(sig))}`;
}

async function verifyToken(
  request: Request,
  env: AccountSyncEnv,
): Promise<{ userId: string; nickname: string } | null> {
  const header = request.headers.get("authorization") ?? "";
  const match = header.match(/^Bearer\s+([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)$/);
  if (!match) return null;
  const [body, sig] = match[1].split(".");
  try {
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(signingSecret(env)),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const expectedSig = toBase64Url(
      new Uint8Array(
        await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body)),
      ),
    );
    if (!timingSafeEqual(sig, expectedSig)) return null;
    const payload = JSON.parse(
      new TextDecoder().decode(fromBase64Url(body)),
    ) as { uid?: string; nick?: string; exp?: number };
    if (!payload.uid || !payload.exp || payload.exp < Date.now()) return null;
    return { userId: payload.uid, nickname: payload.nick ?? "" };
  } catch {
    return null;
  }
}

function normalizeContact(raw: string): {
  normalized: string;
  type: "phone" | "email";
} | null {
  const trimmed = raw.trim();
  if (/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(trimmed)) {
    return { normalized: trimmed.toLowerCase(), type: "email" };
  }
  const phone = trimmed.replace(/[\s-]/g, "");
  if (/^(?:\+?86)?1[3-9]\d{9}$/.test(phone) || /^\+?[0-9]{7,15}$/.test(phone)) {
    const cleanPhone = phone.replace(/^\+?86(?=1[3-9]\d{9}$)/, "");
    return { normalized: cleanPhone, type: "phone" };
  }
  return null;
}

function toPublicUser(user: StoredUser): PublicUser {
  return {
    userId: user.userId,
    nickname: user.nickname,
    contact: user.contact,
    contactType: user.contactType,
    createdAt: user.createdAt,
  };
}

function nicknameKey(lower: string) {
  return `accounts/nicknames/${encodeURIComponent(lower)}.json`;
}

function contactKey(lower: string) {
  return `accounts/contacts/${encodeURIComponent(lower)}.json`;
}

function userKey(userId: string) {
  return `accounts/users/${encodeURIComponent(userId)}.json`;
}

async function readR2Json<T>(bucket: R2Bucket, key: string): Promise<T | null> {
  const obj = await bucket.get(key);
  if (!obj) return null;
  try {
    return (await obj.json()) as T;
  } catch {
    return null;
  }
}

async function ensureRelayTables(db: D1Database) {
  await db.batch([
    db.prepare(
      `CREATE TABLE IF NOT EXISTS sync_relay (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        sender_device_id TEXT NOT NULL,
        sender_device_name TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL
      )`,
    ),
    db.prepare(
      `CREATE INDEX IF NOT EXISTS idx_sync_relay_user_time ON sync_relay (user_id, created_at)`,
    ),
    db.prepare(
      `CREATE TABLE IF NOT EXISTS sync_devices (
        user_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        device_name TEXT NOT NULL,
        last_seen_at INTEGER NOT NULL,
        PRIMARY KEY (user_id, device_id)
      )`,
    ),
  ]);
}

export async function handleAccountOrSyncApi(
  request: Request,
  env: AccountSyncEnv,
  url: URL,
): Promise<Response | null> {
  if (!url.pathname.startsWith("/api/auth/") && !url.pathname.startsWith("/api/sync/")) {
    return null;
  }

  // === R2 ACCOUNT ENDPOINTS (R2 stores ONLY account records, NEVER learning progress) ===
  if (url.pathname === "/api/auth/register" && request.method === "POST") {
    if (!env.DOWNLOADS) {
      return jsonResponse({ error: "账号存储服务暂不可用" }, 503);
    }
    let body: { contact?: string; nickname?: string; password?: string };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: "请求格式无效" }, 400);
    }
    const parsedContact = normalizeContact(String(body.contact ?? ""));
    if (!parsedContact) {
      return jsonResponse({ error: "请输入有效的手机号或邮箱地址" }, 400);
    }
    const nickname = String(body.nickname ?? "").trim();
    if (nickname.length < 2 || nickname.length > 24) {
      return jsonResponse({ error: "昵称长度需为 2 至 24 个字符" }, 400);
    }
    const password = String(body.password ?? "");
    if (password.length < 6 || password.length > 128) {
      return jsonResponse({ error: "密码长度至少需要 6 位" }, 400);
    }

    const nickLower = nickname.toLowerCase();
    const [existingNick, existingContact] = await Promise.all([
      env.DOWNLOADS.head(nicknameKey(nickLower)),
      env.DOWNLOADS.head(contactKey(parsedContact.normalized)),
    ]);
    if (existingNick) {
      return jsonResponse({ error: "该昵称已被使用，请换一个昵称" }, 409);
    }
    if (existingContact) {
      return jsonResponse({ error: "该手机号或邮箱已注册，请直接登录" }, 409);
    }

    const userId = crypto.randomUUID();
    const saltBytes = new Uint8Array(16);
    crypto.getRandomValues(saltBytes);
    const passwordSalt = toHex(saltBytes);
    const passwordHash = await hashPassword(password, passwordSalt);
    const now = Date.now();
    const user: StoredUser = {
      userId,
      nickname,
      nicknameLower: nickLower,
      contact: parsedContact.normalized,
      contactType: parsedContact.type,
      passwordHash,
      passwordSalt,
      createdAt: now,
      updatedAt: now,
    };

    const metaHeaders = { httpMetadata: { contentType: "application/json" } };
    await Promise.all([
      env.DOWNLOADS.put(userKey(userId), JSON.stringify(user), metaHeaders),
      env.DOWNLOADS.put(
        nicknameKey(nickLower),
        JSON.stringify({ userId, nickname, createdAt: now }),
        metaHeaders,
      ),
      env.DOWNLOADS.put(
        contactKey(parsedContact.normalized),
        JSON.stringify({
          userId,
          contact: parsedContact.normalized,
          contactType: parsedContact.type,
          createdAt: now,
        }),
        metaHeaders,
      ),
    ]);

    const token = await signToken(user, env);
    return jsonResponse({ token, user: toPublicUser(user) }, 201);
  }

  if (url.pathname === "/api/auth/login" && request.method === "POST") {
    if (!env.DOWNLOADS) {
      return jsonResponse({ error: "账号存储服务暂不可用" }, 503);
    }
    let body: { account?: string; password?: string };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: "请求格式无效" }, 400);
    }
    const rawAccount = String(body.account ?? "").trim();
    const password = String(body.password ?? "");
    if (!rawAccount || !password) {
      return jsonResponse({ error: "请输入账号（手机号/邮箱/昵称）和密码" }, 400);
    }

    let userId: string | null = null;
    const parsedContact = normalizeContact(rawAccount);
    if (parsedContact) {
      const idx = await readR2Json<{ userId?: string }>(
        env.DOWNLOADS,
        contactKey(parsedContact.normalized),
      );
      userId = idx?.userId ?? null;
    }
    if (!userId) {
      const idx = await readR2Json<{ userId?: string }>(
        env.DOWNLOADS,
        nicknameKey(rawAccount.toLowerCase()),
      );
      userId = idx?.userId ?? null;
    }
    if (!userId) {
      return jsonResponse({ error: "账号不存在或密码错误" }, 401);
    }

    const user = await readR2Json<StoredUser>(env.DOWNLOADS, userKey(userId));
    if (!user) {
      return jsonResponse({ error: "账号不存在或密码错误" }, 401);
    }
    const candidateHash = await hashPassword(password, user.passwordSalt);
    if (!timingSafeEqual(candidateHash, user.passwordHash)) {
      return jsonResponse({ error: "账号不存在或密码错误" }, 401);
    }

    const token = await signToken(user, env);
    return jsonResponse({ token, user: toPublicUser(user) });
  }

  if (url.pathname === "/api/auth/me" && request.method === "GET") {
    if (!env.DOWNLOADS) {
      return jsonResponse({ error: "账号存储服务暂不可用" }, 503);
    }
    const auth = await verifyToken(request, env);
    if (!auth) return jsonResponse({ error: "登录已过期，请重新登录" }, 401);
    const user = await readR2Json<StoredUser>(env.DOWNLOADS, userKey(auth.userId));
    if (!user) return jsonResponse({ error: "账号不存在" }, 401);
    return jsonResponse({ user: toPublicUser(user) });
  }

  // === TRANSIENT SERVER-RELAY SYNC ENDPOINTS (ZERO R2 writes; short-TTL relay only) ===
  if (url.pathname === "/api/sync/push" && request.method === "POST") {
    const auth = await verifyToken(request, env);
    if (!auth) return jsonResponse({ error: "请先登录账号后再同步" }, 401);
    const rawText = await request.text();
    if (rawText.length > MAX_RELAY_PAYLOAD_BYTES) {
      return jsonResponse({ error: "同步数据包过大" }, 413);
    }
    let body: { deviceId?: string; deviceName?: string; payload?: unknown };
    try {
      body = JSON.parse(rawText) as typeof body;
    } catch {
      return jsonResponse({ error: "无效的同步数据包" }, 400);
    }
    const deviceId = String(body.deviceId ?? "").trim().slice(0, 80);
    const deviceName = String(body.deviceName ?? "Lexora Device").trim().slice(0, 80);
    if (!deviceId || body.payload === undefined) {
      return jsonResponse({ error: "缺少设备标识或同步内容" }, 400);
    }

    await ensureRelayTables(env.DB);
    const now = Date.now();
    const expiresAt = now + RELAY_TTL_MS;
    const packetId = crypto.randomUUID();
    const serialized = JSON.stringify(body.payload);

    await env.DB.batch([
      env.DB.prepare("DELETE FROM sync_relay WHERE expires_at < ?").bind(now),
      env.DB.prepare("DELETE FROM sync_devices WHERE last_seen_at < ?").bind(
        now - RELAY_TTL_MS,
      ),
      env.DB.prepare(
        "DELETE FROM sync_relay WHERE user_id = ? AND sender_device_id = ?",
      ).bind(auth.userId, deviceId),
      env.DB.prepare(
        `INSERT INTO sync_relay (id, user_id, sender_device_id, sender_device_name, payload, created_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`,
      ).bind(packetId, auth.userId, deviceId, deviceName, serialized, now, expiresAt),
      env.DB.prepare(
        `INSERT INTO sync_devices (user_id, device_id, device_name, last_seen_at)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(user_id, device_id) DO UPDATE SET device_name = excluded.device_name, last_seen_at = excluded.last_seen_at`,
      ).bind(auth.userId, deviceId, deviceName, now),
    ]);

    const peersRow = await env.DB.prepare(
      "SELECT COUNT(*) as cnt FROM sync_devices WHERE user_id = ? AND device_id != ? AND last_seen_at >= ?",
    )
      .bind(auth.userId, deviceId, now - RELAY_TTL_MS)
      .first<{ cnt: number }>();

    return jsonResponse({
      packetId,
      relayedAt: now,
      expiresAt,
      onlinePeers: Number(peersRow?.cnt ?? 0),
    });
  }

  if (url.pathname === "/api/sync/pull" && request.method === "GET") {
    const auth = await verifyToken(request, env);
    if (!auth) return jsonResponse({ error: "请先登录账号后再同步" }, 401);
    const deviceId = (url.searchParams.get("deviceId") ?? "").trim().slice(0, 80);
    const deviceName = (url.searchParams.get("deviceName") ?? "Lexora Device")
      .trim()
      .slice(0, 80);
    const since = Math.max(0, Number.parseInt(url.searchParams.get("since") ?? "0", 10) || 0);
    if (!deviceId) {
      return jsonResponse({ error: "缺少 deviceId" }, 400);
    }

    await ensureRelayTables(env.DB);
    const now = Date.now();
    await env.DB.batch([
      env.DB.prepare("DELETE FROM sync_relay WHERE expires_at < ?").bind(now),
      env.DB.prepare("DELETE FROM sync_devices WHERE last_seen_at < ?").bind(
        now - RELAY_TTL_MS,
      ),
      env.DB.prepare(
        `INSERT INTO sync_devices (user_id, device_id, device_name, last_seen_at)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(user_id, device_id) DO UPDATE SET device_name = excluded.device_name, last_seen_at = excluded.last_seen_at`,
      ).bind(auth.userId, deviceId, deviceName, now),
    ]);

    const rows = await env.DB.prepare(
      `SELECT id, sender_device_id, sender_device_name, payload, created_at
       FROM sync_relay
       WHERE user_id = ? AND sender_device_id != ? AND created_at > ? AND expires_at >= ?
       ORDER BY created_at ASC
       LIMIT 10`,
    )
      .bind(auth.userId, deviceId, since, now)
      .all<{
        id: string;
        sender_device_id: string;
        sender_device_name: string;
        payload: string;
        created_at: number;
      }>();

    const peersRow = await env.DB.prepare(
      "SELECT COUNT(*) as cnt FROM sync_devices WHERE user_id = ? AND device_id != ? AND last_seen_at >= ?",
    )
      .bind(auth.userId, deviceId, now - RELAY_TTL_MS)
      .first<{ cnt: number }>();

    const packets = (rows.results ?? []).map((row) => {
      let parsed: unknown = null;
      try {
        parsed = JSON.parse(row.payload);
      } catch {
        parsed = null;
      }
      return {
        id: row.id,
        senderDeviceId: row.sender_device_id,
        senderDeviceName: row.sender_device_name,
        createdAt: row.created_at,
        payload: parsed,
      };
    });

    return jsonResponse({
      packets,
      onlinePeers: Number(peersRow?.cnt ?? 0),
      serverTime: now,
    });
  }

  if (url.pathname === "/api/sync/ack" && request.method === "POST") {
    const auth = await verifyToken(request, env);
    if (!auth) return jsonResponse({ error: "未授权" }, 401);
    let body: { packetIds?: string[] };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: "无效请求" }, 400);
    }
    const ids = Array.isArray(body.packetIds)
      ? body.packetIds.map((v) => String(v).trim()).filter(Boolean).slice(0, 20)
      : [];
    if (ids.length > 0) {
      await ensureRelayTables(env.DB);
      await env.DB.batch(
        ids.map((id) =>
          env.DB.prepare("DELETE FROM sync_relay WHERE id = ? AND user_id = ?").bind(
            id,
            auth.userId,
          ),
        ),
      );
    }
    return jsonResponse({ cleared: ids.length });
  }

  return jsonResponse({ error: "Not found" }, 404);
}
