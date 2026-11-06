import { mkdir, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildSample } from "./sample.js";
import { generateSiteJpeg } from "./site-image.js";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const dir = resolve(root, "samples");
await mkdir(dir, { recursive: true });
const sample = buildSample(42);
await writeFile(resolve(dir, "cremorne-roomplan.json"), JSON.stringify(sample.structure, null, 2));
await writeFile(resolve(dir, "cremorne-meta.json"), JSON.stringify(sample.meta, null, 2));
await writeFile(resolve(dir, "cremorne-truth.json"), JSON.stringify(sample.truth, null, 2));
const jpeg = await generateSiteJpeg();
await writeFile(resolve(dir, "cremorne-nadir.jpg"), jpeg);
console.log(`Wrote samples to ${dir} (${jpeg.length} byte nadir photo)`);
