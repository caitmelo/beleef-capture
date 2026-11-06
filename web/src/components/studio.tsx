"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import {
  ROOM_SUGGESTIONS,
  applyEdit,
  renderFloorplanSvg,
  renderSiteSvg,
  sheetAspect,
  type Edit,
  type Floorplan,
  type PlanTemplate,
  type SitePlan,
} from "@beleef/processor";
import type { PublicScan } from "@/lib/scan-types";
import { confidenceLine } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
import { ExportMenu } from "@/components/export-menu";
import { ModelView } from "@/components/model-view";
import { PlanStage } from "@/components/plan-stage";

type Tab = "plan" | "model" | "site";

export function Studio({ initial, mode, tab }: { initial: PublicScan; mode: "view" | "review"; tab: Tab }) {
  const [scan, setScan] = useState(initial);
  const [selected, setSelected] = useState<{ id: string; kind: string } | null>(null);
  const [label, setLabel] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [cap, setCap] = useState(false);
  const [busy, setBusy] = useState(false);
  const [approveOpen, setApproveOpen] = useState(false);
  const [photoKey, setPhotoKey] = useState(0);
  const [template, setTemplate] = useState<PlanTemplate>(mode === "view" ? "ausrealty" : "beleef");
  const [includeSite, setIncludeSite] = useState(false);
  const [northUp, setNorthUp] = useState(mode === "view");
  const [street, setStreet] = useState<string | null>(null);
  const drag = useRef<{
    wallId: string;
    origin: number;
    horizontal: boolean;
    base: number;
    start: Floorplan;
    delta: number;
  } | null>(null);

  const plan = scan.floorplan;
  const locked = scan.status === "approved";

  useEffect(() => {
    const room = plan.rooms.find((item) => item.id === selected?.id);
    if (room) setLabel(room.labels[0] ?? "");
  }, [selected, plan.rooms]);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (mode !== "review" || locked || selected?.kind !== "wall") return;
      if (event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement) return;
      const wall = plan.walls.find((item) => item.id === selected.id);
      if (!wall) return;
      const a = plan.corners.find((corner) => corner.id === wall.a);
      const b = plan.corners.find((corner) => corner.id === wall.b);
      if (!a || !b) return;
      const horizontal = Math.abs(a.y - b.y) < Math.abs(a.x - b.x);
      const step = event.shiftKey ? 0.05 : 0.01;
      let delta = 0;
      if (horizontal && (event.key === "ArrowUp" || event.key === "ArrowDown")) delta = event.key === "ArrowDown" ? step : -step;
      if (!horizontal && (event.key === "ArrowLeft" || event.key === "ArrowRight")) delta = event.key === "ArrowRight" ? step : -step;
      if (!delta) return;
      event.preventDefault();
      void send({ type: "nudge-wall", wallId: wall.id, deltaM: delta });
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });

  async function commitNudge(wallId: string, delta: number, start: Floorplan) {
    setError(null);
    const response = await fetch(`/api/scans/${scan.id}/edit`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ edit: { type: "nudge-wall", wallId, deltaM: delta } satisfies Edit }),
    });
    const body = (await response.json()) as PublicScan & { error?: string };
    if (!response.ok) {
      setScan((current) => ({ ...current, floorplan: start }));
      setError(body.error || "The nudge was rejected.");
      if (/300 mm/i.test(body.error || "")) setCap(true);
      return;
    }
    setScan(body);
  }

  async function send(edit: Edit) {
    setError(null);
    setCap(false);
    const previous = scan;
    try {
      const optimistic = applyEdit(scan.floorplan, edit);
      setScan({ ...scan, floorplan: optimistic, editCount: scan.editCount + 1 });
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "That edit isn't allowed.");
      if (cause instanceof Error && /300 mm|as far/i.test(cause.message)) setCap(true);
      return;
    }
    const response = await fetch(`/api/scans/${scan.id}/edit`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ edit }),
    });
    const body = (await response.json()) as PublicScan & { error?: string };
    if (!response.ok) {
      setScan(previous);
      setError(body.error || "The review was rejected.");
      if (/300 mm/i.test(body.error || "")) setCap(true);
      return;
    }
    setScan(body);
  }

  async function undo() {
    setError(null);
    const response = await fetch(`/api/scans/${scan.id}/undo`, { method: "POST" });
    const body = (await response.json()) as PublicScan & { error?: string };
    if (!response.ok) {
      setError(body.error || "Nothing to undo.");
      return;
    }
    setScan(body);
    setCap(false);
  }

  async function approve() {
    setBusy(true);
    const response = await fetch(`/api/scans/${scan.id}/approve`, { method: "POST" });
    const body = (await response.json()) as PublicScan & { error?: string };
    setBusy(false);
    setApproveOpen(false);
    if (!response.ok) {
      setError(body.error || "Couldn't approve.");
      return;
    }
    setScan(body);
  }

  async function confirmFlag(flagId: string, choice: "primary" | "secondary") {
    setError(null);
    setBusy(true);
    const response = await fetch(`/api/scans/${scan.id}/site/confirm`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ flagId, choice }),
    });
    const body = (await response.json()) as PublicScan & { error?: string };
    setBusy(false);
    if (!response.ok) {
      setError(body.error || "Couldn't confirm that.");
      return;
    }
    setScan(body);
  }

  async function uploadDrone(id: string, file: File) {
    setBusy(true);
    setError(null);
    const data = new FormData();
    data.set("photo", file);
    data.set("source", "drone");
    const response = await fetch(`/api/scans/${id}/site`, { method: "POST", body: data });
    const body = (await response.json()) as PublicScan & { error?: string };
    setBusy(false);
    if (!response.ok) {
      setError(body.error || "Couldn't read that photo.");
      return;
    }
    setPhotoKey((value) => value + 1);
    setScan(body);
  }

  async function uploadSatellite(id: string) {
    setBusy(true);
    setError(null);
    const response = await fetch(`/api/scans/${id}/site`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ source: "satellite" }),
    });
    const body = (await response.json()) as PublicScan & { error?: string };
    setBusy(false);
    if (!response.ok) {
      setError(body.error || "Satellite didn't come back.");
      return;
    }
    setPhotoKey((value) => value + 1);
    setScan(body);
  }

  useEffect(() => {
    if (mode !== "view") return;
    let cancel = false;
    void fetch(`/api/scans/${initial.id}/street`)
      .then(async (response) => {
        if (!response.ok) return null;
        return (await response.json()) as { name?: string; runs?: string; label?: string };
      })
      .then((body) => {
        if (cancel || !body) return;
        if (body.name && body.runs) {
          setStreet(`${body.name} runs ${body.runs}. Pin: ${body.label ?? "the address"}.`);
          return;
        }
        if (body.label) setStreet(`Address pin: ${body.label}.`);
      })
      .catch(() => undefined);
    return () => {
      cancel = true;
    };
  }, [initial.id, mode]);

  const svg = renderFloorplanSvg(plan, {
    template: mode === "review" ? "beleef" : template,
    northUp: mode === "view" && northUp,
    showFixtures: mode === "review" ? "all" : "fixed",
    showFlags: true,
    selectedId: selected?.id,
  });
  const aspect = sheetAspect(plan, mode === "view" && northUp);

  const wall = selected?.kind === "wall" ? plan.walls.find((item) => item.id === selected.id) : undefined;
  const opening = selected?.kind === "opening" ? plan.openings.find((item) => item.id === selected.id) : undefined;
  const room = selected?.kind === "room" ? plan.rooms.find((item) => item.id === selected.id) : undefined;
  const fixture = selected?.kind === "fixture" ? plan.fixtures.find((item) => item.id === selected.id) : undefined;

  return (
    <div className="flex min-h-screen flex-col bg-white">
      <header className="flex flex-wrap items-center gap-x-6 gap-y-3 border-b border-black px-4 py-3 md:px-6">
        <Link href="/" className="font-serif text-2xl tracking-tight">
          Beleef
        </Link>
        <div className="min-w-0 flex-1">
          <p className="truncate text-sm font-medium">{plan.meta.addressLine1}</p>
          <p className="truncate text-xs text-neutral-600">{plan.meta.addressLine2}</p>
        </div>
        <p className="hidden text-xs tracking-wide text-neutral-700 lg:block">
          {confidenceLine(plan.summary.confidence, plan.summary.maxWallLengthError)}
        </p>
        <span className="border border-black px-2 py-1 text-[11px] tracking-[0.14em] uppercase">
          {scan.status === "approved" ? "Approved" : "Draft"}
        </span>
        <ExportMenu id={scan.id} hasSite={Boolean(scan.site)} template={mode === "view" ? template : "beleef"} northUp={mode === "view" && northUp} />
        {mode === "view" ? (
          <Link href={`/scans/${scan.id}/review`} className="inline-flex h-10 items-center border border-black px-4 text-sm hover:bg-neutral-100">
            Review
          </Link>
        ) : (
          <Link href={`/scans/${scan.id}`} className="inline-flex h-10 items-center px-2 text-sm underline-offset-4 hover:underline">
            Back to plan
          </Link>
        )}
      </header>

      {mode === "view" ? (
        <nav className="flex border-b border-neutral-200 px-4 md:px-6">
          {(
            [
              ["plan", "Floor plan"],
              ["model", "Model"],
              ["site", "Site plan"],
            ] as const
          ).map(([id, name]) => (
            <Link
              key={id}
              href={`/scans/${scan.id}?tab=${id}`}
              className={`border-b-2 px-3 py-3 text-sm ${tab === id ? "border-black" : "border-transparent text-neutral-500"}`}
            >
              {name}
            </Link>
          ))}
        </nav>
      ) : null}

      {mode === "view" ? (
        <div className="flex flex-col gap-3 border-b border-neutral-200 px-4 py-3 md:px-6">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs tracking-[0.14em] uppercase text-neutral-500">Template</span>
            {(
              [
                ["ausrealty", "Ausrealty"],
                ["stone", "Stone"],
              ] as const
            ).map(([id, name]) => (
              <button
                key={id}
                type="button"
                className={`h-10 border px-3 text-sm ${template === id ? "border-black bg-black text-white" : "border-black bg-white"}`}
                onClick={() => setTemplate(id)}
              >
                {name}
              </button>
            ))}
            <button
              type="button"
              className={`h-10 border px-3 text-sm ${includeSite ? "border-black bg-black text-white" : "border-black bg-white"}`}
              onClick={() => setIncludeSite((value) => !value)}
            >
              {includeSite ? "Site plan on" : "Site plan off"}
            </button>
            <button
              type="button"
              className={`h-10 border px-3 text-sm ${northUp ? "border-black bg-black text-white" : "border-black bg-white"}`}
              onClick={() => setNorthUp((value) => !value)}
            >
              {northUp ? "North up" : "North as scanned"}
            </button>
          </div>
          <p className="text-sm leading-6">
            {template === "ausrealty" ? "Ausrealty is the black and white sheet." : "Stone colours the rooms. The model tab is the Stone 3D isometric."}{" "}
            The sheet is {aspect}. North is {northUp ? "up the page" : `${plan.northClockwiseDeg.toFixed(0)}° from the top`}, from the scan
            {plan.meta.cameraFacingHeadingDeg != null ? " compass" : ""}. {street ?? "Looking up the street at this address."}
          </p>
        </div>
      ) : null}

      <div className="flex min-h-0 flex-1 flex-col lg:flex-row">
        <div className="relative flex min-h-[68vh] flex-1 flex-col lg:min-h-0">
          {mode === "review" || tab === "plan" ? (
            <div className={mode === "view" && tab === "plan" && includeSite ? "h-[42vh] shrink-0" : "min-h-[68vh] flex-1"}>
            <PlanStage
              viewKey={scan.id}
              svg={svg}
              onGesture={(gesture) => {
                if (gesture.phase === "down") {
                  setSelected(gesture.hit);
                  setCap(false);
                  if (mode === "review" && gesture.hit?.kind === "wall" && gesture.plan && !locked) {
                    const picked = plan.walls.find((item) => item.id === gesture.hit?.id);
                    const a = plan.corners.find((corner) => corner.id === picked?.a);
                    const b = plan.corners.find((corner) => corner.id === picked?.b);
                    if (picked && a && b) {
                      const horizontal = Math.abs(a.y - b.y) < Math.abs(a.x - b.x);
                      drag.current = {
                        wallId: picked.id,
                        origin: horizontal ? a.y : a.x,
                        horizontal,
                        base: horizontal ? a.baseY : a.baseX,
                        start: plan,
                        delta: 0,
                      };
                    }
                  }
                }
                if (gesture.phase === "move" && drag.current && gesture.plan) {
                  const target = drag.current.horizontal ? gesture.plan.y : gesture.plan.x;
                  let fromBase = target - drag.current.base;
                  if (Math.abs(fromBase) > 0.3) {
                    fromBase = Math.sign(fromBase) * 0.3;
                    setCap(true);
                  } else setCap(false);
                  const delta = drag.current.base + fromBase - drag.current.origin;
                  drag.current.delta = delta;
                  if (Math.abs(delta) < 0.0008) return;
                  try {
                    const next = applyEdit(drag.current.start, { type: "nudge-wall", wallId: drag.current.wallId, deltaM: delta });
                    setScan((current) => ({ ...current, floorplan: next }));
                  } catch (cause) {
                    setCap(true);
                    setError(cause instanceof Error ? cause.message : "That's as far as a nudge can go.");
                  }
                }
                if (gesture.phase === "up" && drag.current) {
                  const { delta, wallId, start } = drag.current;
                  drag.current = null;
                  if (Math.abs(delta) >= 0.001) void commitNudge(wallId, delta, start);
                }
              }}
            />
            </div>
          ) : null}
          {mode === "view" && tab === "model" ? (
            <div className="flex h-full min-h-[420px] flex-col">
              {template === "stone" ? <p className="border-b border-black px-4 py-2 text-xs tracking-[0.14em] uppercase">Stone 3D</p> : null}
              <ModelView key={`${scan.editCount}-${template}`} plan={plan} stone={template === "stone"} />
            </div>
          ) : null}
          {mode === "view" && tab === "plan" && includeSite ? (
            <div className="h-[42vh] shrink-0 border-t border-black">
              {scan.site ? (
                <PlanStage viewKey={`${scan.id}-sheet-site`} svg={renderSiteSvg(scan.site)} />
              ) : (
                <p className="p-6 text-sm">Turn on a site plan from the Site plan tab first. Drone photo or satellite both work.</p>
              )}
            </div>
          ) : null}
          {mode === "view" && tab === "site" ? (
            scan.site ? (
              <PlanStage viewKey={`${scan.id}-site-${photoKey}`} svg={renderSiteSvg(scan.site)} />
            ) : (
              <SiteSource
                busy={busy}
                address={[plan.meta.addressLine1, plan.meta.addressLine2].filter(Boolean).join(", ")}
                canSatellite={Boolean(plan.meta.addressLine1 && plan.meta.addressLine1 !== "Untitled scan")}
                active={null}
                onFile={(file) => void uploadDrone(scan.id, file)}
                onSatellite={() => void uploadSatellite(scan.id)}
              />
            )
          ) : null}
        </div>

        <aside className="w-full border-t border-black bg-white lg:w-[360px] lg:border-l lg:border-t-0">
          <div className="space-y-4 p-4 md:p-5">
            <p className="text-xs leading-5 text-neutral-700 lg:hidden">
              {confidenceLine(plan.summary.confidence, plan.summary.maxWallLengthError)}
            </p>
            <p className="text-sm leading-6">
              {plan.summary.beds} bed · {plan.summary.baths} bath · {plan.summary.internalArea.toFixed(1)} m² internal
            </p>
            {error ? <p className="border border-black px-3 py-2 text-sm">{error}</p> : null}
            {cap ? <p className="text-sm">That's as far as a nudge can go. The scan still owns the plan.</p> : null}

            {mode === "review" ? (
              <ReviewTools
                locked={locked}
                wall={wall}
                opening={opening}
                room={room}
                fixture={fixture}
                label={label}
                setLabel={setLabel}
                onEdit={(edit) => void send(edit)}
                onUndo={() => void undo()}
                onApprove={() => {
                  if (plan.flags.length) setApproveOpen(true);
                  else void approve();
                }}
              />
            ) : null}

            {mode === "view" && tab === "site" ? (
              <SiteFlags
                site={scan.site}
                hasPhoto={scan.hasPhoto}
                photoKey={photoKey}
                id={scan.id}
                busy={busy}
                address={[plan.meta.addressLine1, plan.meta.addressLine2].filter(Boolean).join(", ")}
                canSatellite={Boolean(plan.meta.addressLine1 && plan.meta.addressLine1 !== "Untitled scan")}
                onConfirm={confirmFlag}
                onFile={(file) => void uploadDrone(scan.id, file)}
                onSatellite={() => void uploadSatellite(scan.id)}
              />
            ) : null}

            {mode === "view" && tab !== "site" ? (
              <div className="space-y-3 text-sm leading-6 text-neutral-800">
                <p>Walls are straightened from the LiDAR scan. Fixed fixtures stay. Loose furniture stays off the listing plan.</p>
                {plan.flags.length ? (
                  <ul className="space-y-2 border-t border-neutral-200 pt-3">
                    {plan.flags.map((flag) => (
                      <li key={flag.id}>{flag.message}</li>
                    ))}
                  </ul>
                ) : (
                  <p>Nothing is flagged.</p>
                )}
              </div>
            ) : null}
          </div>
        </aside>
      </div>

      <Dialog open={approveOpen} onOpenChange={setApproveOpen}>
        <DialogContent>
          <DialogTitle>Approve with flags still open?</DialogTitle>
          <DialogDescription>
            {plan.flags.length} spot{plan.flags.length === 1 ? "" : "s"} still look uncertain. You can approve anyway. The scan stays the source of the plan.
          </DialogDescription>
          <div className="mt-5 flex gap-2">
            <Button onClick={() => void approve()} disabled={busy}>
              Approve
            </Button>
            <Button variant="outline" onClick={() => setApproveOpen(false)}>
              Keep reviewing
            </Button>
          </div>
        </DialogContent>
      </Dialog>
    </div>
  );
}

