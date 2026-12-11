import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

export default defineConfig({
  site: "http://sleepless.hostleaf.cloud/",
  trailingSlash: "always",
  integrations: [sitemap()],
  devToolbar: { enabled: false },
});
