import starlight from "@astrojs/starlight";
import { defineConfig } from "astro/config";

const page = (slug) => `docs/${slug}`;

export default defineConfig({
  site: "https://peek.dinoai.fun",
  output: "static",
  compressHTML: true,
  devToolbar: { enabled: false },
  integrations: [
    starlight({
      title: "Peek",
      favicon: "/favicon.png",
      logo: { src: "./src/assets/mark.png", alt: "" },
      defaultLocale: "root",
      locales: { root: { label: "简体中文", lang: "zh-CN" } },
      customCss: ["./src/styles/docs.css"],
      social: [{ icon: "github", label: "GitHub", href: "https://github.com/ryzencool/peek" }],
      expressiveCode: { defaultProps: { frame: "none" } },
      lastUpdated: false,
      disable404Route: true,
      sidebar: [
        { label: "开始", items: ["docs", page("guide/run"), page("guide/tile")] },
        { label: "查问题", items: [page("guide/history"), page("guide/draw")] },
        { label: "Agent", items: [page("guide/agents"), page("guide/prompts")] },
        { label: "参考", items: [page("reference/commands"), page("reference/shortcuts"), page("reference/settings"), page("reference/trouble")] },
      ],
    }),
  ],
});