function ReviewTools({
  locked,
  wall,
  opening,
  room,
  fixture,
  label,
  setLabel,
  onEdit,
  onUndo,
  onApprove,
}: {
  locked: boolean;
  wall?: Floorplan["walls"][number];
  opening?: Floorplan["openings"][number];
  room?: Floorplan["rooms"][number];
  fixture?: Floorplan["fixtures"][number];
  label: string;
  setLabel: (value: string) => void;
  onEdit: (edit: Edit) => void;
  onUndo: () => void;
  onApprove: () => void;
}) {
  return (
    <div className="space-y-4">
      <p className="text-xs tracking-[0.16em] uppercase text-neutral-500">Review</p>
      <p className="text-sm leading-6">Rename a room, flip or slide a door or window, nudge a wall, or remove a stray object. You can't draw new walls.</p>
      {locked ? <p className="text-sm">Approved. Export it as it stands.</p> : null}
      {!locked && wall ? (
        <div className="space-y-2">
          <p className="text-sm">Nudge this wall. Drag it, or use the arrows. Limit 300 mm.</p>
          <div className="flex flex-wrap gap-2">
            {[-0.05, -0.01, 0.01, 0.05].map((delta) => (
              <Button key={delta} variant="outline" size="sm" onClick={() => onEdit({ type: "nudge-wall", wallId: wall.id, deltaM: delta })}>
                {delta > 0 ? "+" : ""}
                {Math.round(delta * 1000)} mm
              </Button>
            ))}
          </div>
        </div>
      ) : null}
      {!locked && opening ? (
        <div className="space-y-2">
          <p className="text-sm capitalize">{opening.kind}</p>
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" size="sm" onClick={() => onEdit({ type: "flip-opening", openingId: opening.id })}>
              Flip
            </Button>
            <Button variant="outline" size="sm" onClick={() => onEdit({ type: "move-opening", openingId: opening.id, offsetM: opening.offset - 0.05 })}>
              Slide −50 mm
            </Button>
            <Button variant="outline" size="sm" onClick={() => onEdit({ type: "move-opening", openingId: opening.id, offsetM: opening.offset + 0.05 })}>
              Slide +50 mm
            </Button>
          </div>
        </div>
      ) : null}
      {!locked && room ? (
        <div className="space-y-2">
          <label className="block text-xs tracking-[0.14em] uppercase text-neutral-500">
            Room label
            <input value={label} maxLength={32} onChange={(event) => setLabel(event.target.value)} className="mt-1 h-10 w-full border border-black px-3 text-sm tracking-normal text-black" />
          </label>
          <div className="flex flex-wrap gap-1">
            {ROOM_SUGGESTIONS.map((suggestion) => (
              <button key={suggestion} type="button" className="border border-neutral-300 px-2 py-1 text-xs hover:border-black" onClick={() => setLabel(suggestion)}>
                {suggestion}
              </button>
            ))}
          </div>
          <Button size="sm" onClick={() => onEdit({ type: "rename-room", roomId: room.id, label })}>
            Rename
          </Button>
        </div>
      ) : null}
      {!locked && fixture ? (
        <div className="space-y-2">
          <p className="text-sm capitalize">{fixture.category}{fixture.stray ? " · stray" : ""}</p>
          <Button variant="outline" size="sm" onClick={() => onEdit({ type: "delete-fixture", fixtureId: fixture.id })}>
            Remove object
          </Button>
        </div>
      ) : null}
      {!locked && !wall && !opening && !room && !fixture ? <p className="text-sm text-neutral-600">Select a room, a wall, a door, or an object.</p> : null}
      <div className="flex flex-wrap gap-2 border-t border-neutral-200 pt-4">
        <Button variant="outline" onClick={onUndo} disabled={locked}>
          Undo
        </Button>
        <Button onClick={onApprove} disabled={locked}>
          {locked ? "Approved" : "Approve"}
        </Button>
      </div>
    </div>
  );
}

