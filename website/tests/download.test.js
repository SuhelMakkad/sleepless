import { afterEach, expect, mock, spyOn, test } from "bun:test";
import { onRequest } from "../functions/downloads/sleepless.dmg.js";
import { downloadAnalyticsCookie } from "../src/downloads.js";

const site = "https://sleepless.hostleaf.cloud";
const download = `${site}/downloads/sleepless.dmg`;
const installer = "bundled installer";
const cookies = `${downloadAnalyticsCookie}=1; _ga=GA1.1.1234.5678; _ga_HJGJY222KD=GS2.1.s1765500000$o1$g0`;

function file(name) {
  return {
    name,
    state: "uploaded",
    browser_download_url: `https://github.com/SuhelMakkad/sleepless/releases/download/v2/${name}`,
  };
}

function start({ method = "GET", url = download, headers, signal, bundled = new Response(installer) } = {}) {
  const pending = [];
  const points = mock(() => ({ run: () => Promise.resolve() }));
  const response = onRequest({
    request: new Request(url, { method, headers, signal }),
    next: () => bundled,
    waitUntil: promise => pending.push(promise),
    env: { DMG_DOWNLOADS: { prepare: () => ({ bind: points }) }, GA_MEASUREMENT_PROTOCOL_SECRET: "mock" },
  });

  return { response, points, settle: () => Promise.all(pending) };
}

afterEach(() => mock.restore());

test.each(["GET", "HEAD"])("%s serves the canonical release asset without exposing an upstream redirect", async method => {
  const asset = file("sleepless.dmg");
  const assets = [file("sleepless-arm64.dmg"), asset];
  const fetch = spyOn(globalThis, "fetch").mockResolvedValueOnce(Response.json({ assets }))
    .mockResolvedValueOnce(new Response(method === "GET" ? "release installer" : null));

  const { response, points, settle } = start({ method });
  const result = await response;
  expect(result.status).toBe(200);
  expect(result.headers.get("Location")).toBeNull();
  expect(result.headers.get("Cache-Control")).toBe("no-store");
  expect(result.headers.get("Content-Disposition")).toBe('attachment; filename="sleepless.dmg"');
  expect(fetch.mock.calls[1][0]).toBe(asset.browser_download_url);
  expect(fetch.mock.calls[1][1].method).toBe(method);

  expect(await result.text()).toBe(method === "GET" ? "release installer" : "");
  await settle();
  expect(points.mock.calls.length).toBe(method === "GET" ? 1 : 0);
});

test("a single versioned DMG is also downloadable", async () => {
  const asset = file("Sleepless-2.0.DMG");
  const assets = [file("checksums.txt"), asset];
  const fetch = spyOn(globalThis, "fetch").mockResolvedValueOnce(Response.json({ assets }))
    .mockResolvedValueOnce(new Response("release installer"));

  const { response, settle } = start();
  expect(await (await response).text()).toBe("release installer");
  expect(fetch.mock.calls[1][0]).toBe(asset.browser_download_url);
  await settle();
});

test.each([
  ["no release", () => new Response(null, { status: 404 })],
  ["GitHub unavailable", () => new Response(null, { status: 503 })],
  ["ambiguous installers", () => Response.json({ assets: [file("Intel.dmg"), file("Arm.dmg")] })],
  ["incomplete upload", () => Response.json({ assets: [{ ...file("sleepless.dmg"), state: "starter" }] })],
])("uses the bundled DMG (%s)", async (_, release) => {
  spyOn(globalThis, "fetch").mockResolvedValue(release());

  const { response, points, settle } = start();
  expect(await (await response).text()).toBe(installer);
  await settle();

  expect(points).toHaveBeenCalledWith("direct", "bundled", installer.length);
});

test("a failed release asset falls back to the bundled DMG", async () => {
  spyOn(globalThis, "fetch").mockResolvedValueOnce(Response.json({ assets: [file("sleepless.dmg")] }))
    .mockResolvedValueOnce(new Response(null, { status: 404 }));

  const { response, points, settle } = start();
  expect(await (await response).text()).toBe(installer);
  await settle();

  expect(points).toHaveBeenCalledTimes(1);
});

