import { createServer } from "node:http";
import { createReadStream, existsSync } from "node:fs";
import { readFileSync } from "node:fs";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import puppeteer from "puppeteer-core";
import type { Floorplan } from "./types.js";

const html = readFileSync(new URL("./stone3d-view.html", import.meta.url), "utf8");
const threeRoot = new URL("../node_modules/three/", import.meta.url);
const modelRoot = new URL("../assets/cc0/", import.meta.url);
const cutoutRoot = new URL("../assets/cutouts/", import.meta.url);

function contentType(pathname: string) {
  if (pathname.endsWith(".js")) return "text/javascript";
  if (pathname.endsWith(".gltf")) return "model/gltf+json";
  if (pathname.endsWith(".jpg") || pathname.endsWith(".jpeg")) return "image/jpeg";
  if (pathname.endsWith(".png")) return "image/png";
  if (pathname.endsWith(".bin")) return "application/octet-stream";
  return "application/octet-stream";
}

function planPayload(plan: Floorplan) {
  return {
    corners: plan.corners.map((c) => ({ id: c.id, x: c.x, y: c.y })),
    walls: plan.walls.map((w) => ({ id: w.id, a: w.a, b: w.b })),
    openings: plan.openings.map((o) => ({
      wallId: o.wallId,
      kind: o.kind,
      offset: o.offset,
      width: o.width,
    })),
    rooms: plan.rooms.map((r) => ({
      labels: r.labels,
      categories: r.categories,
      cornerIds: r.cornerIds,
      width: r.width,
      depth: r.depth,
    })),
  };
}

export async function renderStone3dView(plan: Floorplan): Promise<Buffer & { labels?: unknown }> {
  const payload = JSON.stringify(planPayload(plan));
  const server = createServer((req, res) => {
    const url = req.url || "/";
    if (url.startsWith("/plan.json")) {
      res.setHeader("content-type", "application/json");
      res.end(payload);
      return;
    }
    if (url.startsWith("/three/") || url.startsWith("/models/") || url.startsWith("/cutouts/")) {
      const models = url.startsWith("/models/");
      const cutouts = url.startsWith("/cutouts/");
      const root = cutouts ? cutoutRoot : models ? modelRoot : threeRoot;
      const prefix = cutouts ? "/cutouts/" : models ? "/models/" : "/three/";
      const rel = decodeURIComponent(url.slice(prefix.length).split("?")[0]);
      const file = new URL(rel, root);
      if (!file.pathname.startsWith(root.pathname) || !existsSync(file)) {
        res.statusCode = 404;
        res.end("missing");
        return;
      }
      res.setHeader("content-type", contentType(file.pathname));
      createReadStream(file).pipe(res);
      return;
    }
    res.setHeader("content-type", "text/html");
    res.end(html);
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const address = server.address();
  if (!address || typeof address === "string") throw new Error("no port");
  const pageUrl = `http://127.0.0.1:${address.port}/`;
  const dir = await mkdtemp(join(tmpdir(), "stone3d-"));
  const browser = await puppeteer.launch({
    executablePath: "/usr/bin/google-chrome",
    headless: true,
    args: [
      "--no-sandbox",
      `--user-data-dir=${dir}/chrome-profile`,
      "--use-gl=angle",
      "--use-angle=swiftshader",
      "--hide-scrollbars",
      "--force-device-scale-factor=1",
    ],
  });
  try {
    const page = await browser.newPage();
    page.on("pageerror", (err) => console.error("stone3d pageerror", err));
    page.on("console", (msg) => {
      if (msg.type() === "error") console.error("stone3d console", msg.text());
    });
    await page.setViewport({ width: 2600, height: 1800, deviceScaleFactor: 1 });
    await page.goto(pageUrl, { waitUntil: "domcontentloaded", timeout: 30000 });
    await page.waitForFunction("window.__ready === true", { timeout: 90000 });
    const labels = await page.evaluate(() => (window as unknown as { __labels?: unknown }).__labels ?? []);
    const dataUrl = await page.$eval("canvas", (canvas) => (canvas as HTMLCanvasElement).toDataURL("image/png"));
    const png = Buffer.from(dataUrl.slice(dataUrl.indexOf(",") + 1), "base64") as Buffer & { labels?: unknown };
    if (png.length < 8000) throw new Error("stone 3d render was empty");
    png.labels = labels;
    return png;
  } finally {
    await browser.close();
    server.close();
    await rm(dir, { recursive: true, force: true });
  }
}
