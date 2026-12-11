import { ELEMENT_NODE, parse, renderSync, type DocumentNode } from "ultrahtml";

interface Entry {
  id: string;
  title: string;
  html: string;
}

interface Release {
  id: string;
  date: string;
  entries: Entry[];
}

// Group Astro's rendered Markdown without re-parsing inline links, code or lists.
export function readChangelog(html: string) {
  const document: DocumentNode = parse(html);
  const releases: Release[] = [];
  let introduction = "";
  let release: Release | undefined;
  let entry: Entry | undefined;

  for (const node of document.children) {
    if (node.type === ELEMENT_NODE && node.name === "h1") continue;
    if (node.type === ELEMENT_NODE && node.name === "h2") {
      release = { id: node.attributes.id, date: node.children.map(renderSync).join(""), entries: [] };
      releases.push(release);
      entry = undefined;
    } else if (!release) {
      introduction += renderSync(node);
    } else if (node.type === ELEMENT_NODE && node.name === "h3") {
      entry = { id: node.attributes.id, title: node.children.map(renderSync).join(""), html: "" };
      release.entries.push(entry);
    } else {
      const block = renderSync(node);
      if (!block.trim()) continue;
      if (!entry) {
        entry = { id: "", title: "", html: "" };
        release.entries.push(entry);
      }
      entry.html += block;
    }
  }

  return { introduction: introduction.trim(), releases };
}

const previews = new Map<string, "battery" | "hourglass" | "cup">([
  ["low-battery-cutoff", "battery"],
  ["sleep-timers-and-presets", "hourglass"],
  ["menu-bar-widget-and-control-center", "cup"],
]);

export function entryStyle(id: string) {
  const art = previews.get(id);
  if (art || /^(new|feature|add|added)\b/.test(id)) return { art, label: "Feature" };
  if (/^(fix|fixed|fixes|bugfix)\b/.test(id)) return { art, label: "Fix" };
  if (/^(improve|improved|improvements?|enhance|enhanced|enhancements?)\b/.test(id)) return { art, label: "Improvement" };
  return { art, label: "Update" };
}
