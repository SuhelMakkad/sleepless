import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

export default defineConfig({
  site: "https://sleepless.hostleaf.cloud/",
  trailingSlash: "always",
  integrations: [sitemap()],
  devToolbar: { enabled: false },
});
