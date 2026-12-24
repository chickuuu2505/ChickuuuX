// Records the user's 👍 / 👎 on an answer so future replies can learn from it.
import { addFeedback } from "./_learn.js";

export const config = { maxDuration: 15 };

export default async function handler(req, res) {
  const secret = process.env.APP_SECRET;
  if (req.method !== "POST" || !secret || req.headers["x-app-secret"] !== secret) {
    return res.status(401).json({ error: "Not allowed." });
  }
  const { vote, question, answer } = req.body || {};
  if (vote !== "like" && vote !== "dislike") {
    return res.status(400).json({ error: "vote must be like or dislike" });
  }
  try {
    const log = await addFeedback(vote, question, answer);
    const entries = Object.values(log);
    const stats = {
      like: entries.filter((e) => e.vote === "like").length,
      dislike: entries.filter((e) => e.vote === "dislike").length,
    };
    return res.status(200).json({ ok: true, stats });
  } catch (e) {
    console.error("feedback error:", String(e).slice(0, 300));
    return res.status(500).json({ error: "Could not save feedback." });
  }
}
