"use client";

import Link from "next/link";
import { useEffect, useMemo, useState, type ReactNode } from "react";
import { coachPhrase, renderFloorplanSvg, roomPoints, type CoachReading, type Floorplan } from "@beleef/processor";

type Screen = "home" | "scan" | "review" | "address" | "templates" | "saved";

const READINGS: { id: string; label: string; reading: CoachReading }[] = [
  { id: "move", label: "Move iPhone to start", reading: { speedMps: 0, hasMoved: false, wallCount: 0, maxWallHeightM: 0, openEndpoints: 0, elapsedSec: 1, cameraRiseM: 0, sawStairs: false, instructionSlowDown: false } },
  { id: "slow", label: "Slow down", reading: { speedMps: 1.1, hasMoved: true, wallCount: 6, maxWallHeightM: 2.4, openEndpoints: 0, elapsedSec: 6, cameraRiseM: 0, sawStairs: false, instructionSlowDown: false } },
  { id: "ceiling", label: "Point at the ceiling corner", reading: { speedMps: 0.2, hasMoved: true, wallCount: 6, maxWallHeightM: 1.7, openEndpoints: 0, elapsedSec: 5, cameraRiseM: 0, sawStairs: false, instructionSlowDown: false } },
  { id: "edge", label: "Walk the edge of the room", reading: { speedMps: 0.3, hasMoved: true, wallCount: 8, maxWallHeightM: 2.45, openEndpoints: 0, elapsedSec: 14, cameraRiseM: 0, sawStairs: false, instructionSlowDown: false } },
  { id: "missed", label: "You missed this wall", reading: { speedMps: 0.2, hasMoved: true, wallCount: 8, maxWallHeightM: 2.45, openEndpoints: 2, elapsedSec: 12, cameraRiseM: 0, sawStairs: false, instructionSlowDown: false } },
  { id: "stairs", label: "Stairs", reading: { speedMps: 0.3, hasMoved: true, wallCount: 8, maxWallHeightM: 2.45, openEndpoints: 0, elapsedSec: 20, cameraRiseM: 0.8, sawStairs: true, instructionSlowDown: false } },
];

