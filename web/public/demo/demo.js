const D = window.BELEEF_DEMO;
const stage = document.getElementById("stage");
const fingerEl = document.getElementById("finger");
let sceneName = "";

function caption(kicker, text) {
  document.getElementById("cap-kicker").textContent = kicker;
  document.getElementById("cap-text").textContent = text;
}

function fitPhone() {
  const phone = document.getElementById("phone");
  const scale = Math.min(window.innerWidth / 390, window.innerHeight / 844) * (window.innerWidth < 500 ? 1 : 0.9);
  phone.style.transform = `translate(-50%, -50%) scale(${scale})`;
}

function finger(sel) {
  const el = document.querySelector(sel);
  if (!el) return;
  const phone = document.getElementById("phone");
  const phoneBox = phone.getBoundingClientRect();
  const box = el.getBoundingClientRect();
  const scale = phoneBox.width / phone.offsetWidth;
  fingerEl.hidden = false;
  fingerEl.style.left = `${(box.left - phoneBox.left) / scale + box.width / scale / 2 - 24}px`;
  fingerEl.style.top = `${(box.top - phoneBox.top) / scale + box.height / scale / 2 - 8}px`;
}

function tap(sel) {
  fingerEl.classList.remove("show");
  void fingerEl.offsetWidth;
  fingerEl.classList.add("show");
  document.querySelector(sel)?.classList.add("pressed");
}

function sceneHome() {
  sceneName = "home";
  stage.innerHTML = `<div class="scene"><div class="pad"><h1>Beleef</h1><p class="lede">Plans from the scan, not from a drawing board.</p></div><div class="grow"></div><button class="big" id="new-job" type="button">New job</button></div>`;
}

function sceneAddress() {
  sceneName = "address";
  const north = Math.round(D.north);
  stage.innerHTML = `<div class="scene">
    <p class="lede" style="padding:18px 20px 0">Where is the home?</p>
    <div class="field"><span id="typed"></span></div>
    <div class="map" id="map" hidden style="background-image:url('map.jpg')"><div class="pin"></div></div>
    <div class="north" id="north" hidden>
      <svg viewBox="-50 -58 100 108" width="84" height="90">
        <line x1="0" y1="-52" x2="0" y2="-38" stroke="#b5b5b5" stroke-width="2"/>
        <g id="arrow">
          <circle r="34" fill="none" stroke="#111" stroke-width="2"/>
          <polygon points="0,-42 9,-4 0,10 -9,-4" fill="#111"/>
          <text y="-46" text-anchor="middle" font-size="16" font-family="Helvetica,Arial,sans-serif" font-weight="700">N</text>
        </g>
      </svg>
      <p>North · ${north}°<br>from this address</p>
    </div>
  </div>`;
}

let typedTimer = 0;
function typeAddress() {
  const full = `${D.address1}, ${D.address2}`;
  const node = document.getElementById("typed");
  let i = 0;
  clearInterval(typedTimer);
  typedTimer = setInterval(() => {
    i += 1;
    if (node) node.textContent = full.slice(0, i);
    if (i >= full.length) clearInterval(typedTimer);
  }, 55);
}

function showPin() {
  document.getElementById("map")?.removeAttribute("hidden");
}

function showNorth() {
  const block = document.getElementById("north");
  if (block) block.hidden = false;
  const arrow = document.getElementById("arrow");
  if (arrow) arrow.setAttribute("transform", `rotate(${D.north.toFixed(1)})`);
}

function sceneHowto() {
  sceneName = "howto";
  stage.innerHTML = `<div class="scene">
    <h1 style="font-size:42px;padding:20px 20px 0">Twenty seconds, then walk.</h1>
    <ol class="steps">
      <li>1. Walk the whole home in one go.</li>
      <li>2. Move slowly. Point at the walls.</li>
      <li>3. Purple is what the phone has seen.</li>
      <li>4. Finish, then check the map.</li>
    </ol>
    <div class="grow"></div>
    <button class="big" id="skip" type="button">Skip</button>
  </div>`;
}

