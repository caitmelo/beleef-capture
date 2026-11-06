import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import {
  applyEdit,
  buildSample,
  confirmSiteFlag,
  processScan,
  type Edit,
  type Floorplan,
  type SitePlan,
} from "@beleef/processor";
import { PlanError } from "@beleef/processor";
import { loadProcessorNode } from "@/lib/processor-node";
import type { PublicScan, ScanStatus } from "@/lib/scan-types";

export type { PublicScan, ScanStatus } from "@/lib/scan-types";

export type ScanRecord = {
  id: string;
  createdAt: string;
  status: ScanStatus;
  approvedAt?: string;
  floorplan: Floorplan;
  original: Floorplan;
  edits: Edit[];
  site: SitePlan | null;
};

const root = path.join(process.cwd(), "data", "scans");
const SAMPLE_ID = "cremorne-42";

let chain: Promise<unknown> = Promise.resolve();

function lock<T>(fn: () => Promise<T>): Promise<T> {
  const run = chain.then(fn, fn);
  chain = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
}

function publish(record: ScanRecord, hasPhoto: boolean): PublicScan {
  return {
    id: record.id,
    createdAt: record.createdAt,
    status: record.status,
    approvedAt: record.approvedAt,
    floorplan: record.floorplan,
    site: record.site,
    editCount: record.edits.length,
    hasPhoto,
  };
}

async function photoPath(id: string) {
  return path.join(root, id, "nadir.jpg");
}

async function hasPhoto(id: string) {
  try {
    await readFile(await photoPath(id));
    return true;
  } catch {
    return false;
  }
}

async function readRecord(id: string): Promise<ScanRecord | null> {
  try {
    const raw = await readFile(path.join(root, id, "record.json"), "utf8");
    return JSON.parse(raw) as ScanRecord;
  } catch {
    return null;
  }
}

async function writeRecord(record: ScanRecord) {
  const dir = path.join(root, record.id);
  await mkdir(dir, { recursive: true });
  await writeFile(path.join(dir, "record.json"), JSON.stringify(record));
}

function footprintOf(plan: Floorplan) {
  const width = plan.bounds.maxX - plan.bounds.minX;
  const depth = plan.bounds.maxY - plan.bounds.minY;
  return { width, depth };
}

async function buildSampleRecord(): Promise<{ record: ScanRecord; jpeg: Buffer }> {
  const sample = buildSample(42);
  const floorplan = processScan(sample.structure, sample.meta);
  const node = await loadProcessorNode();
  const jpeg = await node.generateSiteJpeg();
  const site = await node.detectSiteFromJpeg(jpeg, {
    footprint: footprintOf(floorplan),
    eavesM: 0.4,
    meta: floorplan.meta,
  });
  const record: ScanRecord = {
    id: SAMPLE_ID,
    createdAt: sample.meta.capturedAt ?? new Date().toISOString(),
    status: "draft",
    floorplan,
    original: structuredClone(floorplan),
    edits: [],
    site,
  };
  return { record, jpeg };
}

export async function ensureSeed() {
  return lock(async () => {
    const existing = await readRecord(SAMPLE_ID);
    if (existing) return existing;
    const { record, jpeg } = await buildSampleRecord();
    await writeRecord(record);
    await writeFile(await photoPath(record.id), jpeg);
    return record;
  });
}

export async function listScans(): Promise<PublicScan[]> {
  await ensureSeed();
  const record = await readRecord(SAMPLE_ID);
  const scans: PublicScan[] = [];
  if (record) scans.push(publish(record, await hasPhoto(record.id)));
  const { readdir } = await import("node:fs/promises");
  let names: string[] = [];
  try {
    names = await readdir(root);
  } catch {
    names = [];
  }
  for (const name of names) {
    if (name === SAMPLE_ID) continue;
    const recordN = await readRecord(name);
    if (recordN) scans.push(publish(recordN, await hasPhoto(name)));
  }
  scans.sort((a, b) => (a.createdAt < b.createdAt ? 1 : -1));
  return scans;
}

