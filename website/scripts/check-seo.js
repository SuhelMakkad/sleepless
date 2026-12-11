// Check the static files that ship to Pages, without executing any client scripts.
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { parse } from "ultrahtml";
import { querySelectorAll } from "ultrahtml/selector";
import config from "../astro.config.mjs";
import { changelogPath, guidePath } from "../src/project";

const url = path => new URL(path, config.site).href;
const read = path => readFileSync("dist" + path, "utf8");
const routes = new Map([
  ["/", ["app", "features", "playground", "install"]],
  [guidePath, ["check-sleep", "timer-and-battery", "timer-ended", "quit-and-restart"]],
  [changelogPath, ["changelog"]],
]);

const robots = read("/robots.txt");
assert.match(robots, /^User-agent: \*\s+Allow: \/\s*$/m);
assert(robots.includes("Sitemap: " + url("/sitemap-index.xml")));
const locations = path => querySelectorAll(parse(read(path)), "loc").map(node => node.children[0].value);
const sitemap = locations("/sitemap-index.xml").flatMap(loc => locations(new URL(loc).pathname));
const titles = new Set();
const descriptions = new Set();

for (const [path, anchors] of routes) {
  const page = parse(read(path + "index.html"));
  const all = selector => querySelectorAll(page, selector);
  function one(selector) {
    const results = all(selector);
    assert.equal(results.length, 1, path + " needs one " + selector);
    return results[0];
  }

  assert(sitemap.includes(url(path)), path + " missing from sitemap");
  assert.equal(one('link[rel="canonical"]').attributes.href, url(path));
  assert.equal(one('meta[property="og:url"]').attributes.content, url(path));
  const preview = new URL(one('meta[property="og:image"]').attributes.content);
  assert(existsSync("dist" + preview.pathname), "Missing preview " + preview.href);
  for (const { attributes } of all("meta[name]")) {
    if (/^(robots|googlebot|bingbot)$/i.test(attributes.name)) {
      assert.doesNotMatch(attributes.content, /\b(noindex|none|nosnippet|nofollow)\b/i);
    }
  }

  const title = one("title").children[0]?.value.trim();
  const description = one('meta[name="description"]').attributes.content.trim();
  assert(title && !titles.has(title), path + " needs a unique title");
  assert(description && !descriptions.has(description), path + " needs a unique description");
  titles.add(title);
  descriptions.add(description);
  assert(one("h1").children.length, path + " needs a heading");
  assert(all("main p").length, path + " needs readable content before JavaScript runs");
  for (const id of anchors) one('[id="' + id + '"]');
  for (const href of [guidePath, changelogPath]) {
    assert(all('a[href="' + href + '"]').length, path + " needs a link to " + href);
  }

  const data = JSON.parse(one('script[type="application/ld+json"]').children[0].value);
  if (path === "/") {
    const app = data["@graph"].find(node => node["@type"] === "SoftwareApplication");
    assert.equal(app.url, url("/"));
    assert.equal(app["@id"], url("/#app"));
    assert(data["@graph"].some(node => node["@type"] === "WebSite" && node["@id"] === url("/#website")));
    assert.equal(app.softwareHelp["@id"], url(guidePath));
    assert.equal(app.downloadUrl, url("/downloads/sleepless.dmg"));
  } else {
    assert.equal(data.url, url(path));
    assert.equal(data.about["@id"], url("/#app"));
  }
}
console.log("Verified metadata, structured data, crawl rules and navigation on all three pages.");
