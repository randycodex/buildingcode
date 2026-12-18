import { readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";

const pages = {
  web: {
    title: "Per Codes Workspace — NYC Code Research on the Web",
    description: "Compare NYC codes in Reader, search across editions, check citations and prepare project reports in the web workspace.",
  },
  iphone: {
    title: "Per Codes on iPhone — NYC Codes on Site",
    description: "Review project details, read NYC codes, check calculations and take field notes on iPhone.",
  },
};

// Use the homepage as the shared shell for local HTTP and static deployments.
export async function renderPlatformPage(home, name) {
  const { title, description } = pages[name];
  const content = await readFile(new URL(name + ".html", import.meta.url), "utf8");
  return home
    .replace(/<title>.*?<\/title>/, `<title>${title}</title>`)
    .replace(/(property="og:title" content=")[^"]+"/, `$1${title}"`)
    .replace(/((?:name="description"|property="og:description") content=")[^"]+"/g, `$1${description}"`)
    .replaceAll('"https://per.codes/"', `"https://per.codes/${name}"`)
    .replace(/(<main class="vertical" id="main">)[\s\S]*?<\/main>/, (_, start) => `${start}\n${content}</main>`);
}

export async function buildPlatformPages(output) {
  const home = await readFile(join(output, "home.html"), "utf8");
  await Promise.all(Object.keys(pages).map(async name => {
    await writeFile(join(output, name + ".html"), await renderPlatformPage(home, name));
  }));
}
