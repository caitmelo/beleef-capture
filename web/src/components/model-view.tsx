"use client";

import { useEffect, useRef } from "react";
import type { Floorplan } from "@beleef/processor";

export function ModelView({ plan, stone = false }: { plan: Floorplan; stone?: boolean }) {
  const hostRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;
    let disposed = false;
    let cleanup = () => {};

    void (async () => {
      const THREE = await import("three");
      const { OrbitControls } = await import("three/examples/jsm/controls/OrbitControls.js");
      const { meshesFromPlan } = await import("@beleef/processor");
      if (disposed || !hostRef.current) return;
      const renderer = new THREE.WebGLRenderer({ antialias: true });
      renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
      renderer.setSize(host.clientWidth, host.clientHeight);
      renderer.setClearColor(stone ? 0xf4efe6 : 0xf6f6f6, 1);
      host.appendChild(renderer.domElement);

      const scene = new THREE.Scene();
      const bounds = plan.bounds;
      const cx = (bounds.minX + bounds.maxX) / 2;
      const cz = (bounds.minY + bounds.maxY) / 2;
      const span = Math.max(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY, 8);
      const aspect = host.clientWidth / Math.max(1, host.clientHeight);
      const camera = stone
        ? new THREE.OrthographicCamera((-span * aspect) / 1.15, (span * aspect) / 1.15, span / 1.15, -span / 1.15, 0.05, 200)
        : new THREE.PerspectiveCamera(38, aspect, 0.05, 200);
      if (stone) camera.position.set(cx + span * 0.9, span * 0.95, cz + span * 0.9);
      else camera.position.set(cx + span * 0.95, span * 0.85, cz + span * 0.95);

      const controls = new OrbitControls(camera, renderer.domElement);
      controls.target.set(cx, stone ? 0.2 : 1.15, cz);
      controls.enableDamping = true;
      controls.enableRotate = !stone;
      controls.update();

      scene.add(new THREE.HemisphereLight(0xffffff, 0x9a9a9a, 1.2));
      const sun = new THREE.DirectionalLight(0xffffff, 1.05);
      sun.position.set(cx + 6, 16, cz + 3);
      scene.add(sun);

      for (const mesh of meshesFromPlan(plan, { stone })) {
        if (!mesh.positions.length) continue;
        const geometry = new THREE.BufferGeometry();
        geometry.setAttribute("position", new THREE.Float32BufferAttribute(mesh.positions, 3));
        geometry.setAttribute("normal", new THREE.Float32BufferAttribute(mesh.normals, 3));
        geometry.setIndex(mesh.indices);
        const material = new THREE.MeshStandardMaterial({
          color: new THREE.Color(mesh.color[0], mesh.color[1], mesh.color[2]),
          roughness: mesh.name === "glass" ? 0.18 : 0.86,
          metalness: mesh.name === "glass" ? 0.2 : 0,
          transparent: mesh.name === "glass",
          opacity: mesh.name === "glass" ? 0.5 : 1,
          side: THREE.DoubleSide,
        });
        scene.add(new THREE.Mesh(geometry, material));
      }

      let frame = 0;
      const draw = () => {
        controls.update();
        renderer.render(scene, camera);
        frame = requestAnimationFrame(draw);
      };
      draw();

      const resize = () => {
        const width = host.clientWidth;
        const height = Math.max(1, host.clientHeight);
        if (camera instanceof THREE.PerspectiveCamera) camera.aspect = width / height;
        else if (camera instanceof THREE.OrthographicCamera) {
          const half = span / 1.15;
          camera.left = -half * (width / height);
          camera.right = half * (width / height);
          camera.top = half;
          camera.bottom = -half;
        }
        camera.updateProjectionMatrix();
        renderer.setSize(width, height);
      };
      const observer = new ResizeObserver(resize);
      observer.observe(host);

      cleanup = () => {
        cancelAnimationFrame(frame);
        observer.disconnect();
        controls.dispose();
        renderer.dispose();
        renderer.domElement.remove();
      };
    })();

    return () => {
      disposed = true;
      cleanup();
    };
  }, [plan, stone]);

  return <div ref={hostRef} className={`h-full min-h-[420px] w-full ${stone ? "bg-[#f4efe6]" : "bg-[#f6f6f6]"}`} />;
}
