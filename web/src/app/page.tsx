import Link from "next/link";
import { listScans } from "@/lib/store";
import { confidenceLine } from "@/lib/utils";
import { UploadScan } from "@/components/upload-scan";

export const dynamic = "force-dynamic";

export default async function HomePage() {
  const scans = await listScans();

  return (
    <main className="min-h-screen bg-white">
      <header className="flex items-center justify-between border-b border-black px-4 py-4 md:px-8">
        <p className="font-serif text-3xl tracking-tight">Beleef</p>
        <div className="flex items-center gap-4">
          <Link href="/demo/index.html" className="text-sm underline-offset-4 hover:underline">
            Watch the demo
          </Link>
          <Link href="/capture" className="text-sm underline-offset-4 hover:underline">
            Capture
          </Link>
          <p className="text-xs tracking-[0.18em] uppercase text-neutral-600">Floorplans</p>
        </div>
      </header>
      <section className="mx-auto max-w-5xl px-4 py-10 md:px-8 md:py-16">
        <div className="flex flex-col gap-6 md:flex-row md:items-end md:justify-between">
          <div className="max-w-xl">
            <h1 className="font-serif text-4xl leading-tight md:text-5xl">Plans from the scan, not from a drawing board.</h1>
            <p className="mt-4 text-sm leading-6 text-neutral-700">
              Walk the home on an iPhone with LiDAR. The listing plan, the model, and a drone site plan come back ready to approve. A reviewer can rename a room, flip a door, nudge a wall, or remove a stray object. Nothing else.
            </p>
          </div>
          <UploadScan />
        </div>

        <div className="mt-12 border-t border-black">
          {scans.length === 0 ? (
            <p className="py-10 text-sm">No scans yet. Upload a RoomPlan JSON export to build the first plan.</p>
          ) : (
            scans.map((scan) => {
              const plan = scan.floorplan;
              return (
                <Link key={scan.id} href={`/scans/${scan.id}`} className="grid gap-2 border-b border-neutral-200 py-5 md:grid-cols-[1.4fr_1fr_auto] md:items-center">
                  <div>
                    <p className="text-lg">{plan.meta.addressLine1}</p>
                    <p className="text-sm text-neutral-600">{plan.meta.addressLine2}</p>
                  </div>
                  <p className="text-sm text-neutral-800">
                    {plan.summary.beds} bed · {plan.summary.baths} bath · {plan.summary.internalArea.toFixed(1)} m²
                    <span className="mt-1 block text-neutral-600">{confidenceLine(plan.summary.confidence, plan.summary.maxWallLengthError)}</span>
                  </p>
                  <p className="text-xs tracking-[0.14em] uppercase">{scan.status === "approved" ? "Approved" : "Draft"}</p>
                </Link>
              );
            })
          )}
        </div>
      </section>
    </main>
  );
}