function SiteSource({
  busy,
  address,
  canSatellite,
  active,
  onFile,
  onSatellite,
  compact = false,
}: {
  busy: boolean;
  address: string;
  canSatellite: boolean;
  active: "drone" | "satellite" | null;
  onFile: (file: File) => void;
  onSatellite: () => void;
  compact?: boolean;
}) {
  return (
    <div className={compact ? "space-y-3" : "flex h-full min-h-[420px] items-center justify-center p-4 md:p-6"}>
      <div className={compact ? "space-y-3" : "w-full max-w-lg space-y-4"}>
        {compact ? null : (
          <div>
            <p className="font-serif text-3xl">Site plan</p>
            <p className="mt-3 text-sm leading-6">
              The house is the LiDAR scan. Choose how to draw the lot around it.
            </p>
          </div>
        )}
        <div className="grid gap-3 sm:grid-cols-2">
          <form
            className={`border p-3 ${active === "drone" ? "border-black" : "border-neutral-300"}`}
            onSubmit={(event) => {
              event.preventDefault();
              const file = new FormData(event.currentTarget).get("photo");
              if (file instanceof File && file.size) onFile(file);
            }}
          >
            <p className="text-sm font-medium">Drone photo upload</p>
            <p className="mt-1 text-xs leading-5 text-neutral-600">
              A straight-down photo. The lot, patio, shed and pool are traced from the picture and scaled to the scan.
            </p>
            <input name="photo" type="file" accept="image/jpeg,image/png,image/*" className="mt-3 block w-full text-xs" />
            <Button className="mt-3 w-full" type="submit" disabled={busy} variant={active === "drone" ? "default" : "outline"}>
              {busy ? "Working…" : "Use this photo"}
            </Button>
          </form>
          <div className={`border p-3 ${active === "satellite" ? "border-black" : "border-neutral-300"}`}>
            <p className="text-sm font-medium">Satellite</p>
            <p className="mt-1 text-xs leading-5 text-neutral-600">
              Aerial imagery for this address, checked against the scan and the lot boundary. Covered patios and sheds need one confirm tap.
            </p>
            <p className="mt-2 text-xs leading-5">{address}</p>
            <Button className="mt-3 w-full" type="button" disabled={busy || !canSatellite} variant={active === "satellite" ? "default" : "outline"} onClick={onSatellite}>
              {busy ? "Working…" : "Use satellite"}
            </Button>
            {canSatellite ? null : <p className="mt-2 text-xs">Add a street address on the scan first.</p>}
          </div>
        </div>
      </div>
    </div>
  );
}