export function CaptureRehearsal({
  plan,
  address,
  initialScreen = "home",
}: {
  plan: Floorplan | null;
  address: string;
  initialScreen?: Screen;
}) {
  const [screen, setScreen] = useState<Screen>(initialScreen);
  const [readingId, setReadingId] = useState("move");
  const [show3D, setShow3D] = useState(true);
  const [ausrealty, setAusrealty] = useState(true);
  const [stone, setStone] = useState(true);
  const [plan2d, setPlan2d] = useState(true);
  const [model3d, setModel3d] = useState(true);
  const [elapsed, setElapsed] = useState(0);
  const [confirmed, setConfirmed] = useState(false);
  const [confirmLive, setConfirmLive] = useState(false);
  const [pin, setPin] = useState<{ lat: number; lon: number; label: string } | null>(null);

  const reading = READINGS.find((item) => item.id === readingId)?.reading ?? READINGS[0].reading;
  const phrase = coachPhrase(reading, null, elapsed).phrase;

  useEffect(() => {
    if (screen !== "address") {
      setConfirmLive(false);
      return;
    }
    const timer = window.setTimeout(() => setConfirmLive(true), 700);
    return () => window.clearTimeout(timer);
  }, [screen]);

  useEffect(() => {
    if (screen !== "scan") return;
    const timer = window.setInterval(() => setElapsed((value) => value + 1), 1000);
    return () => window.clearInterval(timer);
  }, [screen]);

  useEffect(() => {
    let cancel = false;
    void fetch("/api/scans/cremorne-42/street")
      .then(async (response) => (response.ok ? response.json() : null))
      .then((body: { lat?: number; lon?: number; label?: string } | null) => {
        if (cancel || !body?.lat || !body.lon) return;
        setPin({ lat: body.lat, lon: body.lon, label: body.label || address });
      })
      .catch(() => undefined);
    return () => {
      cancel = true;
    };
  }, [address]);

  const map = useMemo(() => (plan ? reviewMarkup(plan) : ""), [plan]);

  return (
    <main className="min-h-screen bg-neutral-100 text-black">
      <header className="flex items-center justify-between border-b border-black bg-white px-4 py-3">
        <Link href="/" className="font-serif text-2xl">
          Beleef
        </Link>
        <p className="max-w-xl text-right text-xs leading-5 text-neutral-600">
          Beleef Capture screens. The TestFlight app uses this layout on the phone. This browser has no LiDAR camera, so the coach follows the scan rules and the map is the Cremorne plan.
        </p>
      </header>
      <div className="mx-auto grid max-w-6xl gap-6 px-4 py-6 lg:grid-cols-[220px_390px_1fr]">
        <div className="space-y-2">
          <p className="text-xs tracking-[0.14em] uppercase text-neutral-500">Flow</p>
          {(
            [
              ["home", "Home"],
              ["scan", "Scan"],
              ["review", "Review"],
              ["address", "Address"],
              ["templates", "Plans"],
              ["saved", "Saved"],
            ] as const
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              className={`block h-10 w-full border px-3 text-left text-sm ${screen === id ? "border-black bg-black text-white" : "border-black bg-white"}`}
              onClick={() => setScreen(id)}
            >
              {label}
            </button>
          ))}
          <p className="pt-4 text-xs tracking-[0.14em] uppercase text-neutral-500">Tips</p>
          {READINGS.map((item) => (
            <button
              key={item.id}
              type="button"
              className={`block h-10 w-full border px-3 text-left text-sm ${readingId === item.id ? "border-black bg-black text-white" : "border-black bg-white"}`}
              onClick={() => {
                setReadingId(item.id);
                setScreen("scan");
              }}
            >
              {item.label}
            </button>
          ))}
        </div>
        <Phone>
          {screen === "home" ? <HomeScreen onScan={() => setScreen("scan")} onAccount={() => setScreen("home")} /> : null}
          {screen === "scan" ? (
            <ScanScreen phrase={phrase} onClose={() => setScreen("home")} onComplete={() => setScreen("review")} />
          ) : null}
          {screen === "review" ? (
            <ReviewScreen
              markup={map}
              show3D={show3D}
              onToggle={() => setShow3D((value) => !value)}
              onResume={() => setScreen("scan")}
              onFinish={() => setScreen("address")}
            />
          ) : null}
          {screen === "address" ? (
            <AddressScreen
              address={address}
              pin={pin}
              confirmed={confirmed}
              live={confirmLive}
              onConfirm={() => {
                if (!confirmLive) return;
                setConfirmed(true);
                setScreen("templates");
              }}
            />
          ) : null}
          {screen === "templates" ? (
            <TemplateScreen
              ausrealty={ausrealty}
              stone={stone}
              plan2d={plan2d}
              model3d={model3d}
              onToggle={(key) => {
                if (key === "ausrealty") setAusrealty((value) => !value);
                if (key === "stone") setStone((value) => !value);
                if (key === "2d") setPlan2d((value) => !value);
                if (key === "3d") setModel3d((value) => !value);
              }}
              onSubmit={() => setScreen("saved")}
            />
          ) : null}
          {screen === "saved" ? <SavedScreen onHome={() => setScreen("home")} /> : null}
        </Phone>
        <aside className="space-y-3 text-sm leading-6">
          <p className="text-xs tracking-[0.14em] uppercase text-neutral-500">What this screen is doing</p>
          <p>Home, then one continuous walk. The live view is a white wireframe on the camera, with only a faint tint.</p>
          <p>The opening tip is “Move iPhone to start”. This rehearsal step says “{phrase}”.</p>
          <p>Review has the 3D model and a top-down map. The address is filled from GPS. Save writes the scan on the phone. Ausrealty and Stone, 2D and 3D, can all be on. Submit does not open a checkout.</p>
        </aside>
      </div>
    </main>
  );
}

function Phone({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto h-[780px] w-full max-w-[390px] overflow-hidden border border-black bg-black shadow-none">{children}</div>
  );
}

