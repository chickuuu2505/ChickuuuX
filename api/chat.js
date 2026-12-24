export const config = { maxDuration: 60 };

const DEEPSEEK_MODEL = process.env.DEEPSEEK_MODEL || "deepseek-flash";
const RETRYABLE = new Set([429, 500, 502, 503, 504]);

export default async function handler(req, res) {
  const secret = process.env.APP_SECRET;
  if (req.method !== "POST" || !secret || req.headers["x-app-secret"] !== secret) {
    return res.status(401).json({ error: "Not allowed. Check the app secret." });
  }
  const { messages } = req.body || {};
  if (!Array.isArray(messages) || !messages.length) {
    return res.status(400).json({ error: "No messages." });
  }

  let upstream;
  for (let attempt = 0; attempt < 3; attempt++) {
    upstream = await fetch("https://api.deepseek.com/chat/completions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${process.env.DEEPSEEK_API_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: DEEPSEEK_MODEL,
        stream: true,
        // DeepSeek Flash thinks by default; turn it off for fast replies.
        thinking: { type: "disabled" },
        // Server-side web tools: the model decides when to search or read a link.
        tools: [
          { type: "deepseek_web_search" },
          { type: "deepseek_read_url" },
        ],
        messages: messages.map((m) => ({ role: m.role, content: m.text })),
      }),
    });
    if (upstream.ok) break;
    const errorText = await upstream.text();
    console.error(upstream.status, errorText);
    if (!RETRYABLE.has(upstream.status) || attempt === 2) {
      return res.status(upstream.status).json({ error: `The model returned error ${upstream.status}.` });
    }
    await new Promise((resolve) => setTimeout(resolve, 800 * (attempt + 1)));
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
        const text = data.choices?.[0]?.delta?.content;
        if (text) res.write(JSON.stringify({ t: text }) + "\n");
      } catch {
        // "[DONE]" and keep-alive lines are not JSON.
      }
    }
  }
  res.end();
}
