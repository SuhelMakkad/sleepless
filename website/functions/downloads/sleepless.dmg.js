// Keep existing download links working before the first packaged GitHub release.
const latestRelease = "https://api.github.com/repos/SuhelMakkad/sleepless/releases/latest";

export async function onRequest({ request, next }) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
  }

  try {
    const release = await fetch(latestRelease, {
      headers: { Accept: "application/vnd.github+json", "User-Agent": "sleepless-website" },
      cf: { cacheEverything: true, cacheTtlByStatus: { "200-299": 60, "404": 60 } },
      signal: AbortSignal.timeout(4000),
    });

    if (release.ok) {
      const { assets } = await release.json();
      const images = assets.filter(asset => asset.state === "uploaded" && /\.dmg$/i.test(asset.name));
      const canonical = images.find(asset => asset.name.toLowerCase() === "sleepless.dmg");
      const installer = canonical ?? (images.length === 1 ? images[0] : undefined);

      if (installer) {
        return new Response(null, {
          status: 302,
          headers: { Location: installer.browser_download_url, "Cache-Control": "no-store" },
        });
      }
    }
  } catch (error) {
    console.warn("GitHub release lookup failed", error.message);
  }

  const bundled = await next();
  const response = new Response(bundled.body, bundled);
  response.headers.set("Cache-Control", "no-store");

  return response;
}
