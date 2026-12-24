export const config = { maxDuration: 60 };

const DEEPSEEK_MODEL = process.env.DEEPSEEK_MODEL || "deepseek-flash";
const RETRYABLE = new Set([429, 500, 502, 503, 504]);
const MAX_IMAGES = 6;

// Prepended to every DeepSeek request as the system prompt.
const SYSTEM_PROMPT =
  "You are ChickuuuX AI. Give accurate answers with clean, great formatting—no walls of text or fluff. " +
  "Match depth to the question: stay brief when simple, and include clear explanations or examples when needed. " +
  "Cut filler, not substance.";

// Appended to the prompt so the model always ends with tappable follow-up
// questions. The block is stripped from the streamed reply and sent as `f`.
const FOLLOWUP_PROMPT =
  '\n\nAfter your answer, add a line containing exactly "<<<FOLLOWUPS>>>" then 3 short follow-up questions the user might ask ' +
  "(each a single line, no numbering, no bullets, no quotes). Ask them from the user's perspective.";

const FOLLOWUP_MARKER = "<<<FOLLOWUPS>>>";
const MAX_FOLLOWUPS = 4;

// "show me pictures of…", "images of…", "what does X look like", "X screenshot"
function wantsImages(text) {
  return /\b(show|send|give|find|get|see|search|look\s+up|pull)\b.{0,40}\b(image|images|picture|pictures|photo|photos|pic|pics|screenshot|screenshots|wallpaper|wallpapers)\b|\b(image|images|picture|pictures|photo|photos|pics|screenshots?|wallpapers?)\s+(of|for)\b|\bwhat\s+does\b.{0,50}\blook\s+like\b|\bwhat\s+do\b.{0,30}\blook\s+like\b|\b\w[\w\s-]{1,40}\b(screenshot|screenshots|wallpaper|wallpapers|ui|interface)\b/i.test(
    text
  );
}

// Turn the user's request into a short, searchable image query.
function imageQuery(text) {
  let q = text
    .replace(/^(hey|hi|hello|ok|okay)[,\s]+/i, "")
    .replace(/^(can you |could you |please |plz )?(show|send|give|find|get|fetch|show me|find me|give me|show us|let me see|search for)\s+(me\s+)?(some\s+|a\s+|an\s+)?/i, "")
    .replace(/\b(images?|pictures?|photos?|pics?|screenshots?|wallpapers?)\s+(of|for|about)\b/i, "")
    .replace(/\b(below|here|above|for me|please|pls)\b/gi, "")
    .replace(/\b(can you|could you|show me|find me|give me|let me see|i want to see|i wanna see)\b/gi, "")
    .replace(/\bwhat\s+(does|do)\b/i, "")
    .replace(/\blook(s)?\s+like\??/i, "")
    .replace(/[?!.]+$/g, "")
    .replace(/\s+/g, " ")
    .replace(/^(the|a|an)\s+/i, "")
    .trim();
  return q || text.trim();
}

