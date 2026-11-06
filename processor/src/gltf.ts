import { meshesFromPlan } from "./meshes.js";
import type { Floorplan } from "./types.js";

export function gltfFromPlan(plan: Floorplan, options?: { stone?: boolean }): string {
  const meshes = meshesFromPlan(plan, options);
  const bufferParts: Buffer[] = [];
  let byteOffset = 0;
  const bufferViews: unknown[] = [];
  const accessors: unknown[] = [];
  const primitives: unknown[] = [];
  const materials = meshes.map((m) => ({
    name: m.name,
    pbrMetallicRoughness: {
      baseColorFactor: [...m.color, 1],
      metallicFactor: m.name === "glass" ? 0.15 : 0,
      roughnessFactor: m.name === "glass" ? 0.25 : 0.9,
    },
    doubleSided: true,
  }));

  const push = (data: Buffer, target: number) => {
    const pad = (4 - (byteOffset % 4)) % 4;
    if (pad) {
      bufferParts.push(Buffer.alloc(pad));
      byteOffset += pad;
    }
    const viewIndex = bufferViews.length;
    bufferViews.push({ buffer: 0, byteOffset, byteLength: data.length, target });
    bufferParts.push(data);
    byteOffset += data.length;
    return viewIndex;
  };

  meshes.forEach((mesh, materialIndex) => {
    const pos = Buffer.from(new Float32Array(mesh.positions).buffer);
    const nor = Buffer.from(new Float32Array(mesh.normals).buffer);
    const idx = Buffer.from(new Uint32Array(mesh.indices).buffer);
    const posView = push(pos, 34962);
    const norView = push(nor, 34962);
    const idxView = push(idx, 34963);
    let minX = Infinity;
    let minY = Infinity;
    let minZ = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    let maxZ = -Infinity;
    for (let i = 0; i < mesh.positions.length; i += 3) {
      minX = Math.min(minX, mesh.positions[i]);
      minY = Math.min(minY, mesh.positions[i + 1]);
      minZ = Math.min(minZ, mesh.positions[i + 2]);
      maxX = Math.max(maxX, mesh.positions[i]);
      maxY = Math.max(maxY, mesh.positions[i + 1]);
      maxZ = Math.max(maxZ, mesh.positions[i + 2]);
    }
    const posAcc = accessors.length;
    accessors.push({
      bufferView: posView,
      componentType: 5126,
      count: mesh.positions.length / 3,
      type: "VEC3",
      min: [minX, minY, minZ],
      max: [maxX, maxY, maxZ],
    });
    const norAcc = accessors.length;
    accessors.push({ bufferView: norView, componentType: 5126, count: mesh.normals.length / 3, type: "VEC3" });
    const idxAcc = accessors.length;
    accessors.push({ bufferView: idxView, componentType: 5125, count: mesh.indices.length, type: "SCALAR" });
    primitives.push({
      attributes: { POSITION: posAcc, NORMAL: norAcc },
      indices: idxAcc,
      material: materialIndex,
    });
  });

  const bin = Buffer.concat(bufferParts);
  const gltf = {
    asset: { version: "2.0", generator: "Beleef Floorplans" },
    scene: 0,
    scenes: [{ nodes: [0] }],
    nodes: [{ name: plan.meta.addressLine1, mesh: 0 }],
    meshes: [{ name: "home", primitives }],
    materials,
    buffers: [{ uri: `data:application/octet-stream;base64,${bin.toString("base64")}`, byteLength: bin.length }],
    bufferViews,
    accessors,
  };
  return JSON.stringify(gltf);
}
