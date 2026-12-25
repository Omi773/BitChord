const REPO = "https://raw.githubusercontent.com/Omi773/BitChord/nightly";
const ALLOWED = new Set(["/", "/index.html", "/source.json", "/health"]);
export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (!ALLOWED.has(url.pathname)) return new Response("Not found", { status: 404 });
    if (url.pathname === "/health") {
      return Response.json({ ok: true, service: "BitChord website", source: "/source.json" }, {
        headers: { "cache-control": "no-store" }
      });
    }
    const path = url.pathname === "/source.json"
      ? "/source.json"
      : "/website/index.html";
    const upstream = await fetch(REPO + path, {
      headers: { "user-agent": "BitChord-Cloudflare-Site/1.0" },
      cf: { cacheTtl: url.pathname === "/source.json" ? 60 : 300, cacheEverything: true }
    });
    if (!upstream.ok) return new Response("BitChord content is temporarily unavailable.", { status: 502 });
    const headers = new Headers(upstream.headers);
    headers.set("cache-control", url.pathname === "/source.json" ? "public, max-age=60, s-maxage=300" : "public, max-age=300, s-maxage=900");
    headers.set("x-content-type-options", "nosniff");
    headers.set("referrer-policy", "strict-origin-when-cross-origin");
    if (url.pathname === "/source.json") {
      headers.set("content-type", "application/json; charset=utf-8");
      headers.set("access-control-allow-origin", "*");
    } else {
      headers.set("content-type", "text/html; charset=utf-8");
    }
    return new Response(upstream.body, { status: 200, headers });
  }
};