function SiteFlags({
  site,
  hasPhoto,
  photoKey,
  id,
  busy,
  address,
  canSatellite,
  onConfirm,
  onFile,
  onSatellite,
}: {
  site: SitePlan | null;
  hasPhoto: boolean;
  photoKey: number;
  id: string;
  busy: boolean;
  address: string;
  canSatellite: boolean;
  onConfirm: (flagId: string, choice: "primary" | "secondary") => void;
  onFile: (file: File) => void;
  onSatellite: () => void;
}) {
  if (!site) return <p className="text-sm leading-6">Pick a source on the left. The house stays the scan.</p>;
  const pending = site.flags.filter((flag) => flag.status === "pending");
  const source = site.source ?? "drone";
  return (
    <div className="space-y-4">
      <SiteSource
        compact
        busy={busy}
        address={address}
        canSatellite={canSatellite}
        active={source}
        onFile={onFile}
        onSatellite={onSatellite}
      />
      {hasPhoto ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={`/api/scans/${id}/photo?v=${photoKey}`}
          alt={source === "satellite" ? "Satellite image of the lot" : "Top-down drone photo of the lot"}
          className="max-h-44 w-full border border-black object-cover"
        />
      ) : null}
      <p className="text-sm leading-6">
        Lot {site.lotArea.toFixed(0)} m² · site coverage {Math.round(site.siteCoverage * 100)}% ·{" "}
        {source === "satellite"
          ? "satellite, checked against the scan"
          : site.scaleSource === "lidar-footprint"
            ? "scaled to the scan"
            : "scaled from drone GPS"}
      </p>
      {source === "satellite" ? (
        <ul className="space-y-1 text-sm leading-6">
          {(site.notes ?? []).slice(0, 3).map((note) => (
            <li key={note}>{note}</li>
          ))}
        </ul>
      ) : null}
      {site.ready ? <p className="text-sm">Ready to export. Both checks are done.</p> : null}
      {pending.length === 0 && !site.ready ? <p className="text-sm">Nothing left to confirm.</p> : null}
      {site.flags.map((flag) => (
        <div key={flag.id} className="border border-black p-3">
          <p className="text-xs tracking-[0.16em] uppercase">{flag.title}</p>
          <p className="mt-2 text-sm leading-6">{flag.detail}</p>
          {flag.status === "pending" ? (
            flag.kind === "feature" ? (
              <div className="mt-3">
                <Button size="sm" disabled={busy} onClick={() => onConfirm(flag.id, "primary")}>
                  Confirm
                </Button>
              </div>
            ) : (
              <div className="mt-3 flex flex-wrap gap-2">
                <Button size="sm" disabled={busy} onClick={() => onConfirm(flag.id, "primary")}>
                  {flag.kind === "scale" ? "Keep scan scale" : "Count as a tree"}
                </Button>
                <Button size="sm" variant="outline" disabled={busy} onClick={() => onConfirm(flag.id, "secondary")}>
                  {flag.kind === "scale" ? "Use GPS scale" : "Not a tree"}
                </Button>
              </div>
            )
          ) : (
            <p className="mt-3 text-xs tracking-[0.14em] uppercase text-neutral-500">
              {flag.status === "confirmed" ? "Confirmed" : "Changed"}
            </p>
          )}
        </div>
      ))}
    </div>
  );
}
