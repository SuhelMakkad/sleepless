import { expect, test } from "bun:test";
import { entryStyle, readChangelog } from "../src/changelog";

test("groups changes by date and keeps Astro's heading IDs and inline markup", () => {
  const notes = '<p>See <a href="/guide/">the guide</a>.</p><ul><li><code>pmset</code></li></ul>';
  const { introduction, releases } = readChangelog([
    '<h1 id="changelog">Changelog</h1>',
    '<p>Release notes</p>',
    '<h2 id="today">Today</h2>',
    '<h3 id="new-controls">New <em>controls</em></h3>',
    notes,
    '<h3 id="fixed-clock">Fixed clock</h3>',
    '<p>Local time.</p>',
    '<h2 id="yesterday">Yesterday</h2>',
    '<h3 id="new-controls-1">New controls</h3>',
    '<p>First version.</p>',
  ].join("\n"));

  expect(introduction).toBe("<p>Release notes</p>");
  expect(releases.map(release => release.id)).toEqual(["today", "yesterday"]);
  expect(releases[0].entries.map(entry => entry.id)).toEqual(["new-controls", "fixed-clock"]);
  expect(releases[0].entries[0].title).toBe("New <em>controls</em>");
  expect(releases[0].entries[0].html.trim()).toBe(notes);
  expect(releases[1].entries).toEqual([
    { id: "new-controls-1", title: "New controls", html: "<p>First version.</p>" },
  ]);
});

test("a release without a subheading still shows all of its notes", () => {
  const body = "<p>First paragraph</p><p>Second paragraph</p>";
  const { releases } = readChangelog('<h2 id="today">Today</h2>' + body);
  expect(releases[0].entries).toEqual([{ id: "", title: "", html: body }]);
});

test("previews are specific to their release and other entries get a label", () => {
  expect(entryStyle("low-battery-cutoff").art).toBe("battery");
  expect(entryStyle("sleep-timers-and-presets").art).toBe("hourglass");
  expect(entryStyle("menu-bar-widget-and-control-center").art).toBe("cup");
  expect(entryStyle("added-presets").label).toBe("Feature");
  expect(entryStyle("fixed-timer").label).toBe("Fix");
  expect(entryStyle("improved-menu").label).toBe("Improvement");
  expect(entryStyle("other-changes")).toEqual({ label: "Update", art: undefined });
});
