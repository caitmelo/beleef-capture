import { notFound } from "next/navigation";
import { Studio } from "@/components/studio";
import { getScan } from "@/lib/store";

export const dynamic = "force-dynamic";

export default async function ScanPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ tab?: string }>;
}) {
  const { id } = await params;
  const query = await searchParams;
  const scan = await getScan(id);
  if (!scan) notFound();
  const tab = query.tab === "model" || query.tab === "site" ? query.tab : "plan";
  return <Studio initial={scan} mode="view" tab={tab} />;
}