function sceneScan() {
  sceneName = "scan";
  const b = D.bounds;
  const pad = 0.5;
  const vb = `${b.minX - pad} ${b.minY - pad} ${b.maxX - b.minX + pad * 2} ${b.maxY - b.minY + pad * 2}`;
  const polys = D.rooms
    .map((room) => `<polygon points="${room.points.map((p) => `${p.x.toFixed(2)},${p.y.toFixed(2)}`).join(" ")}" fill="transparent" stroke="#fff" stroke-width="0.07"/>`)
    .join("");
  stage.innerHTML = `<div class="scan">
    <div class="sim">Simulated scan</div>
    <div class="rec"><span class="dot"></span><span id="clock">00:01</span></div>
    <div class="level" id="level" hidden>Second floor</div>
    <svg viewBox="${vb}" style="position:absolute;inset:0;width:100%;height:100%" id="rooms">${polys}</svg>
    <div class="coach" id="coach">Move iPhone to start</div>
  </div>`;
}

function fillRooms(count) {
  document.querySelectorAll("#rooms polygon").forEach((poly, index) => {
    const on = index < count;
    poly.setAttribute("fill", on ? "#efe8ff" : "transparent");
  });
}

function setCoach(text) {
  const node = document.getElementById("coach");
  if (node) node.textContent = text;
}

function showLevel() {
  const node = document.getElementById("level");
  if (node) node.hidden = false;
}

function svg(name) {
  return D.svgs[name].replace(/^<\?xml[^>]*>\s*/, "");
}

function sceneReview() {
  sceneName = "review";
  stage.innerHTML = `<div class="scene">
    <div class="plan">${svg("review")}</div>
    <div class="row">
      <button class="big ghost" type="button">Resume</button>
      <button class="big" id="finish" type="button">Finish</button>
    </div>
  </div>`;
}

