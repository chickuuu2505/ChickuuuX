// Shared helper for the 👍/👎 feedback loop.
//
// Feedback is stored as ONE item ("feedback") in the project's Vercel Global
// Config store. Reads use the store's read token; writes go through the Vercel
// REST API with a Vercel access token (VERCEL_FEEDBACK_TOKEN, Sensitive — never
// exposed to the client). A Vercel Function's own OIDC token cannot write a
// Global Config store (403).

const STORE_ID = process.env.FEEDBACK_STORE_ID || "ecfg_hnsioarnrjcxq5n7fiqxps2q8yhw";
const TEAM_ID = process.env.VERCEL_TEAM_ID || "team_cei0ShA59APwFdwO5V0TJLjU";
const MAX_ENTRIES = 60;
const MAX_EXAMPLES = 4;

// GLOBAL_CONFIG may be a full connection string (…/<id>?token=…) or a bare token.
function readToken() {
  const conn = process.env.GLOBAL_CONFIG || "";
  try {
    const u = new URL(conn);
    const t = u.searchParams.get("token");
    if (t) return t;
  } catch {}
  return conn.trim();
}

async function readItems() {
  const token = readToken();
  if (!token) return null;
  // The read token works on both the legacy and new host; try the new one first.
  for (const host of ["global-config.vercel.com", "edge-config.vercel.com"]) {
    try {
      const res = await fetch(`https://${host}/${STORE_ID}/items?token=${encodeURIComponent(token)}`, {
        signal: AbortSignal.timeout(3500),
      });
      if (!res.ok) continue;
      const data = await res.json();
      if (data && typeof data === "object") return data;
    } catch {}
  }
  return null;
}

async function patchItems(items) {
  const token = process.env.VERCEL_FEEDBACK_TOKEN || "";
  if (!token) throw new Error("VERCEL_FEEDBACK_TOKEN not set");
  const res = await fetch(`https://api.vercel.com/v1/global-config/${STORE_ID}/items?teamId=${TEAM_ID}`, {
    method: "PATCH",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ items }),
  });
  if (!res.ok) throw new Error(`patch ${res.status} ${(await res.text()).slice(0, 200)}`);
  return res.json();
}

export async function readFeedback() {
  try {
    const items = (await readItems()) || {};
    const log = items.feedback && typeof items.feedback === "object" ? items.feedback : {};
    const entries = Object.values(log)
      .filter((v) => v && typeof v === "object" && (v.vote === "like" || v.vote === "dislike"))
      .map((v) => ({
        vote: v.vote,
        q: String(v.q || "").slice(0, 250),
        a: String(v.a || "").slice(0, 600),
        t: Number(v.t) || 0,
      }))
      .sort((a, b) => b.t - a.t);
    return {
      likes: entries.filter((e) => e.vote === "like").slice(0, MAX_EXAMPLES),
      dislikes: entries.filter((e) => e.vote === "dislike").slice(0, MAX_EXAMPLES),
    };
  } catch {
    return { likes: [], dislikes: [] };
  }
}

export function feedbackHint({ likes, dislikes }) {
  const parts = [];
  if (likes.length) {
    const examples = likes.slice(0, 2).map((e) => `Q: ${e.q}\nA: ${e.a}`).join("\n\n");
    parts.push("The user gave 👍 to these previous answers — match their style, depth and format:\n" + examples);
  }
  if (dislikes.length) {
    const examples = dislikes.slice(0, 2).map((e) => `Q: ${e.q}\nA: ${e.a}`).join("\n\n");
    parts.push("The user gave 👎 to these previous answers — avoid this style, length and structure:\n" + examples);
  }
  return parts.join("\n\n");
}

export async function addFeedback(vote, question, answer) {
  const items = (await readItems()) || {};
  const log = items.feedback && typeof items.feedback === "object" ? { ...items.feedback } : {};
  const t = Date.now();
  log[`f_${t}_${Math.random().toString(36).slice(2, 7)}`] = {
    vote,
    q: String(question || "").slice(0, 500),
    a: String(answer || "").slice(0, 1200),
    t,
  };
  const keys = Object.keys(log).sort();
  for (const k of keys.slice(0, Math.max(0, keys.length - MAX_ENTRIES))) delete log[k];
  await patchItems([{ operation: "upsert", key: "feedback", value: log }]);
  return log;
}