function HomeScreen({ onScan }: { onScan: () => void; onAccount: () => void }) {
  const hour = new Date().getHours();
  const greeting = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
  return (
    <div className="flex h-full flex-col bg-white text-black">
      <div className="flex-1 p-6">
        <h1 className="font-serif text-4xl leading-tight">{greeting}</h1>
        <p className="mt-3 text-sm leading-6 text-neutral-600">Walk the whole home in one go. White lines show what the phone has seen.</p>
        <button type="button" className="mt-6 h-12 w-full rounded-full bg-black text-sm text-white" onClick={onScan}>
          Scan
        </button>
      </div>
      <div className="grid grid-cols-3 border-t border-black text-center text-xs font-semibold">
        <p className="bg-black py-3 text-white">Home</p>
        <button type="button" className="py-3" onClick={onScan}>
          Scan
        </button>
        <p className="py-3">Account</p>
      </div>
    </div>
  );
}

function AddressScreen({
  address,
  pin,
  confirmed,
  live,
  onConfirm,
}: {
  address: string;
  pin: { lat: number; lon: number; label: string } | null;
  confirmed: boolean;
  live: boolean;
  onConfirm: () => void;
}) {
  const span = 0.0022;
  const src = pin
    ? `https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/export?bbox=${pin.lon - span},${pin.lat - span * 0.7},${pin.lon + span},${pin.lat + span * 0.7}&bboxSR=4326&imageSR=4326&size=640,420&f=image`
    : null;
  return (
    <div className="flex h-full flex-col bg-white text-black">
      <div className="relative min-h-0 flex-1 bg-neutral-200">
        {src ? (
          // eslint-disable-next-line @next/next/no-img-element
          <img src={src} alt="Map pin for the scan address" className="h-full w-full object-cover" />
        ) : (
          <div className="flex h-full items-center justify-center text-sm">Finding the address…</div>
        )}
        <div className="pointer-events-none absolute left-1/2 top-1/2 h-4 w-4 -translate-x-1/2 -translate-y-full rounded-full border-2 border-white bg-blue-700" />
      </div>
      <div className="mt-auto bg-white p-4">
        <input
          aria-label="Enter address"
          defaultValue={address}
          className="h-12 w-full rounded-lg border border-neutral-300 px-3 text-base text-black"
          placeholder="Enter address"
        />
        <button type="button" className="mt-3 h-12 w-full rounded-full bg-black text-sm text-white disabled:opacity-40" onClick={onConfirm} disabled={!live}>
          {confirmed ? "Saved on this iPhone" : "Save my scan"}
        </button>
      </div>
    </div>
  );
}

function ScanScreen({ phrase, onClose, onComplete }: { phrase: string; onClose: () => void; onComplete: () => void }) {
  const tip = phrase === "Walk the edge of the room" || phrase === "Point at the ceiling corner" ? "" : phrase;
  return (
    <div
      className="relative h-full overflow-hidden text-white"
      style={{
        background:
          "linear-gradient(180deg, rgba(0,0,0,0.05), rgba(0,0,0,0.28)), radial-gradient(ellipse at 50% 18%, #9a8b82 0%, transparent 46%), linear-gradient(#7d716a, #4a413c 38%, #2c2826 68%, #1a1715)",
      }}
    >
      <RoomWireframe />
      <div
        className="pointer-events-none absolute inset-0"
        style={{
          background:
            "radial-gradient(ellipse 68% 52% at 50% 46%, rgba(150, 170, 230, 0.16) 0%, rgba(150, 170, 230, 0.06) 42%, rgba(150, 170, 230, 0) 70%)",
        }}
      />
      <div className="absolute inset-x-4 top-4 flex items-start justify-between">
        <div className="flex items-center gap-2 rounded-full bg-black/50 px-3.5 py-2.5 backdrop-blur-md">
          <span className="h-2 w-2 rounded-full bg-red-500" />
          <span className="text-sm font-semibold">Scanning...</span>
        </div>
        <button
          type="button"
          className="flex h-11 w-11 items-center justify-center rounded-full bg-black/55 text-lg font-semibold leading-none backdrop-blur-md"
          onClick={onClose}
          aria-label="Close scan"
        >
          ×
        </button>
      </div>
      {tip ? (
        <p className="absolute inset-x-8 bottom-28 rounded-full bg-black/50 px-4 py-2 text-center text-sm font-semibold">{tip}</p>
      ) : null}
      <button
        type="button"
        className="absolute inset-x-4 bottom-8 h-14 rounded-full text-base font-semibold text-white"
        style={{ backgroundColor: "#52249e" }}
        onClick={onComplete}
      >
        Complete scan
      </button>
    </div>
  );
}