export async function getScan(id: string): Promise<PublicScan | null> {
  await ensureSeed();
  const record = await readRecord(id);
  if (!record) return null;
  return publish(record, await hasPhoto(id));
}

export async function createScan(capture: unknown, meta: { addressLine1?: string; addressLine2?: string }) {
  return lock(async () => {
    const floorplan = processScan(capture, {
      addressLine1: meta.addressLine1?.trim() || "Untitled scan",
      addressLine2: meta.addressLine2?.trim() || "",
      agencyName: "Beleef",
      logoText: "Beleef",
      captureMethod: "roomplan-lidar",
    });
    const id = `scan-${Math.random().toString(36).slice(2, 8)}`;
    const record: ScanRecord = {
      id,
      createdAt: new Date().toISOString(),
      status: "draft",
      floorplan,
      original: structuredClone(floorplan),
      edits: [],
      site: null,
    };
    await writeRecord(record);
    return publish(record, false);
  });
}

export async function editScan(id: string, edit: Edit) {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record) throw new PlanError("That scan isn't on file.");
    if (record.status === "approved") throw new PlanError("This plan is approved. It stays as exported.");
    record.floorplan = applyEdit(record.floorplan, edit);
    record.edits.push(edit);
    await writeRecord(record);
    return publish(record, await hasPhoto(id));
  });
}

export async function undoScan(id: string) {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record) throw new PlanError("That scan isn't on file.");
    if (record.status === "approved") throw new PlanError("This plan is approved. It stays as exported.");
    record.edits.pop();
    let plan = structuredClone(record.original) as Floorplan;
    for (const edit of record.edits) plan = applyEdit(plan, edit);
    record.floorplan = plan;
    await writeRecord(record);
    return publish(record, await hasPhoto(id));
  });
}

export async function approveScan(id: string) {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record) throw new PlanError("That scan isn't on file.");
    record.status = "approved";
    record.approvedAt = new Date().toISOString();
    await writeRecord(record);
    return publish(record, await hasPhoto(id));
  });
}

export async function attachSite(id: string, jpeg: Buffer) {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record) throw new PlanError("That scan isn't on file.");
    const node = await loadProcessorNode();
    const site = await node.detectSiteFromJpeg(jpeg, {
      footprint: footprintOf(record.floorplan),
      eavesM: 0.4,
      meta: { ...record.floorplan.meta, level: "Site", captureMethod: "drone-nadir" },
    });
    record.site = site;
    await writeRecord(record);
    await writeFile(await photoPath(id), jpeg);
    return publish(record, true);
  });
}

export async function attachSatellite(id: string) {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record) throw new PlanError("That scan isn't on file.");
    const address = [record.floorplan.meta.addressLine1, record.floorplan.meta.addressLine2].filter(Boolean).join(", ");
    const node = await loadProcessorNode();
    const { plan, jpeg } = await node.buildSatelliteSite({
      address,
      footprint: footprintOf(record.floorplan),
      northClockwiseDeg: record.floorplan.northClockwiseDeg,
      meta: { ...record.floorplan.meta, level: "Site" },
    });
    record.site = plan;
    await writeRecord(record);
    await writeFile(await photoPath(id), jpeg);
    return publish(record, true);
  });
}

export async function confirmSite(id: string, flagId: string, choice: "primary" | "secondary") {
  return lock(async () => {
    const record = await readRecord(id);
    if (!record?.site) throw new PlanError("Upload a top-down photo first.");
    record.site = confirmSiteFlag(record.site, flagId, choice);
    await writeRecord(record);
    return publish(record, await hasPhoto(id));
  });
}

export async function readPhoto(id: string) {
  await ensureSeed();
  try {
    return await readFile(await photoPath(id));
  } catch {
    return null;
  }
}

export async function readPrivate(id: string) {
  await ensureSeed();
  return readRecord(id);
}
