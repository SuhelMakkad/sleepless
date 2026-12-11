import { afterEach, expect, mock, spyOn, test } from "bun:test";
import { onRequest } from "../functions/downloads/sleepless.dmg.js";

const download = "https://sleepless.hostleaf.cloud/downloads/sleepless.dmg";

function file(name) {
  return {
    name,
    state: "uploaded",
    browser_download_url: `https://github.com/SuhelMakkad/sleepless/releases/download/v2/${name}`,
  };
}

function request(method = "GET") {
  return onRequest({
    request: new Request(download, { method }),
    next: () => new Response("bundled installer"),
  });
}

afterEach(() => mock.restore());

test.each(["GET", "HEAD"])("%s follows the canonical DMG in the latest release", async method => {
  const installer = file("sleepless.dmg");
  const assets = [file("sleepless-arm64.dmg"), installer];
  spyOn(globalThis, "fetch").mockResolvedValue(Response.json({ assets }));

  const response = await request(method);

  expect(response.status).toBe(302);
  expect(response.headers.get("Location")).toBe(installer.browser_download_url);
  expect(response.headers.get("Cache-Control")).toBe("no-store");
});

test("a single versioned DMG is also downloadable", async () => {
  const installer = file("Sleepless-2.0.DMG");
  const assets = [file("checksums.txt"), installer];
  spyOn(globalThis, "fetch").mockResolvedValue(Response.json({ assets }));

  expect((await request()).headers.get("Location")).toBe(installer.browser_download_url);
});

test.each([
  ["no release", new Response(null, { status: 404 })],
  ["GitHub unavailable", new Response(null, { status: 503 })],
  ["ambiguous installers", Response.json({ assets: [file("Intel.dmg"), file("Arm.dmg")] })],
  ["incomplete upload", Response.json({ assets: [{ ...file("sleepless.dmg"), state: "starter" }] })],
])("uses the bundled DMG (%s)", async (_, release) => {
  spyOn(globalThis, "fetch").mockResolvedValue(release);
  const response = await request();

  expect(await response.text()).toBe("bundled installer");
  expect(response.headers.get("Cache-Control")).toBe("no-store");
});
