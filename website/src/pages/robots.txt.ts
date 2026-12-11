import type { APIRoute } from "astro";

export const GET: APIRoute = ({ site }) => {
  const sitemap = new URL("sitemap-index.xml", site);
  const rules = `User-agent: *\nAllow: /\n\nSitemap: ${sitemap}\n`;

  return new Response(rules, {
    headers: { "Content-Type": "text/plain; charset=utf-8" },
  });
};
