import type { Floorplan, SitePlan } from "@beleef/processor";

export type ScanStatus = "draft" | "approved";

export type PublicScan = {
  id: string;
  createdAt: string;
  status: ScanStatus;
  approvedAt?: string;
  floorplan: Floorplan;
  site: SitePlan | null;
  editCount: number;
  hasPhoto: boolean;
};
