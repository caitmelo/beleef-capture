import { notFound } from "next/navigation";
import { Studio } from "@/components/studio";
import { getScan } from "@/lib/store";

export const dynamic = "force-dynamic";

export default async function ReviewPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const scan = await getScan(id);
  if (!scan) notFound();
  return <Studio initial={scan} mode="review" tab="plan" />;
}
