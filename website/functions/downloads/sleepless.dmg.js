import { downloadAnalyticsCookie, downloadPath, measurementId } from "../../src/downloads.js";

const website = "https://sleepless.hostleaf.cloud";
const latestRelease = "https://api.github.com/repos/SuhelMakkad/sleepless/releases/latest";
const githubAssetPrefix = "https://github.com/SuhelMakkad/sleepless/releases/download/";
const sessionCookie = `_ga_${measurementId.slice(2)}`;
const installerHeaders = ["Accept-Ranges", "Content-Encoding", "Content-Length", "Content-Range", "Content-Type", "ETag", "Last-Modified"];

async function fetchReleaseInstaller(request) {
  const release = await fetch(latestRelease, {
    headers: { Accept: "application/vnd.github+json", "User-Agent": "sleepless-website" },
    cf: { cacheEverything: true, cacheTtlByStatus: { "200-299": 60, "404": 60 } },
    signal: AbortSignal.timeout(4000),
  });

  if (!release.ok) return;

  const { assets } = await release.json();
  const images = assets.filter(asset => asset.state === "uploaded" && /\.dmg$/i.test(asset.name));
  const canonical = images.find(asset => asset.name.toLowerCase() === "sleepless.dmg");
  const installer = canonical ?? (images.length === 1 ? images[0] : undefined);

  if (!installer?.browser_download_url?.startsWith(githubAssetPrefix)) return;

  const headers = new Headers({ "Accept-Encoding": "identity" });
  for (const name of ["Range", "If-Range", "If-None-Match", "If-Modified-Since"]) {
    const value = request.headers.get(name);
    if (value) headers.set(name, value);
  }

  const response = await fetch(installer.browser_download_url, { method: request.method, headers, signal: request.signal });
  if ([200, 206, 304, 416].includes(response.status)) return response;

  await response.body?.cancel();
}

function downloadPlacement(request, url) {
  const from = url.searchParams.get("from");
  const referrer = request.headers.get("Referer");

  if (!referrer?.startsWith(`${url.origin}/`)) return "direct";
  if (from === "hero" || from === "install") return from;

  return "site";
}

function downloadSession(request, placement) {
  const cookies = new Map((request.headers.get("Cookie") ?? "").split(/;\s*/).map(cookie => cookie.split("=", 2)));
  const client = cookies.get("_ga");
  if (cookies.get(downloadAnalyticsCookie) !== "1" || !/^GA\d+\.\d+\.\d{1,20}\.\d{1,20}$/.test(client ?? "")) return;

  const session = cookies.get(sessionCookie);
  const sessionId = placement !== "direct" && /^GS\d+\.[\w.$-]{3,150}$/.test(session ?? "")
    ? session : Math.floor(Date.now() / 1000);

  return { client_id: client, session_id: sessionId };
}

async function recordDownload(context, placement, source, bytes) {
  const { env, request } = context;

  try {
    await env?.DMG_DOWNLOADS?.prepare(`
      INSERT INTO download_totals (day, placement, source, downloads, bytes)
      VALUES (date('now'), ?, ?, 1, ?)
      ON CONFLICT (day, placement, source) DO UPDATE SET
        downloads = downloads + 1,
        bytes = bytes + excluded.bytes
    `).bind(placement, source, bytes).run();
  } catch {
    console.warn("Could not record aggregate DMG download");
  }

  const secret = env?.GA_MEASUREMENT_PROTOCOL_SECRET;
  const session = downloadSession(request, placement);
  if (!secret || !session) return;

  const endpoint = new URL("https://www.google-analytics.com/mp/collect");
  endpoint.searchParams.set("measurement_id", measurementId);
  endpoint.searchParams.set("api_secret", secret);

  try {
    const response = await fetch(endpoint, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      signal: AbortSignal.timeout(4000),
      body: JSON.stringify({
        client_id: session.client_id,
        consent: { ad_user_data: "DENIED", ad_personalization: "DENIED" },
        events: [{
          name: "download_complete",
          params: {
            session_id: session.session_id,
            engagement_time_msec: 1,
            page_location: website + downloadPath,
            link_placement: placement,
            installer_source: source,
          },
        }],
      }),
    });

    if (!response.ok) console.warn("GA4 rejected DMG download event", response.status);
  } catch {
    console.warn("Could not send DMG download event to GA4");
  }
}

function isFullResponse(response) {
  if (response.status === 200) return true;
  if (response.status !== 206) return false;

  const range = /^bytes 0-(\d+)\/(\d+)$/.exec(response.headers.get("Content-Range") ?? "");
  return range && Number(range[1]) + 1 === Number(range[2]);
}

function streamDownload(context, upstream, headers, placement, source) {
  const length = Number(headers.get("Content-Length"));
  const knownLength = Number.isSafeInteger(length) && length > 0;
  const output = knownLength ? new FixedLengthStream(length) : new TransformStream();
  let bytes = 0;

  const counter = new TransformStream({
    transform(chunk, controller) {
      bytes += chunk.byteLength;
      controller.enqueue(chunk);
    },
  });

  const { signal } = context.request;
  const transfer = upstream.body.pipeThrough(counter).pipeTo(output.writable, { signal });
  context.waitUntil(transfer.then(() => {
    if (!signal.aborted && bytes > 0 && (!knownLength || bytes === length)) {
      return recordDownload(context, placement, source, bytes);
    }
  }, () => {
    // A canceled or failed transfer does not count as a download.
  }));

  return new Response(output.readable, { status: upstream.status, headers });
}

export async function onRequest(context) {
  const { request, next } = context;
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
  }

  let release;
  try {
    release = await fetchReleaseInstaller(request);
  } catch {
    if (!request.signal.aborted) console.warn("Could not retrieve the GitHub release installer");
  }

  const upstream = release ?? await next();
  const headers = new Headers(release ? undefined : upstream.headers);

  if (release) {
    for (const name of installerHeaders) {
      const value = upstream.headers.get(name);
      if (value) headers.set(name, value);
    }

    headers.set("X-Content-Type-Options", "nosniff");
  }

  headers.set("Cache-Control", "no-store");
  if (upstream.ok) headers.set("Content-Disposition", 'attachment; filename="sleepless.dmg"');

  const url = new URL(request.url);
  if (url.origin === website && request.method === "GET" && upstream.body && isFullResponse(upstream)) {
    return streamDownload(context, upstream, headers, downloadPlacement(request, url), release ? "release" : "bundled");
  }

  return new Response(request.method === "HEAD" ? null : upstream.body, { status: upstream.status, headers });
}
