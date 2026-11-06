"use client";

import * as DropdownMenu from "@radix-ui/react-dropdown-menu";

const FLOOR = [
  ["plan.svg", "Floor plan SVG"],
  ["plan.png", "Floor plan PNG"],
  ["plan.pdf", "Floor plan PDF"],
  ["model.gltf", "3D model"],
] as const;

const SITE = [
  ["site.svg", "Site plan SVG"],
  ["site.png", "Site plan PNG"],
  ["site.pdf", "Site plan PDF"],
] as const;

export function ExportMenu({
  id,
  hasSite,
  template = "beleef",
  northUp = false,
}: {
  id: string;
  hasSite: boolean;
  template?: "beleef" | "ausrealty" | "stone";
  northUp?: boolean;
}) {
  const items = hasSite ? [...FLOOR, ...SITE] : [...FLOOR];
  const query = `template=${template}&northUp=${northUp ? "1" : "0"}`;
  return (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger className="h-10 border border-black bg-white px-4 text-sm hover:bg-neutral-100">
        Export
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" className="z-50 min-w-48 border border-black bg-white py-1">
          {items.map(([kind, label]) => (
            <DropdownMenu.Item key={kind} asChild>
              <a
                href={`/api/scans/${id}/export?kind=${kind}&${query}`}
                className="block cursor-pointer px-3 py-2 text-sm outline-none data-[highlighted]:bg-neutral-100"
              >
                {label}
              </a>
            </DropdownMenu.Item>
          ))}
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );
}
