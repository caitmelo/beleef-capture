import { CaptureRehearsal } from "@/components/capture-rehearsal";
import { getScan } from "@/lib/store";

export const dynamic = "force-dynamic";

export default async function CapturePage({ searchParams }: { searchParams: Promise<{ screen?: string }> }) {
  const scan = await getScan("cremorne-42");
  const query = await searchParams;
  const plan = scan?.floorplan ?? null;
  const address = plan ? [plan.meta.addressLine1, plan.meta.addressLine2].filter(Boolean).join(", ") : "42 Willoughby Road, Cremorne NSW 2090";
  const allowed = ["home", "scan", "review", "address", "templates", "saved"] as const;
  const initialScreen = allowed.find((item) => item === query.screen) ?? "home";
  return <CaptureRehearsal plan={plan} address={address} initialScreen={initialScreen} />;
}
