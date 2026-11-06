"use client";

import { useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";

export function clientToPlan(svg: SVGSVGElement, clientX: number, clientY: number) {
  const point = svg.createSVGPoint();
  point.x = clientX;
  point.y = clientY;
  const matrix = svg.getScreenCTM();
  if (!matrix) return null;
  const local = point.matrixTransform(matrix.inverse());
  return { x: local.x, y: local.y };
}

type Hit = { id: string; kind: string };

export function PlanStage({
  svg,
  viewKey,
  onGesture,
}: {
  svg: string;
  viewKey: string;
  onGesture?: (event: {
    phase: "down" | "move" | "up";
    hit: Hit | null;
    plan: { x: number; y: number } | null;
    shiftKey: boolean;
  }) => void;
}) {
  const frame = useRef<HTMLDivElement>(null);
  const [zoom, setZoom] = useState(1);
  const [pan, setPan] = useState({ x: 0, y: 0 });
  const drag = useRef<{ x: number; y: number; panX: number; panY: number; pointer: number } | null>(null);
  const gesture = useRef<{ hit: Hit; pointer: number } | null>(null);
  const pinch = useRef<{ dist: number; zoom: number } | null>(null);

  useEffect(() => {
    setZoom(1);
    setPan({ x: 0, y: 0 });
  }, [viewKey]);

  useEffect(() => {
    const el = frame.current;
    if (!el) return;
    const onWheel = (event: WheelEvent) => {
      event.preventDefault();
      setZoom((current) => Math.max(0.6, Math.min(6, current * (event.deltaY > 0 ? 0.92 : 1.08))));
    };
    el.addEventListener("wheel", onWheel, { passive: false });
    return () => el.removeEventListener("wheel", onWheel);
  }, []);

  const markup = svg.replace(/^<\?xml[^>]*>\s*/, "");

  function zoomAt(next: number) {
    setZoom(Math.max(0.6, Math.min(6, next)));
  }

  return (
    <div className="relative h-full min-h-[420px] w-full bg-[#fafafa]">
      <div
        ref={frame}
        className="absolute inset-0 overflow-hidden touch-none"
        onPointerDown={(event) => {
          const svg = frame.current?.querySelector("svg") ?? null;
          const target = event.target as Element;
          const node = target.closest?.("[data-id]") as Element | null;
          if (node && onGesture && svg) {
            const hit = { id: node.getAttribute("data-id") || "", kind: node.getAttribute("data-kind") || "" };
            gesture.current = { hit, pointer: event.pointerId };
            (event.currentTarget as HTMLDivElement).setPointerCapture(event.pointerId);
            onGesture({ phase: "down", hit, plan: clientToPlan(svg, event.clientX, event.clientY), shiftKey: event.shiftKey });
            return;
          }
          if (event.button !== 0) return;
          drag.current = { x: event.clientX, y: event.clientY, panX: pan.x, panY: pan.y, pointer: event.pointerId };
          (event.currentTarget as HTMLDivElement).setPointerCapture(event.pointerId);
          onGesture?.({ phase: "down", hit: null, plan: svg ? clientToPlan(svg, event.clientX, event.clientY) : null, shiftKey: event.shiftKey });
        }}
        onPointerMove={(event) => {
          if (gesture.current && gesture.current.pointer === event.pointerId) {
            const svg = frame.current?.querySelector("svg") ?? null;
            onGesture?.({
              phase: "move",
              hit: gesture.current.hit,
              plan: svg ? clientToPlan(svg, event.clientX, event.clientY) : null,
              shiftKey: event.shiftKey,
            });
            return;
          }
          if (!drag.current || drag.current.pointer !== event.pointerId) return;
          setPan({
            x: drag.current.panX + event.clientX - drag.current.x,
            y: drag.current.panY + event.clientY - drag.current.y,
          });
        }}
        onPointerUp={(event) => {
          if (gesture.current && gesture.current.pointer === event.pointerId) {
            const svg = frame.current?.querySelector("svg") ?? null;
            onGesture?.({
              phase: "up",
              hit: gesture.current.hit,
              plan: svg ? clientToPlan(svg, event.clientX, event.clientY) : null,
              shiftKey: event.shiftKey,
            });
            gesture.current = null;
            return;
          }
          drag.current = null;
        }}
        onTouchStart={(event) => {
          if (event.touches.length === 2) {
            const [a, b] = [event.touches[0], event.touches[1]];
            pinch.current = { dist: Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY), zoom };
          }
        }}
        onTouchMove={(event) => {
          if (event.touches.length === 2 && pinch.current) {
            const [a, b] = [event.touches[0], event.touches[1]];
            const dist = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);
            zoomAt(pinch.current.zoom * (dist / pinch.current.dist));
          }
        }}
        onTouchEnd={() => {
          pinch.current = null;
        }}
      >
        <div
          className="h-full w-full [&_svg]:h-full [&_svg]:w-full"
          style={{ transform: `translate(${pan.x}px, ${pan.y}px) scale(${zoom})`, transformOrigin: "center center" }}
          dangerouslySetInnerHTML={{ __html: markup }}
        />
      </div>
      <div className="absolute bottom-3 right-3 flex gap-1">
        <Button type="button" variant="outline" size="sm" onClick={() => zoomAt(zoom / 1.2)} aria-label="Zoom out">
          −
        </Button>
        <Button
          type="button"
          variant="outline"
          size="sm"
          onClick={() => {
            setZoom(1);
            setPan({ x: 0, y: 0 });
          }}
        >
          Fit
        </Button>
        <Button type="button" variant="outline" size="sm" onClick={() => zoomAt(zoom * 1.2)} aria-label="Zoom in">
          +
        </Button>
      </div>
    </div>
  );
}
