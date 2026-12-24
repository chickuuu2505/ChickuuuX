export const config = { maxDuration: 60 };

const GEMINI_MODEL = process.env.GEMINI_MODEL || "gemini-3.8-flash";
const GEMINI_FALLBACKS = (process.env.GEMINI_FALLBACKS || "gemini-3.5-flash-lite,gemini-3.6-flash")
  .split(",")
  .map((model) => model.trim())
  .filter(Boolean);
// "OpenRouter (Auto)" — let OpenRouter pick a free model for each request.
// openrouter/free is the Free Models Router; the last entry is a safe fallback.
const OPENROUTER_MODELS = (process.env.OPENROUTER_MODEL || "openrouter/free,nvidia/nemotron-3.5-super-vl:free")
  .split(",")
  .map((model) => model.trim())
  .filter(Boolean);
const RETRYABLE = new Set([429, 500, 502, 503, 504]);

async function fetchWithHeaderTimeout(url, init, ms = 10000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), ms);
  try {
    return await fetch(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

export default async function handler(req, res) {
  const secret = process.env.APP_SECRET;
  if (req.method !== "POST" || !secret || req.headers["x-app-secret"] !== secret) {
    return res.status(401).json({ error: "Not allowed. Check the app secret." });
  }
  const { model, messages } = req.body || {};
  if (!Array.isArray(messages) || !messages.length) {
    return res.status(400).json({ error: "No messages." });
  }

  const gemini = model !== "openrouter";
  let upstream;
  if (gemini) {
    const body = JSON.stringify({
      contents: messages.map((m) => ({
        role: m.role === "assistant" ? "model" : "user",
        parts: [{ text: m.text }],
      })),
    });
    const candidates = [...new Set([GEMINI_MODEL, ...GEMINI_FALLBACKS])];
    let lastStatus = 503;
    for (let i = 0; i < candidates.length; i++) {
      const candidate = candidates[i];
      try {
        const response = await fetchWithHeaderTimeout(
          `https://generativelanguage.googleapis.com/v1beta/models/${candidate}:streamGenerateContent?alt=sse`,
          {
            method: "POST",
            headers: { "x-goog-api-key": process.env.GEMINI_API_KEY, "Content-Type": "application/json" },
            body,
          }
        );
        if (response.ok) {
          upstream = response;
          break;
        }
        lastStatus = response.status;
        console.error(candidate, response.status, await response.text());
        if (!RETRYABLE.has(response.status) || i === candidates.length - 1) {
          return res.status(response.status).json({ error: `The model returned error ${response.status}.` });
        }
      } catch (error) {
        lastStatus = 503;
        console.error(candidate, "request failed", String(error));
        if (i === candidates.length - 1) {
          return res.status(lastStatus).json({ error: "The model is temporarily unavailable." });
        }
      }
    }
    if (!upstream) {
      return res.status(lastStatus).json({ error: `The model returned error ${lastStatus}.` });
    }
  } else {
    let lastStatus = 503;
    for (const candidate of OPENROUTER_MODELS) {
      for (let attempt = 0; attempt < 2; attempt++) {
        upstream = await fetch("https://openrouter.ai/api/v1/chat/completions", {
          method: "POST",
          headers: { Authorization: `Bearer ${process.env.OPENROUTER_API_KEY}`, "Content-Type": "application/json" },
          body: JSON.stringify({
            model: candidate,
            stream: true,
            messages: messages.map((m) => ({ role: m.role, content: m.text })),
          }),
        });
        if (upstream.ok) break;
        lastStatus = upstream.status;
        const errorText = await upstream.text();
        console.error(candidate, upstream.status, errorText);
        // 402 = no credits for this route: try the next candidate instead.
        if (upstream.status === 402) break;
        if (!RETRYABLE.has(upstream.status)) {
          return res.status(upstream.status).json({ error: `The model returned error ${upstream.status}.` });
        }
        await new Promise((resolve) => setTimeout(resolve, 800 * (attempt + 1)));
      }
      if (upstream && upstream.ok) break;
    }
    if (!upstream || !upstream.ok) {
      return res.status(lastStatus).json({ error: `The model returned error ${lastStatus}.` });
    }
  }

  res.writeHead(200, { "Content-Type": "application/x-ndjson", "Cache-Control": "no-cache" });
  const decoder = new TextDecoder();
  let buffer = "";
  for await (const chunk of upstream.body) {
    buffer += decoder.decode(chunk, { stream: true });
    const lines = buffer.split("\n");
    buffer = lines.pop();
    for (const line of lines) {
      if (!line.startsWith("data:")) continue;
      try {
        const data = JSON.parse(line.slice(5));
        const text = gemini
          ? data.candidates?.[0]?.content?.parts?.filter((p) => !p.thought).map((p) => p.text || "").join("")
          : data.choices?.[0]?.delta?.content;
        if (text) res.write(JSON.stringify({ t: text }) + "\n");
      } catch {
        // "[DONE]" and keep-alive lines are not JSON.
      }
    }
  }
  res.end();
}