test("counts only aggregate downloads when the GA cookies lack the Sleepless download marker", async () => {
  const fetch = spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 404 }));
  const { response, points, settle } = start({ headers: { Cookie: cookies.split("; ").slice(1).join("; ") } });
  await (await response).arrayBuffer();
  await settle();

  expect(points).toHaveBeenCalledTimes(1);
  expect(fetch).toHaveBeenCalledTimes(1);
});

test.each(["hero", "install", "direct"])("reports a completed %s transfer to GA4 with the Sleepless download marker", async placement => {
  const fetch = spyOn(globalThis, "fetch").mockResolvedValueOnce(new Response(null, { status: 404 }))
    .mockResolvedValueOnce(new Response(null, { status: 204 }));

  const headers = { Cookie: cookies };
  if (placement !== "direct") headers.Referer = `${site}/`;

  const { response, points, settle } = start({ url: `${download}?from=${placement === "direct" ? "hero" : placement}`, headers });
  expect(points).not.toHaveBeenCalled();
  await (await response).arrayBuffer();
  await settle();

  expect(points).toHaveBeenCalledTimes(1);
  expect(fetch.mock.calls[1][0].hostname).toBe("www.google-analytics.com");
  expect(fetch.mock.calls[1][0].searchParams.get("measurement_id")).toBe("G-HJGJY222KD");

  const payload = JSON.parse(fetch.mock.calls[1][1].body);
  expect(payload.client_id).toBe("GA1.1.1234.5678");
  expect(payload.events[0]).toMatchObject({ name: "download_complete", params: { page_location: download, link_placement: placement } });
  expect(payload.events[0].params.session_id).toEqual(placement === "direct" ? expect.any(Number) : "GS2.1.s1765500000$o1$g0");
});

test("forwards a partial range without counting it", async () => {
  const asset = file("sleepless.dmg");
  const fetch = spyOn(globalThis, "fetch").mockResolvedValueOnce(Response.json({ assets: [asset] }))
    .mockResolvedValueOnce(new Response("dmg", { status: 206, headers: { "Content-Range": "bytes 0-2/6" } }));

  const { response, points, settle } = start({ headers: { Range: "bytes=0-2", Cookie: cookies } });
  const result = await response;
  expect(fetch.mock.calls[1][1].headers.get("Range")).toBe("bytes=0-2");
  expect(result.status).toBe(206);
  expect(await result.text()).toBe("dmg");
  await settle();

  expect(points).not.toHaveBeenCalled();
  expect(fetch).toHaveBeenCalledTimes(2);
});

test("counts a single range that returns the entire DMG", async () => {
  spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 404 }));
  const bundled = new Response("dmg", { status: 206, headers: { "Content-Range": "bytes 0-2/3" } });

  const { response, points, settle } = start({ bundled });
  const result = await response;
  expect(result.status).toBe(206);
  expect(await result.text()).toBe("dmg");
  await settle();

  expect(points).toHaveBeenCalledTimes(1);
});

test("a canceled response does not count as completed", async () => {
  spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 404 }));
  const body = new ReadableStream({ start(controller) { controller.enqueue(new Uint8Array([1])); } });

  const { response, points, settle } = start({ bundled: new Response(body) });
  const reader = (await response).body.getReader();
  await reader.read();
  await reader.cancel();
  await settle();

  expect(points).not.toHaveBeenCalled();
});

test("preview transfers are excluded from production metrics", async () => {
  spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status: 404 }));

  const { response, points, settle } = start({ url: "https://preview.sleepless.pages.dev/downloads/sleepless.dmg", headers: { Cookie: cookies } });
  expect(await (await response).text()).toBe(installer);
  await settle();

  expect(points).not.toHaveBeenCalled();
});