function sceneBuild() {
  sceneName = "build";
  stage.innerHTML = `<div class="build">
    <svg id="ring" viewBox="0 0 120 120">
      <circle cx="60" cy="60" r="46" fill="none" stroke="#e6e6e6" stroke-width="10"/>
      <path id="arc" d="" fill="none" stroke="#111" stroke-width="10" stroke-linecap="round"/>
      <text id="pct" x="60" y="68" text-anchor="middle" font-size="28" font-family="Helvetica,Arial,sans-serif" font-weight="700">0%</text>
    </svg>
    <p>Building the plan.<em>Nothing to draw. It comes from the scan.</em></p>
  </div>`;
  const started = performance.now();
  const tick = (now) => {
    if (sceneName !== "build") return;
    const p = Math.min(1, (now - started) / 7800);
    const turn = p * Math.PI * 2;
    const large = turn > Math.PI ? 1 : 0;
    const x = 60 + Math.sin(turn) * 46;
    const y = 60 - Math.cos(turn) * 46;
    const arc = document.getElementById("arc");
    if (arc && p > 0.02) arc.setAttribute("d", `M 60 14 A 46 46 0 ${large} 1 ${x.toFixed(1)} ${y.toFixed(1)}`);
    const pct = document.getElementById("pct");
    if (pct) pct.textContent = `${Math.round(p * 100)}%`;
    if (p < 1) requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
}

function sceneTemplates() {
  sceneName = "templates";
  stage.innerHTML = `<div class="scene"><div class="cards">
    <button class="card" id="aus" type="button"><strong>Ausrealty</strong><span>Black and white listing sheet.</span></button>
    <button class="card" id="stone" type="button"><strong>Stone</strong><span>Colour rooms, plus a 3D view.</span></button>
  </div></div>`;
}

function showAusrealty() {
  sceneName = "aus";
  stage.innerHTML = `<div class="scene"><div class="plan">${svg("ausrealty")}</div><button class="big" id="stone" type="button">See Stone</button></div>`;
}

function showStone() {
  sceneName = "stone";
  stage.innerHTML = `<div class="scene"><div class="plan">${svg("stone")}</div></div>`;
}

function sceneSite() {
  sceneName = "site";
  stage.innerHTML = `<div class="scene"><div class="cards">
    <button class="card" id="drone" type="button"><strong>Drone photo upload</strong><span>A straight-down photo of the lot.</span></button>
    <button class="card" id="sat" type="button"><strong>Satellite</strong><span>An aerial photo from the address.</span></button>
  </div></div>`;
}

function showSite() {
  sceneName = "siteplan";
  stage.innerHTML = `<div class="scene"><div class="plan">${svg("site")}</div></div>`;
}

function sceneFinal() {
  sceneName = "final";
  stage.innerHTML = `<div class="scene"><div class="plan">${svg("stone")}</div></div>`;
}

function scene3d() {
  sceneName = "three";
  stage.innerHTML = `<canvas id="three"></canvas>`;
  requestAnimationFrame(() => {
    const canvas = document.getElementById("three");
    if (!canvas) return;
    const width = canvas.clientWidth || 390;
    const height = canvas.clientHeight || 640;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.floor(width * ratio);
    canvas.height = Math.floor(height * ratio);
    drawStone(canvas);
  });
}

function drawStone(canvas) {
  const ctx = canvas.getContext("2d");
  const tris = [];
  for (const mesh of D.meshes) {
    const pos = mesh.positions;
    const color = `rgb(${mesh.color[0]},${mesh.color[1]},${mesh.color[2]})`;
    for (let i = 0; i < mesh.indices.length; i += 3) {
      const pts = [mesh.indices[i], mesh.indices[i + 1], mesh.indices[i + 2]].map((index) => ({
        x: pos[index * 3],
        y: pos[index * 3 + 1],
        z: pos[index * 3 + 2],
      }));
      const depth = pts[0].x + pts[1].x + pts[2].x + pts[0].z + pts[1].z + pts[2].z;
      tris.push({ pts, color, depth });
    }
  }
  tris.sort((a, b) => a.depth - b.depth);
  const projected = tris.map((tri) => tri.pts.map(iso));
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const tri of projected) {
    for (const p of tri) {
      minX = Math.min(minX, p.x);
      maxX = Math.max(maxX, p.x);
      minY = Math.min(minY, p.y);
      maxY = Math.max(maxY, p.y);
    }
  }
  const scale = Math.min((canvas.width * 0.84) / (maxX - minX || 1), (canvas.height * 0.84) / (maxY - minY || 1));
  const ox = canvas.width / 2 - ((minX + maxX) / 2) * scale;
  const oy = canvas.height / 2 - ((minY + maxY) / 2) * scale;
  ctx.fillStyle = "#f4efe6";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  tris.forEach((tri, index) => {
    const pts = projected[index];
    ctx.beginPath();
    pts.forEach((p, i) => {
      const x = ox + p.x * scale;
      const y = oy + p.y * scale;
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.closePath();
    ctx.fillStyle = tri.color;
    ctx.fill();
  });
}

function iso(p) {
  return { x: (p.x - p.z) * 0.92, y: (p.x + p.z) * 0.46 - p.y * 0.9 };
}

function sceneShare() {
  sceneName = "share";
  stage.innerHTML = `<div class="scene">
    <p class="lede" style="padding:22px 20px 8px">The Stone plan is ready.</p>
    <div class="grow"></div>
    <a class="big" id="pdf" href="downloads/stone-plan.pdf">Download PDF</a>
    <a class="big ghost" id="png" href="downloads/stone-plan.png">Download PNG</a>
    <button class="big ghost" id="share" type="button">Share</button>
    <p class="saved" id="saved" hidden>Saved to your phone.</p>
  </div>`;
  document.getElementById("share")?.addEventListener("click", async () => {
    const url = location.href;
    if (navigator.share) {
      try {
        await navigator.share({ title: "Beleef Floorplans", url });
      } catch {
        /* dismissed */
      }
    }
  });
}

function showSaved() {
  const node = document.getElementById("saved");
  if (node) node.hidden = false;
  caption("10 of 10", "Downloaded. Ready to share.");
}

const events = [
  [0.2, () => { caption("1 of 10", "Open Beleef."); sceneHome(); }],
  [2.8, () => finger("#new-job")],
  [3.7, () => tap("#new-job")],
  [4.2, () => { caption("1 of 10", "New job. Enter the address."); sceneAddress(); }],
  [4.6, () => typeAddress()],
  [8.4, () => showPin()],
  [9.6, () => { caption("1 of 10", "North is set from this address."); showNorth(); }],
  [13.4, () => { caption("2 of 10", "A short how-to, then you walk."); sceneHowto(); fingerEl.hidden = true; }],
  [17.2, () => finger("#skip")],
  [18.1, () => tap("#skip")],
  [18.6, () => { caption("3 of 10", "Simulated scan. Walls turn purple."); sceneScan(); fingerEl.hidden = true; }],
  [20.4, () => { setCoach("Walk the edge of the room"); fillRooms(2); }],
  [23.4, () => setCoach("Slow down")],
  [28.2, () => { caption("4 of 10", "Move into the next room."); setCoach("Walk the edge of the room"); fillRooms(5); }],
  [33.6, () => { caption("4 of 10", "Stairs and the second floor, same walk."); setCoach("Walk up the stairs, then scan the landing"); showLevel(); fillRooms(99); }],
  [39.8, () => { caption("5 of 10", "Review the map, then finish."); sceneReview(); fingerEl.hidden = true; }],
  [44.2, () => finger("#finish")],
  [45.1, () => tap("#finish")],
  [45.6, () => { caption("6 of 10", "The plan builds itself. No one draws it."); sceneBuild(); fingerEl.hidden = true; }],
  [54.8, () => { caption("7 of 10", "Choose Ausrealty or Stone."); sceneTemplates(); }],
  [57.8, () => finger("#aus")],
  [58.7, () => tap("#aus")],
  [59.2, () => { caption("7 of 10", "Ausrealty is black and white."); showAusrealty(); fingerEl.hidden = true; }],
  [64.0, () => finger("#stone")],
  [64.9, () => tap("#stone")],
  [65.4, () => { caption("7 of 10", "Stone is colour, and it has 3D."); showStone(); fingerEl.hidden = true; }],
  [71.0, () => { caption("8 of 10", "Site plan: drone photo or satellite."); sceneSite(); }],
  [75.0, () => finger("#drone")],
  [75.9, () => tap("#drone")],
  [76.4, () => { caption("8 of 10", "Drone photo. The house is the scan."); showSite(); fingerEl.hidden = true; }],
  [83.2, () => { caption("9 of 10", "The finished plan."); sceneFinal(); }],
  [89.6, () => { caption("9 of 10", "Then the Stone 3D view."); scene3d(); }],
  [97.8, () => { caption("10 of 10", "Download or share."); sceneShare(); }],
  [100.8, () => finger("#pdf")],
  [101.7, () => { tap("#pdf"); showSaved(); }],
];

const seek = Number(new URLSearchParams(location.search).get("at")) || 0;
const lead = seek ? 0 : 1.4;
const started = performance.now() - seek * 1000 + lead * 1000;
let cursor = 0;
function loop(now) {
  const t = (now - started) / 1000;
  const clock = document.getElementById("clock");
  if (clock) {
    const seconds = Math.max(1, Math.floor(t - 18));
    clock.textContent = `00:${String(seconds).padStart(2, "0")}`;
  }
  while (cursor < events.length && t >= events[cursor][0]) {
    events[cursor][1]();
    cursor += 1;
  }
  if (t < 110) requestAnimationFrame(loop);
}
fitPhone();
window.addEventListener("resize", fitPhone);
if (!D) {
  caption("Demo", "The plan data did not load.");
} else {
  requestAnimationFrame(loop);
}
