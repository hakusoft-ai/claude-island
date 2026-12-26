// Serves the Sparkle appcast by proxying GitHub and bumping a daily counter.
// Stores only: UTC day, app version, two-letter country. Never the IP or other headers.
const UPSTREAM =
  "https://github.com/hakusoft-ai/claude-island-releases/releases/latest/download/appcast.xml";

const text = (body, status) =>
  new Response(body, {
    status,
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
  });

async function count(request, env) {
  try {
    const day = new Date().toISOString().slice(0, 10);
    const m = /^Claude Island\/([0-9][0-9A-Za-z.\-]{0,20})/.exec(request.headers.get("User-Agent") || "");
    const version = m ? m[1] : "other";
    const c = request.cf?.country;
    const country = typeof c === "string" && /^[A-Z]{2}$/.test(c) ? c : "XX";
    await env.DB.prepare(
      "INSERT INTO checks (day, version, country, n) VALUES (?1, ?2, ?3, 1) ON CONFLICT(day, version, country) DO UPDATE SET n = n + 1"
    )
      .bind(day, version, country)
      .run();
  } catch (_) {
    // A counting failure must never affect the response.
  }
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const isRead = request.method === "GET" || request.method === "HEAD";
    if (!isRead || url.pathname !== "/claude-island/appcast.xml") {
      return text("Not found", 404);
    }
    let upstream;
    try {
      upstream = await fetch(UPSTREAM, {
        redirect: "follow",
        cf: { cacheTtl: 300, cacheEverything: true },
      });
    } catch (_) {
      return text("Upstream unavailable", 502);
    }
    if (!upstream.ok) return text("Upstream unavailable", 502);

    if (request.method === "GET") ctx.waitUntil(count(request, env));
    return new Response(request.method === "HEAD" ? null : upstream.body, {
      status: 200,
      headers: {
        "Content-Type": "application/xml; charset=utf-8",
        "Cache-Control": "no-store",
      },
    });
  },
};