function RoomWireframe() {
  const lines = roomLines();
  return (
    <svg viewBox="0 0 390 780" className="absolute inset-0 h-full w-full" aria-hidden="true">
      {lines.map((line) => (
        <line
          key={line}
          x1={line.split(" ")[0]}
          y1={line.split(" ")[1]}
          x2={line.split(" ")[2]}
          y2={line.split(" ")[3]}
          stroke="rgba(255,255,255,0.92)"
          strokeWidth="1.05"
        />
      ))}
    </svg>
  );
}

function roomLines(): string[] {
  const lines: string[] = [];
  const project = (x: number, y: number, z: number) => {
    const depth = 2.4 + z;
    const px = 195 + (x * 168) / depth;
    const py = 430 + ((y - 0.9) * 168) / depth;
    return [px, py] as const;
  };
  const segments: Array<[[number, number, number], [number, number, number]]> = [];
  for (let i = 0; i <= 8; i += 1) {
    const t = -2 + i * 0.5;
    segments.push([[-2, 0, t], [2, 0, t]]);
    segments.push([[t, 0, -2], [t, 0, 2]]);
    segments.push([[-2, 2.4, t], [2, 2.4, t]]);
    segments.push([[t, 2.4, -2], [t, 2.4, 2]]);
    segments.push([[-2, 0, t], [-2, 2.4, t]]);
    segments.push([[2, 0, t], [2, 2.4, t]]);
  }
  for (let i = 0; i <= 4; i += 1) {
    const y = i * 0.6;
    segments.push([[-2, y, -2], [2, y, -2]]);
    segments.push([[-2, y, 2], [2, y, 2]]);
    segments.push([[-2, y, -2], [-2, y, 2]]);
    segments.push([[2, y, -2], [2, y, 2]]);
  }
  for (let i = 0; i < 8; i += 1) {
    const t = -2 + i * 0.5;
    const next = t + 0.5;
    segments.push([[t, 0, -2], [next, 0, -1.5]]);
    segments.push([[t, 0, 0], [next, 0, 0.5]]);
    segments.push([[-2, 1.2, t], [-1.5, 1.8, next]]);
    segments.push([[1.5, 0.6, t], [2, 1.2, next]]);
  }
  for (const [a, b] of segments) {
    const p = project(...a);
    const q = project(...b);
    lines.push(`${p[0].toFixed(1)} ${p[1].toFixed(1)} ${q[0].toFixed(1)} ${q[1].toFixed(1)}`);
  }
  return lines;
}

function ReviewScreen({
  markup,
  show3D,
  onToggle,
  onResume,
  onFinish,
}: {
  markup: string;
  show3D: boolean;
  onToggle: () => void;
  onResume: () => void;
  onFinish: () => void;
}) {
  return (
    <div className="flex h-full flex-col bg-white text-black">
      <div className="flex items-center justify-between border-b border-black px-4 py-3">
        <p className="text-xs tracking-[0.16em] uppercase">{show3D ? "3D model" : "Top-down map"}</p>
        <button type="button" className="text-sm font-semibold" onClick={onToggle}>
          {show3D ? "Top-down map" : "3D model"}
        </button>
      </div>
      {show3D ? (
        <div className="flex flex-1 items-center justify-center bg-neutral-100 p-6 text-center text-sm leading-6">
          The saved model. Orbit it with a finger. The map is one tap away.
        </div>
      ) : (
        <div className="min-h-0 flex-1 p-3 [&_svg]:h-full [&_svg]:w-full" dangerouslySetInnerHTML={{ __html: markup.replace(/^<\?xml[^>]*>\s*/, "") }} />
      )}
      <div className="grid grid-cols-2 gap-2 p-4">
        <button type="button" className="h-12 rounded-full border border-black text-sm" onClick={onResume}>
          Resume scanning
        </button>
        <button type="button" className="h-12 rounded-full bg-black text-sm text-white" onClick={onFinish}>
          Complete scan
        </button>
      </div>
    </div>
  );
}

