const REPO = "https://raw.githubusercontent.com/Omi773/BitChord/nightly";
const ALLOWED = new Set(["/", "/index.html", "/source.json", "/health", "/icon.png"]);

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (!ALLOWED.has(url.pathname)) return new Response("Not found", { status: 404 });

    if (url.pathname === "/health") {
      return Response.json({ ok: true, service: "BitChord website", source: "/source.json" }, {
        headers: { "cache-control": "no-store" }
      });
    }

    const isSource = url.pathname === "/source.json";
    const isIcon = url.pathname === "/icon.png";
    const path = isSource
      ? "/source.json"
      : isIcon
        ? "/.github/assets/icon.png"
        : "/website/index.html";

    const ttl = isSource ? 60 : isIcon ? 86400 : 300;
    const upstream = await fetch(REPO + path, {
      headers: { "user-agent": "BitChord-Cloudflare-Site/1.0" },
      cf: { cacheTtl: ttl, cacheEverything: true }
    });

    if (!upstream.ok) {
      return new Response("BitChord content is temporarily unavailable.", { status: 502 });
    }

    const headers = new Headers(upstream.headers);
    headers.set("cache-control", isSource
      ? "public, max-age=60, s-maxage=300"
      : isIcon
        ? "public, max-age=86400, s-maxage=604800"
        : "public, max-age=300, s-maxage=900");
    headers.set("x-content-type-options", "nosniff");
    headers.set("referrer-policy", "strict-origin-when-cross-origin");

    if (isSource) {
      headers.set("content-type", "application/json; charset=utf-8");
      headers.set("access-control-allow-origin", "*");
    } else if (!isIcon) {
      headers.set("content-type", "text/html; charset=utf-8");
    }

    return new Response(upstream.body, { status: 200, headers });
  }
};