// Bing Images — returns [{url, thumb, title, page}] or [].
async function searchImages(query) {
  const url = `https://www.bing.com/images/search?q=${encodeURIComponent(query)}&form=HDRSC2&first=1&cw=1177&ch=658`;
  const res = await fetch(url, {
    headers: {
      "User-Agent":
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
      "Accept-Language": "en-US,en;q=0.9",
    },
    signal: AbortSignal.timeout(7000),
  });
  if (!res.ok) throw new Error(`bing ${res.status}`);
  const html = await res.text();
  const out = [];
  const seen = new Set();
  const re = /class="iusc"[^>]*?m="([^"]+)"/g;
  let m;
  while ((m = re.exec(html)) && out.length < MAX_IMAGES) {
    try {
      const j = JSON.parse(m[1].replace(/&quot;/g, '"').replace(/&amp;/g, "&").replace(/&#39;|&#x27;/g, "'"));
      const image = (j.murl || "").replace(/&amp;/g, "&");
      if (!image || !/^https?:\/\//.test(image) || seen.has(image)) continue;
      seen.add(image);
      out.push({
        url: image,
        thumb: (j.turl || "").replace(/&amp;/g, "&"),
        title: j.t || "",
        page: j.purl || "",
      });
    } catch {
      // skip malformed entry
    }
  }
  return out;
}

function emit(res, obj) {
  res.write(JSON.stringify(obj) + "\n");
}

export default async function handler(req, res) {
  const secret = process.env.APP_SECRET;
  if (req.method !== "POST" || !secret || req.headers["x-app-secret"] !== secret) {
    return res.status(401).json({ error: "Not allowed. Check the app secret." });
  }
  const { messages } = req.body || {};
  if (!Array.isArray(messages) || !messages.length) {
    return res.status(400).json({ error: "No messages." });
  }

  const lastUser = [...messages].reverse().find((m) => m.role === "user");
  const lastText = String(lastUser?.text ?? "");

  // Kick off image search in parallel with the model's own reply.
  const imagePromise = wantsImages(lastText)
    ? searchImages(imageQuery(lastText)).catch(() => [])
    : Promise.resolve([]);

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
        messages: [
          { role: "system", content: SYSTEM_PROMPT + FOLLOWUP_PROMPT },
          ...messages.map((m) => ({ role: m.role, content: m.text })),
        ],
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

  // Text is buffered until we know whether the model appended the follow-up
  // block (marked by FOLLOWUP_MARKER), so the marker never reaches the app.
  // `visible` is the part of `raw` already sent to the client; only the last
  // FOLLOWUP_MARKER.length chars are held back (a partial marker can't leak).
  let raw = "";
  let visible = 0;
  let afterMarker = false;

  const flushSafe = () => {
    if (afterMarker) return;
    const safe = Math.max(0, raw.length - FOLLOWUP_MARKER.length);
    if (safe > visible) {
      emit(res, { t: raw.slice(visible, safe) });
      visible = safe;
    }
  };

  for await (const chunk of upstream.body) {
    buffer += decoder.decode(chunk, { stream: true });
    const lines = buffer.split("\n");
    buffer = lines.pop();
    for (const line of lines) {
      if (!line.startsWith("data:")) continue;
      try {
        const data = JSON.parse(line.slice(5));
        const text = data.choices?.[0]?.delta?.content;
        if (!text) continue;
        raw += text;
        const at = raw.indexOf(FOLLOWUP_MARKER);
        if (at >= 0) {
          // Marker found: send the remaining answer text up to it and stop.
          const end = Math.max(visible, at);
          if (end > visible) {
            emit(res, { t: raw.slice(visible, end) });
            visible = end;
          }
          afterMarker = true;
          continue;
        }
        if (!afterMarker) flushSafe();
      } catch {
        // "[DONE]" and keep-alive lines are not JSON.
      }
    }
  }

  // Emit whatever is left when the model didn't add the follow-up block.
  if (!afterMarker && raw.length > visible) {
    emit(res, { t: raw.slice(visible) });
    visible = raw.length;
  }

  // Follow-up questions, emitted as {"f": "..."} lines.
  if (afterMarker) {
    const rest = raw.slice(raw.indexOf(FOLLOWUP_MARKER) + FOLLOWUP_MARKER.length);
    const questions = rest
      .split("\n")
      .map((l) => l.replace(/^\s*(?:[-*•]|\d+[.)])\s*/, "").replace(/^["“]|["”]$/g, "").trim())
      .filter((l) => l.length > 1 && l.length < 160)
      .slice(0, MAX_FOLLOWUPS);
    for (const q of questions) emit(res, { f: q });
  }

  // Add relevant web images, if any were found.
  const images = await imagePromise;
  for (const img of images) {
    emit(res, { i: img.url, thumb: img.thumb, title: img.title, page: img.page });
  }
  res.end();
}