function TemplateScreen({
  ausrealty,
  stone,
  plan2d,
  model3d,
  onToggle,
  onSubmit,
}: {
  ausrealty: boolean;
  stone: boolean;
  plan2d: boolean;
  model3d: boolean;
  onToggle: (key: "ausrealty" | "stone" | "2d" | "3d") => void;
  onSubmit: () => void;
}) {
  const rows = [
    ["ausrealty", "Ausrealty", ausrealty],
    ["stone", "Stone", stone],
    ["2d", "2D plan", plan2d],
    ["3d", "3D model", model3d],
  ] as const;
  return (
    <div className="flex h-full flex-col bg-white p-6 text-black">
      <p className="text-xs tracking-[0.16em] uppercase">Plans</p>
      <h1 className="mt-2 font-serif text-4xl leading-tight">Pick the sheets. Both are allowed.</h1>
      <div className="mt-6 space-y-2">
        {rows.map(([key, label, on]) => (
          <button
            key={key}
            type="button"
            className={`flex h-12 w-full items-center justify-between rounded-xl border px-4 text-sm ${on ? "border-black bg-black text-white" : "border-black bg-white"}`}
            onClick={() => onToggle(key)}
          >
            <span>{label}</span>
            <span>{on ? "On" : "Off"}</span>
          </button>
        ))}
      </div>
      <button type="button" className="mt-auto h-12 rounded-full bg-black text-sm text-white" onClick={onSubmit}>
        Submit
      </button>
      <p className="mt-3 text-xs leading-5 text-neutral-600">Submitted on this phone. No checkout. The file uploads in the background.</p>
    </div>
  );
}

function SavedScreen({ onHome }: { onHome: () => void }) {
  return (
    <div className="flex h-full flex-col bg-white p-6 text-black">
      <h1 className="font-serif text-4xl">Scan saved</h1>
      <p className="mt-4 text-sm leading-6">Ausrealty and Stone, 2D and 3D. Submitted, no checkout. This iPhone already has the scan.</p>
      <button type="button" className="mt-auto h-12 rounded-full bg-black text-sm text-white" onClick={onHome}>
        Home
      </button>
    </div>
  );
}

function reviewMarkup(plan: Floorplan) {
  const svg = renderFloorplanSvg(plan, { showFixtures: "none", template: "beleef" });
  const room = plan.rooms.find((item) => item.categories.includes("livingRoom")) ?? plan.rooms[0];
  const pts = room ? roomPoints(plan, room) : [];
  const cx = pts.reduce((sum, point) => sum + point.x, 0) / (pts.length || 1);
  const cy = pts.reduce((sum, point) => sum + point.y, 0) / (pts.length || 1);
  const flagged = new Set(plan.flags.map((flag) => flag.targetId));
  const gap = plan.walls.find((wall) => flagged.has(wall.id)) ?? plan.walls[plan.walls.length - 1];
  const a = plan.corners.find((corner) => corner.id === gap?.a);
  const b = plan.corners.find((corner) => corner.id === gap?.b);
  const gapLine =
    a && b
      ? `<g data-kind="gap"><line x1="${a.x.toFixed(3)}" y1="${a.y.toFixed(3)}" x2="${b.x.toFixed(3)}" y2="${b.y.toFixed(3)}" stroke="#c2410c" stroke-width="0.16" stroke-dasharray="0.22 0.14"/><text x="${((a.x + b.x) / 2).toFixed(3)}" y="${((a.y + b.y) / 2 - 0.25).toFixed(3)}" text-anchor="middle" font-size="0.28" fill="#c2410c">Gap</text></g>`
      : "";
  const dot = `<circle data-kind="here" cx="${cx.toFixed(3)}" cy="${cy.toFixed(3)}" r="0.28" fill="#1d4ed8" stroke="#fff" stroke-width="0.06"/>`;
  return svg.replace("</svg>", `${gapLine}${dot}</svg>`);
}
