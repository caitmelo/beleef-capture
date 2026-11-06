"use client";

import { useState } from "react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle, DialogTrigger } from "@/components/ui/dialog";

export function UploadScan() {
  const [open, setOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        <Button>Upload RoomPlan JSON</Button>
      </DialogTrigger>
      <DialogContent>
        <DialogTitle>New scan</DialogTitle>
        <DialogDescription>
          Export CapturedStructure JSON from the Beleef capture app. The plan is built automatically. Review is only for a label, a door, a nudge, or a stray object.
        </DialogDescription>
        <form
          className="mt-5 space-y-3"
          onSubmit={async (event) => {
            event.preventDefault();
            setError(null);
            const data = new FormData(event.currentTarget);
            const file = data.get("capture");
            if (!(file instanceof File) || file.size === 0) {
              setError("Choose a RoomPlan JSON file.");
              return;
            }
            let capture: unknown;
            try {
              capture = JSON.parse(await file.text());
            } catch {
              setError("That file isn't JSON.");
              return;
            }
            setPending(true);
            const response = await fetch("/api/scans", {
              method: "POST",
              headers: { "content-type": "application/json" },
              body: JSON.stringify({
                capture,
                addressLine1: String(data.get("addressLine1") || ""),
                addressLine2: String(data.get("addressLine2") || ""),
              }),
            });
            const body = (await response.json()) as { id?: string; error?: string };
            if (!response.ok || !body.id) {
              setPending(false);
              setError(body.error || "The scan couldn't be read.");
              return;
            }
            window.location.href = `/scans/${body.id}`;
          }}
        >
          <label className="block text-xs tracking-[0.14em] uppercase text-neutral-600">
            Address
            <input name="addressLine1" placeholder="42 Willoughby Road" className="mt-1 h-10 w-full border border-black px-3 text-sm tracking-normal text-black" />
          </label>
          <input name="addressLine2" placeholder="Cremorne NSW 2090" className="h-10 w-full border border-black px-3 text-sm" />
          <input name="capture" type="file" accept="application/json,.json" className="block w-full text-sm" />
          {error ? <p className="text-sm text-black">{error}</p> : null}
          <Button type="submit" disabled={pending}>
            {pending ? "Building the plan…" : "Build floor plan"}
          </Button>
        </form>
      </DialogContent>
    </Dialog>
  );
}
