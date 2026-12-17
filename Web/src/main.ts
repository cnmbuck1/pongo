// Neon Slapshot, browser playtest build. Same rules, physics and CPU as the iOS app
// (src/engine.ts is a port of Packages/HockeyCore), drawn with three.js.
import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { drawOrbIcon } from './orb/cnmbuck-orb';
import { drawWordmark } from './wordmark';
import {
  Game, AIDriver, PROFILES, NEAR, FAR, PHYS, RINK, HW, HL, GHW, sideSign, BANK_CHALLENGE, isSideRail,
  type Difficulty, type GameEvent, type Side, type Vec,
} from './engine';

const SURF = 0.76;              // table surface height (m)
const RAIL_T = 0.06, RAIL_H = 0.04;
const POCKET_DROP = 0.05, POCKET_DEPTH = 0.13;   // goal recess: depth below the surface, length behind the goal line
const APRON = 0.05, CAB_DROP = 0.17, CAB_HL = HL + POCKET_DEPTH + 0.05;             // cabinet: overhang beyond the rails, depth below the surface
const WARM = 0xff8a1a;                            // puck colour
const CYAN = 0x00e0ff, VIOLET = 0x8f66ff;
const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

// MARK: Settings

// Matches are first to 7. The CPU level starts on Easy and remembers the last choice.
const GOALS_TO_WIN = 7;
const diffName: Record<Difficulty, string> = { easy: 'Easy', normal: 'Normal', hard: 'Hard' };
type Settings = { difficulty: Difficulty; sound: boolean; tutorialDone: boolean };
const defaults: Settings = { difficulty: 'easy', sound: true, tutorialDone: false };
function loadSettings(): Settings {
  let s: Settings;
  try { s = { ...defaults, ...JSON.parse(localStorage.getItem('neonslapshot.settings.v2') || '{}') }; } catch { s = { ...defaults }; }
  if (!['easy', 'normal', 'hard'].includes(s.difficulty)) s.difficulty = 'easy';
  return s;
}
const settings = loadSettings();
function saveSettings() { try { localStorage.setItem('neonslapshot.settings.v2', JSON.stringify(settings)); } catch { /* private mode */ } }

// MARK: Renderer (the Orb was tuned under these settings: see the brand kit)

const canvas = $<HTMLCanvasElement>('c');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.05;
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));

const scene = new THREE.Scene();
scene.background = new THREE.Color(0x04070f);
scene.fog = new THREE.Fog(0x04070f, 6, 22);
scene.environment = new THREE.PMREMGenerator(renderer).fromScene(new RoomEnvironment(), 0.04).texture;
scene.environmentIntensity = 0.35;

const camera = new THREE.PerspectiveCamera(60, 1, 0.05, 60);

// Lights.
scene.add(new THREE.HemisphereLight(0x6fa8ff, 0x1a0f2e, 0.7));
const key = new THREE.DirectionalLight(0xffffff, 1.4);
key.position.set(0.6, 4, 1.2);
scene.add(key);
for (const [x, z, c] of [[-2.5, -2.5, VIOLET], [2.5, 2.5, CYAN]] as const) {
  const l = new THREE.PointLight(c, 6, 9, 1.5);
  l.position.set(x, 2.2, z);
  scene.add(l);
}

// MARK: Textures

function canvasTex(w: number, h: number, draw: (g: CanvasRenderingContext2D) => void) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  draw(c.getContext('2d')!);
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = renderer.capabilities.getMaxAnisotropy();
  return t;
}

function dot(color: string) {
  return canvasTex(64, 64, (g) => {
    const gr = g.createRadialGradient(32, 32, 0, 32, 32, 32);
    gr.addColorStop(0, color); gr.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = gr; g.fillRect(0, 0, 64, 64);
  });
}

function rinkTexture() {
  const ppm = 700, W = RINK.width * ppm, L = RINK.length * ppm;
  return canvasTex(W, L, (g) => {
    const bg = g.createRadialGradient(W / 2, L / 2, 0, W / 2, L / 2, L * 0.62);
    bg.addColorStop(0, '#13203f'); bg.addColorStop(1, '#060b1a');
    g.fillStyle = bg; g.fillRect(0, 0, W, L);
    g.fillStyle = 'rgba(90,150,230,0.22)';
    const p = ppm * 0.045;
    for (let y = p / 2; y < L; y += p) for (let x = p / 2; x < W; x += p) { g.beginPath(); g.arc(x, y, 1.8, 0, Math.PI * 2); g.fill(); }
    const neon = (color: string, w: number, path: () => void) => {
      g.save(); g.shadowColor = color; g.shadowBlur = w * 3; g.strokeStyle = color; g.lineWidth = w; path(); g.stroke(); g.restore();
      g.strokeStyle = 'rgba(255,255,255,0.55)'; g.lineWidth = w * 0.3; path(); g.stroke();
    };
    neon('rgba(240,248,255,0.8)', 6, () => { g.beginPath(); g.moveTo(0, L / 2); g.lineTo(W, L / 2); });
    const r = ppm * 0.19;
    neon('rgba(240,248,255,0.8)', 5, () => { g.beginPath(); g.arc(W / 2, L / 2, r, 0, Math.PI * 2); });
    // Centre faceoff dot.
    g.fillStyle = 'rgba(240,248,255,0.85)'; g.beginPath(); g.arc(W / 2, L / 2, ppm * 0.014, 0, Math.PI * 2); g.fill();
    const gr = GHW * ppm * 1.45;
    neon('#8f66ff', 6, () => { g.beginPath(); g.arc(W / 2, 0, gr, 0, Math.PI); });
    neon('#00e0ff', 6, () => { g.beginPath(); g.arc(W / 2, L, gr, Math.PI, Math.PI * 2); });
    for (const [fy, c] of [[L * 0.29, '#8f66ff'], [L * 0.71, '#00e0ff']] as const) {
      g.fillStyle = c; g.beginPath(); g.arc(W / 2, fy, 7, 0, Math.PI * 2); g.fill();
    }
  });
}

// MARK: Rink

const glowMat = (c: number, i = 1) => new THREE.MeshBasicMaterial({ color: new THREE.Color(c).multiplyScalar(i), toneMapped: false });
const addSprite = (tex: THREE.Texture) => new THREE.MeshBasicMaterial({ map: tex, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false });

function railShape(sideSignX: number, t = RAIL_T) {
  const hw = HW, hl = HL, cr = RINK.cornerRadius, g = GHW;
  const pts: [number, number][] = [];
  const arc = (cx: number, cy: number, r: number, a0: number, a1: number) => {
    for (let i = 0; i <= 12; i++) { const a = a0 + (a1 - a0) * i / 12; pts.push([cx + r * Math.cos(a), cy + r * Math.sin(a)]); }
  };
  pts.push([-g, -hl]);
  arc(-(hw - cr), -(hl - cr), cr, -Math.PI / 2, -Math.PI);
  arc(-(hw - cr), hl - cr, cr, Math.PI, Math.PI / 2);
  pts.push([-g, hl], [-g, hl + t]);
  arc(-(hw - cr), hl - cr, cr + t, Math.PI / 2, Math.PI);
  arc(-(hw - cr), -(hl - cr), cr + t, -Math.PI, -Math.PI / 2);
  pts.push([-g, -hl - t]);
  // Shape space: (x, -rinkY), mirrored in x for the right half.
  const shape = new THREE.Shape(pts.map(([x, y]) => new THREE.Vector2(sideSignX < 0 ? x : -x, -y)));
  return shape;
}

const goalFlash: THREE.Mesh[] = [];
/** Pocket floor: team colour glowing at the back, dark at the mouth (a lit recess). */
function pocketTex(color: number, sg: number) {
  const c = new THREE.Color(color);
  const rgb = `${Math.round(c.r * 255)},${Math.round(c.g * 255)},${Math.round(c.b * 255)}`;
  return canvasTex(64, 128, (g) => {
    const gr = g.createLinearGradient(0, 0, 0, 128);
    // Plane v=1 (top of the image) is the far side of the plane (-z).
    const back = sg > 0 ? 128 : 0;
    gr.addColorStop(back ? 1 : 0, `rgba(${rgb},0.55)`);
    gr.addColorStop(back ? 0.72 : 0.28, `rgba(${rgb},0.08)`);
    gr.addColorStop(back ? 0 : 1, 'rgba(1,2,5,1)');
    g.fillStyle = '#020409'; g.fillRect(0, 0, 64, 128);
    g.fillStyle = gr; g.fillRect(0, 0, 64, 128);
  });
}
function buildRink() {
  const g = new THREE.Group();
  const surf = new THREE.Mesh(new THREE.PlaneGeometry(RINK.width, RINK.length), new THREE.MeshBasicMaterial({ map: rinkTexture(), toneMapped: false }));
  surf.rotation.x = -Math.PI / 2;
  surf.position.y = SURF;
  g.add(surf);
  const top = new THREE.MeshStandardMaterial({ color: 0x141b29, metalness: 0.7, roughness: 0.28 });
  const body = new THREE.MeshStandardMaterial({ color: 0x0d111a, metalness: 0.85, roughness: 0.35 });
  for (const s of [-1, 1]) {
    // Rails reach down to the cabinet so the goal recesses below the surface are walled in.
    // A bevel rounds the top edges; bevelOffset keeps the footprint on the collision boundary.
    const bv = 0.008;
    const geo = new THREE.ExtrudeGeometry(railShape(s), { depth: RAIL_H + POCKET_DROP + 0.01 - bv, bevelEnabled: true, bevelThickness: bv, bevelSize: bv, bevelOffset: -bv, bevelSegments: 3, curveSegments: 4 });
    const m = new THREE.Mesh(geo, [top, body]);
    m.rotation.x = -Math.PI / 2;
    m.position.y = SURF - POCKET_DROP - 0.01;
    g.add(m);
    // Neon lip along the inner edge of the rail.
    const lip = new THREE.Mesh(new THREE.ExtrudeGeometry(railShape(s, 0.006), { depth: 0.002, bevelEnabled: false }), glowMat(0x7ff3ff, 1.25));
    lip.rotation.x = -Math.PI / 2;
    lip.position.y = SURF + RAIL_H - 0.004;
    g.add(lip);
  }
  for (const side of [NEAR, FAR] as Side[]) {
    const sg = sideSign(side), color = side === NEAR ? CYAN : VIOLET;
    // Recessed goal pocket: the opening drops into a dark well with a lit back wall in
    // the team colour, so the mouth reads at a glance.
    const D = POCKET_DEPTH, gw = RINK.goalWidth;
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(gw, D), new THREE.MeshBasicMaterial({ map: pocketTex(color, sg), toneMapped: false }));
    floor.rotation.x = -Math.PI / 2;
    floor.position.set(0, SURF - POCKET_DROP, sg * (HL + D / 2));
    const back = new THREE.Mesh(new THREE.PlaneGeometry(gw, POCKET_DROP + RAIL_H), glowMat(color, 0.4));
    back.material.side = THREE.DoubleSide;
    back.position.set(0, SURF + (RAIL_H - POCKET_DROP) / 2, sg * (HL + D));
    g.add(floor, back);
    for (const sx of [-1, 1]) {
      const wall = new THREE.Mesh(new THREE.PlaneGeometry(D, POCKET_DROP + RAIL_H), new THREE.MeshBasicMaterial({ color: new THREE.Color(color).multiplyScalar(0.18), toneMapped: false, side: THREE.DoubleSide }));
      wall.rotation.y = Math.PI / 2;
      wall.position.set(sx * GHW, SURF + (RAIL_H - POCKET_DROP) / 2, sg * (HL + D / 2));
      g.add(wall);
      // Housing round the part of the pocket that sticks out past the rail.
      const house = new THREE.Mesh(new THREE.BoxGeometry(0.05, POCKET_DROP + RAIL_H + 0.01, D - RAIL_T + 0.02), body);
      house.position.set(sx * (GHW + 0.025), SURF + (RAIL_H - POCKET_DROP) / 2, sg * (HL + RAIL_T + (D - RAIL_T) / 2));
      g.add(house);
      // Glowing posts mark the edges of the opening.
      const post = new THREE.Mesh(new THREE.CylinderGeometry(0.011, 0.011, RAIL_H + 0.012, 16), glowMat(color, 1.8));
      post.position.set(sx * GHW, SURF + (RAIL_H + 0.012) / 2, sg * HL);
      g.add(post);
    }
    const backHouse = new THREE.Mesh(new THREE.BoxGeometry(gw + 0.1, POCKET_DROP + RAIL_H + 0.01, 0.03), body);
    backHouse.position.set(0, SURF + (RAIL_H - POCKET_DROP) / 2, sg * (HL + D + 0.015));
    g.add(backHouse);
    // Lit outline of the recess on top of the end wall, so the opening reads at either end.
    const edge = (w: number, d: number, x: number, z: number) => {
      const e = new THREE.Mesh(new THREE.PlaneGeometry(w, d), glowMat(color, 1.5));
      e.rotation.x = -Math.PI / 2; e.position.set(x, SURF + RAIL_H + 0.0015, z); g.add(e);
    };
    for (const sx of [-1, 1]) edge(0.006, D, sx * (GHW + 0.003), sg * (HL + D / 2));
    edge(gw + 0.012, 0.006, 0, sg * (HL + D + 0.003));
    // Goal line across the mouth.
    const line = new THREE.Mesh(new THREE.PlaneGeometry(gw, 0.012), glowMat(color, 1.8));
    line.rotation.x = -Math.PI / 2;
    line.position.set(0, SURF + 0.001, sg * HL);
    g.add(line);
    const flash = new THREE.Mesh(new THREE.PlaneGeometry(RINK.goalWidth * 3.4, 0.6), addSprite(dot(side === NEAR ? 'rgba(0,224,255,1)' : 'rgba(143,102,255,1)')));
    flash.rotation.x = -Math.PI / 2;
    flash.position.set(0, SURF + 0.003, sg * (HL - 0.06));
    (flash.material as THREE.MeshBasicMaterial).opacity = 0;
    g.add(flash);
    goalFlash[side] = flash;
  }
  // Cabinet: a rounded slab under the rails.
  const cw = HW + RAIL_T + APRON, cl = CAB_HL, cr = RINK.cornerRadius + RAIL_T + APRON;
  const cs = new THREE.Shape();
  cs.moveTo(-cw + cr, -cl); cs.lineTo(cw - cr, -cl); cs.quadraticCurveTo(cw, -cl, cw, -cl + cr);
  cs.lineTo(cw, cl - cr); cs.quadraticCurveTo(cw, cl, cw - cr, cl); cs.lineTo(-cw + cr, cl);
  cs.quadraticCurveTo(-cw, cl, -cw, cl - cr); cs.lineTo(-cw, -cl + cr); cs.quadraticCurveTo(-cw, -cl, -cw + cr, -cl);
  const cab = new THREE.Mesh(new THREE.ExtrudeGeometry(cs, { depth: CAB_DROP - POCKET_DROP - 0.01 - 0.024, bevelEnabled: true, bevelThickness: 0.012, bevelSize: 0.012, bevelOffset: -0.012, bevelSegments: 3 }),
    new THREE.MeshStandardMaterial({ color: 0x0c101a, metalness: 0.75, roughness: 0.32 }));
  cab.rotation.x = -Math.PI / 2;
  cab.position.y = SURF - CAB_DROP + 0.012;
  // Lower plinth, inset, so the cabinet reads as a beveled slab.
  const plinth = new THREE.Mesh(new THREE.BoxGeometry(cw * 2 - 0.08, 0.05, cl * 2 - 0.08), new THREE.MeshStandardMaterial({ color: 0x080a10, metalness: 0.6, roughness: 0.5 }));
  plinth.position.y = SURF - CAB_DROP - 0.02;
  g.add(plinth);
  g.add(cab);
  const legMat = new THREE.MeshStandardMaterial({ color: 0x14161c, metalness: 0.9, roughness: 0.4 });
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
    const leg = new THREE.Mesh(new THREE.BoxGeometry(0.07, SURF - CAB_DROP, 0.07), legMat);
    leg.position.set(sx * (HW - 0.05), (SURF - CAB_DROP) / 2, sz * (HL - 0.1));
    g.add(leg);
  }
  const pool = new THREE.Mesh(new THREE.PlaneGeometry(RINK.width * 2.4, RINK.length * 1.6), addSprite(dot('rgba(0,200,255,0.45)')));
  pool.rotation.x = -Math.PI / 2;
  pool.position.y = 0.004;
  g.add(pool);
  return g;
}

function buildArena() {
  const g = new THREE.Group();
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(60, 60), new THREE.MeshStandardMaterial({ color: 0x070a12, metalness: 0.4, roughness: 0.6 }));
  floor.rotation.x = -Math.PI / 2;
  g.add(floor);
  const pillarMat = new THREE.MeshStandardMaterial({ color: 0x12151c, metalness: 0.8, roughness: 0.45 });
  for (let i = 0; i < 14; i++) {
    const a = i / 14 * Math.PI * 2, r = 8.5;
    const p = new THREE.Mesh(new THREE.BoxGeometry(0.45, 7, 0.45), pillarMat);
    p.position.set(Math.sin(a) * r * 0.85, 3.5, Math.cos(a) * r);
    p.rotation.y = a;
    const strip = new THREE.Mesh(new THREE.BoxGeometry(0.06, 6.2, 0.47), glowMat(i % 2 ? VIOLET : CYAN, 0.55));
    p.add(strip);
    g.add(p);
  }
  // Brand board above the far end.
  const board = new THREE.Mesh(new THREE.PlaneGeometry(5, 1.625), new THREE.MeshBasicMaterial({ map: wordmarkTexture(1600, 520, true), toneMapped: false, transparent: true }));
  board.position.set(0, 5.2, -9);
  g.add(board);
  return g;
}

/** NEON SLAPSHOT title lettering on a lit board. */
function wordmarkTexture(w: number, h: number, frame = false) {
  return canvasTex(w, h, (g) => {
    if (frame) {
      g.fillStyle = 'rgba(4,7,15,0.9)'; g.fillRect(0, 0, w, h);
      g.strokeStyle = '#00d8ff'; g.lineWidth = 6; g.strokeRect(8, 8, w - 16, h - 16);
    }
    drawWordmark(g, w, h);
  });
}

// MARK: Mallets and puck

function buildMallet(color: number) {
  const g = new THREE.Group();
  const R = PHYS.malletRadius;
  const shell = new THREE.MeshStandardMaterial({ color: 0x151a24, metalness: 0.6, roughness: 0.3 });
  const base = new THREE.Mesh(new THREE.CylinderGeometry(R * 0.97, R, 0.022, 40), shell);
  base.position.y = 0.011;
  g.add(base);
  const rim = new THREE.Mesh(new THREE.TorusGeometry(R * 0.93, 0.007, 10, 48), glowMat(color, 1.6));
  rim.rotation.x = Math.PI / 2; rim.position.y = 0.022;
  g.add(rim);
  const dome = new THREE.Mesh(new THREE.SphereGeometry(R * 0.75, 32, 12, 0, Math.PI * 2, 0, Math.PI / 2),
    new THREE.MeshStandardMaterial({ color, emissive: color, emissiveIntensity: 0.35, metalness: 0.3, roughness: 0.25 }));
  dome.scale.y = 0.35; dome.position.y = 0.022;
  g.add(dome);
  const stem = new THREE.Mesh(new THREE.CylinderGeometry(R * 0.28, R * 0.34, 0.045, 24), shell);
  stem.position.y = 0.05;
  g.add(stem);
  const knob = new THREE.Mesh(new THREE.SphereGeometry(R * 0.42, 24, 16), new THREE.MeshStandardMaterial({ color: 0x1d2330, metalness: 0.5, roughness: 0.3 }));
  knob.scale.y = 0.75; knob.position.y = 0.085;
  g.add(knob);
  const cap = new THREE.Mesh(new THREE.CircleGeometry(R * 0.2, 24), glowMat(color, 1.4));
  cap.rotation.x = -Math.PI / 2; cap.position.y = 0.112;
  g.add(cap);
  const glow = new THREE.Mesh(new THREE.PlaneGeometry(R * 4.2, R * 4.2), addSprite(dot(`rgba(${(color >> 16) & 255},${(color >> 8) & 255},${color & 255},0.55)`)));
  glow.rotation.x = -Math.PI / 2; glow.position.y = 0.002;
  g.add(glow);
  g.userData = { rim: rim.material, cap: cap.material, glow: glow.material, color };
  return g;
}

const rink = buildRink();
scene.add(rink, buildArena());
const mallets = [buildMallet(CYAN), buildMallet(VIOLET)];
scene.add(...mallets);
const puckR = PHYS.puckRadius;
// The puck: a low-profile disc in warm orange with a bright edge, so it never
// reads as either mallet (cyan = you, purple = CPU).
const PUCK_H = 0.011;
const puck = new THREE.Group();
{
  const body = new THREE.Mesh(new THREE.CylinderGeometry(puckR, puckR, PUCK_H, 48), [
    glowMat(WARM, 1.0), glowMat(WARM, 1.15), glowMat(0x331a00, 1)]);
  body.position.y = PUCK_H / 2;
  puck.add(body);
  const edge = new THREE.Mesh(new THREE.RingGeometry(puckR * 0.8, puckR, 48), glowMat(0xffe3b0, 1.7));
  edge.rotation.x = -Math.PI / 2; edge.position.y = PUCK_H + 0.0008;
  const inner = new THREE.Mesh(new THREE.RingGeometry(puckR * 0.36, puckR * 0.44, 40), glowMat(0xffb45c, 1.3));
  inner.rotation.x = -Math.PI / 2; inner.position.y = PUCK_H + 0.0006;
  puck.add(edge, inner);
  const halo = new THREE.Mesh(new THREE.PlaneGeometry(puckR * 4, puckR * 4), addSprite(dot('rgba(255,160,60,0.6)')));
  halo.rotation.x = -Math.PI / 2; halo.position.y = 0.002;
  puck.add(halo);
}
scene.add(puck);
// Glowing trail: a ribbon through the puck's actual path (rail contacts included, so it bends
// at the rail). Normal shots leave a faint, short trail; slapshots a brighter, longer streak.
const TRAIL_MAX = 48;
const TRAIL = { normal: { life: 0.1, glow: 0.5, width: 0.55 }, slap: { life: 0.24, glow: 1.1, width: 0.85 } };
const trailPts: { x: number; z: number; age: number }[] = [];
let trailSlap = false;
const trailGeo = new THREE.BufferGeometry();
trailGeo.setAttribute('position', new THREE.BufferAttribute(new Float32Array(TRAIL_MAX * 2 * 3), 3));
trailGeo.setAttribute('color', new THREE.BufferAttribute(new Float32Array(TRAIL_MAX * 2 * 3), 3));
{
  const idx: number[] = [];
  for (let i = 0; i < TRAIL_MAX - 1; i++) { const a = i * 2; idx.push(a, a + 1, a + 2, a + 1, a + 3, a + 2); }
  trailGeo.setIndex(idx);
}
const trailMesh = new THREE.Mesh(trailGeo, new THREE.MeshBasicMaterial({ vertexColors: true, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false, side: THREE.DoubleSide }));
trailMesh.frustumCulled = false;
scene.add(trailMesh);
function clearTrail() { trailPts.length = 0; trailGeo.setDrawRange(0, 0); }
function pushTrail(x: number, z: number) {
  const l = trailPts[trailPts.length - 1];
  if (l && Math.hypot(l.x - x, l.z - z) < 0.004) return;
  trailPts.push({ x, z, age: 0 });
  if (trailPts.length > TRAIL_MAX) trailPts.shift();
}
function drawTrail(head: Vec | null) {
  const style = trailSlap ? TRAIL.slap : TRAIL.normal;
  const pts = head ? [...trailPts, { x: head.x, z: head.y, age: 0 }] : trailPts;
  const n = Math.min(pts.length, TRAIL_MAX);
  const pos = trailGeo.attributes.position.array as Float32Array, col = trailGeo.attributes.color.array as Float32Array;
  const base = new THREE.Color(0xff8a1a);
  for (let i = 0; i < n; i++) {
    const p = pts[pts.length - n + i];
    const a = pts[Math.max(0, pts.length - n + i - 1)], b = pts[Math.min(pts.length - 1, pts.length - n + i + 1)];
    let dx = b.x - a.x, dz = b.z - a.z; const L = Math.hypot(dx, dz) || 1; dx /= L; dz /= L;
    const k = Math.max(0, 1 - p.age / style.life) * (i / Math.max(1, n - 1));   // fades with age and toward the tail
    const w = puckR * style.width * (0.25 + 0.75 * k);
    const y = SURF + 0.003;
    pos.set([p.x - dz * w, y, p.z + dx * w, p.x + dz * w, y, p.z - dx * w], i * 6);
    const c = style.glow * k;
    col.set([base.r * c, base.g * c, base.b * c, base.r * c, base.g * c, base.b * c], i * 6);
  }
  trailGeo.attributes.position.needsUpdate = true; trailGeo.attributes.color.needsUpdate = true;
  trailGeo.setDrawRange(0, Math.max(0, n - 1) * 6);
}

// Route trace for bank goals: the puck's path since the scorer's last strike.
const route: { x: number; z: number }[] = [];
const routeLine = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color: 0xffb45c, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false }));
routeLine.visible = false;
scene.add(routeLine);
let routeLife = 0;
function showRoute(end: Vec) {
  const pts = [...route, { x: end.x, z: end.y }].map((p) => new THREE.Vector3(p.x, SURF + 0.004, p.z));
  routeLine.geometry.dispose();
  routeLine.geometry = new THREE.BufferGeometry().setFromPoints(pts);
  routeLine.visible = true; routeLife = 1;
}

// Contact flash: one ring that pops at the point of impact.
const flashRing = new THREE.Mesh(new THREE.RingGeometry(0.7, 1, 40), new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false }));
flashRing.rotation.x = -Math.PI / 2;
flashRing.visible = false;
scene.add(flashRing);
let flashLife = 0;

// Hit sparks: a small pool of additive sprites.
const sparkTex = dot('rgba(200,245,255,1)');
const sparks = Array.from({ length: 40 }, () => {
  const s = new THREE.Sprite(new THREE.SpriteMaterial({ map: sparkTex, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false }));
  s.visible = false; scene.add(s);
  return { s, v: new THREE.Vector3(), life: 0 };
});
let sparkNext = 0;
function burst(p: Vec, power: number, color: number) {
  const n = 6 + Math.round(power * 8);
  for (let i = 0; i < n; i++) {
    const k = sparks[sparkNext++ % sparks.length];
    k.s.visible = true;
    k.s.position.set(p.x, SURF + 0.02, p.y);
    const a = Math.random() * Math.PI * 2, sp = 0.4 + Math.random() * 1.4 * (0.5 + power);
    k.v.set(Math.cos(a) * sp, 0.3 + Math.random() * 0.8, Math.sin(a) * sp);
    k.life = 1;
    (k.s.material as THREE.SpriteMaterial).color.setHex(color);
    k.s.scale.setScalar(0.03);
  }
}

// MARK: Audio (synthesised; starts on the first tap, as iOS requires)

let audio: AudioContext | null = null;
function unlockAudio() {
  if (!audio) { try { audio = new AudioContext(); } catch { audio = null; } }
  audio?.resume?.();
}
function tone(freqs: number[], dur: number, vol: number, type: OscillatorType = 'sine', noise = 0) {
  if (!audio || !settings.sound) return;
  const t0 = audio.currentTime, out = audio.createGain();
  out.gain.setValueAtTime(vol, t0);
  out.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
  out.connect(audio.destination);
  for (const f of freqs) {
    const o = audio.createOscillator(); o.type = type; o.frequency.value = f; o.connect(out); o.start(t0); o.stop(t0 + dur);
  }
  if (noise > 0) {
    const len = Math.floor(audio.sampleRate * Math.min(dur, 0.06));
    const buf = audio.createBuffer(1, len, audio.sampleRate), d = buf.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = (Math.random() * 2 - 1) * Math.exp(-i / (len * 0.15)) * noise;
    const src = audio.createBufferSource(); src.buffer = buf; src.connect(out); src.start(t0);
  }
}
const sfx = {
  mallet: (k: number) => tone([900 + 700 * k, 380], 0.07, 0.25 + 0.4 * k, 'triangle', 1),
  wall: (k: number) => tone([220 + 120 * k], 0.09, 0.15 + 0.3 * k, 'sine', 0.7),
  goal: (won: boolean) => won ? (tone([523, 659, 784], 0.5, 0.25, 'sawtooth'), setTimeout(() => tone([1046], 0.5, 0.2, 'square'), 180))
    : tone([330, 247], 0.6, 0.25, 'sawtooth'),
  tick: () => tone([2400], 0.04, 0.15),
  ouch: () => tone([520, 180], 0.16, 0.3, 'square', 0.4),
  bank: () => [784, 1175].forEach((f, i) => setTimeout(() => tone([f], 0.18, 0.2, 'triangle'), i * 90)),
  win: () => [523, 659, 784, 1046].forEach((f, i) => setTimeout(() => tone([f, f * 2], 0.35, 0.18, 'triangle'), i * 140)),
  lose: () => [659, 587, 523, 440].forEach((f, i) => setTimeout(() => tone([f], 0.35, 0.18, 'triangle'), i * 160)),
};

// MARK: Game state

type Screen = 'menu' | 'play' | 'paused' | 'results';
let screen: Screen = 'menu';
let game = attractGame();
let shake = 0;
let tutorial = !settings.tutorialDone;

function attractGame() {
  const seed = Math.floor(Math.random() * 1e9);
  return new Game({ mode: 'match', difficulty: 'normal', goalsToWin: 99, seed },
    new AIDriver(NEAR, PROFILES.normal, seed + 1), new AIDriver(FAR, PROFILES.normal, seed + 2));
}

// Home screen artwork: the puck banks off the near rail into the far goal, on a loop.
const LOOP = 2.6;
function bankScene(t: number) {
  const r = puckR, x0 = -0.22, y0 = 0.5, bx = HW - r, by = -0.12, gx = 0.03, gy = -HL - 0.07;
  const strike = 0.35, d1 = Math.hypot(bx - x0, by - y0), d2 = Math.hypot(gx - bx, gy - by), v = 2.4;
  const t1 = strike + d1 / v, t2 = t1 + d2 / v;
  let p: Vec, moving = true;
  if (t < strike) { p = { x: x0, y: y0 }; moving = false; }
  else if (t < t1) { const k = (t - strike) * v / d1; p = { x: x0 + (bx - x0) * k, y: y0 + (by - y0) * k }; }
  else if (t < t2) { const k = (t - t1) * v / d2; p = { x: bx + (gx - bx) * k, y: by + (gy - by) * k }; }
  else { p = { x: gx, y: gy }; moving = false; }
  // Cyan mallet flicks through the puck; purple mallet reacts late.
  const ks = Math.min(1, Math.max(0, (t - strike + 0.15) / 0.3));
  const near = { x: x0 - 0.1 + 0.13 * ks, y: y0 + 0.15 - 0.17 * ks };
  const kf = Math.min(1, Math.max(0, (t - t1) / 0.6));
  const far = { x: -0.18 + 0.08 * kf, y: -HL + 0.25 };
  return { p, moving, near, far, bankAt: t1, goalAt: t2, bank: { x: HW, y: by } };
}

type Mode = 'match' | 'practice' | 'bankChallenge';
function startGame(mode: Mode, objective = false) {
  unlockAudio(); sfx.tick();
  game = new Game({ mode, difficulty: settings.difficulty, goalsToWin: GOALS_TO_WIN, seed: Math.floor(Math.random() * 1e9) });
  screen = objective ? 'paused' : 'play';
  show('menu', false); show('results', false); show('pause', false); show('practiceSheet', false); show('hud', true);
  show('objective', objective);
  fitCamera();
  clearTrail(); routeLine.visible = false; route.length = 0;
  const challenge = mode === 'bankChallenge';
  $('label').textContent = mode === 'practice' ? 'PRACTICE' : challenge ? 'BANK SHOT' : `FIRST TO ${GOALS_TO_WIN}`;
  $('youName').textContent = challenge ? 'SHOT' : 'YOU';
  $('cpuName').textContent = mode === 'practice' ? 'SHOTS' : 'CPU';
  ($('cpu').parentElement as HTMLElement).style.visibility = challenge ? 'hidden' : 'visible';
  $('pauseLevel').textContent = mode === 'practice' ? 'Free practice' : challenge ? 'Bank Shot Challenge · 3 shots'
    : `${diffName[settings.difficulty]} CPU · First to ${GOALS_TO_WIN}`;
  tutorial = !settings.tutorialDone && !challenge;
  refreshHud();
  if (challenge) shotCue('SHOT 1 OF 3', 1500, '#eaf6ff');
  else shotCue(mode === 'practice' ? 'PRACTICE · GOALIE ONLY' : `${diffName[settings.difficulty].toUpperCase()} CPU · FACE OFF`, 1800, '#eaf6ff');
  setHint(tutorial ? 'Drag anywhere to move your mallet' : '');
}

function toMenu() {
  screen = 'menu';
  game = attractGame();
  menuT = 0;
  show('hud', false); show('pause', false); show('results', false); show('objective', false); show('practiceSheet', false); show('menu', true);
  clearTrail(); routeLine.visible = false;
  setHint('');
  fitCamera();
}

function show(id: string, on: boolean) { $(id).classList.toggle('on', on); }

function refreshHud() {
  if (game.setup.mode === 'bankChallenge') {
    $('you').textContent = `${game.challengeShot}/${BANK_CHALLENGE.shots}`;
  } else if (game.setup.mode === 'practice') {
    $('you').textContent = String(game.score[NEAR]);
    $('cpu').textContent = String(game.stats.shots);
  } else {
    $('you').textContent = String(game.score[NEAR]);
    $('cpu').textContent = String(game.score[FAR]);
  }
}

let calloutTimer = 0;
function callout(text: string, color: string) {
  const el = $('callout');
  el.textContent = text; el.style.color = color;
  el.classList.remove('pop'); void el.offsetWidth; el.classList.add('pop');
  clearTimeout(calloutTimer);
  calloutTimer = window.setTimeout(() => el.classList.remove('pop'), 1300);
}
let cueTimer = 0;
/** A brief cue under the scoreboard, out of the play area. */
function shotCue(text: string, ms = 900, color = '#00e5ff') {
  const el = $('cue');
  el.textContent = text; el.style.color = color; el.dataset.timed = '1';
  el.classList.add('on'); el.classList.remove('pulse');
  clearTimeout(cueTimer);
  cueTimer = window.setTimeout(() => { cueTimer = 0; el.classList.remove('on'); setHint(hintText); }, ms);
}
let hintText = '';
/** The tutorial hint shares the line under the scoreboard; timed cues take priority. */
function setHint(t: string) {
  hintText = t;
  const el = $('cue');
  if (cueTimer && el.classList.contains('on') && el.dataset.timed === '1') return;
  el.dataset.timed = '0'; el.textContent = t; el.style.color = '#00e5ff';
  el.classList.toggle('on', !!t); el.classList.toggle('pulse', !!t);
}

// Test hook (only with ?debug in the URL): a manual clock and an event log, for automated checks.
let manualClock = false;
const debugLog: { t: number; kind: string; puck: Vec }[] = [];
if (new URLSearchParams(location.search).has('debug')) {
  (window as unknown as { __ns: unknown }).__ns = {
    get game() { return game; }, log: debugLog,
    manual() { manualClock = true; },
    tick(dt: number) { frame(last + dt * 1000); },
  };
}

function handle(events: GameEvent[]) {
  const playing = screen === 'play';
  for (const e of events) if (manualClock) debugLog.push({ t: performance.now(), kind: e.kind, puck: { ...game.world.puck.p } });
  for (const e of events) {
    switch (e.kind) {
      case 'malletHit': {
        const k = Math.min(1, e.speed / PHYS.maxPuckSpeed);
        trailSlap = k > 0.85;
        route.length = 0; route.push({ x: e.point.x, z: e.point.y });
        if (playing || screen === 'menu') sfx.mallet(k);
        burst(e.point, k, e.side === NEAR ? CYAN : VIOLET);
        flashRing.position.set(e.point.x, SURF + 0.003, e.point.y);
        (flashRing.material as THREE.MeshBasicMaterial).color.setHex(e.side === NEAR ? CYAN : VIOLET);
        flashLife = 1;
        if (playing && e.side === NEAR) { try { navigator.vibrate?.(k > 0.8 ? 14 : 6); } catch { /* not supported */ } }
        if (k > 0.75) shake = Math.max(shake, 0.25 * k);
        if (playing && e.side === NEAR && tutorial) {
          tutorial = false; settings.tutorialDone = true; saveSettings(); setHint('');
        }
        if (playing && e.side === NEAR && k > 0.85) shotCue(`SLAPSHOT · ${(e.speed * 3.6).toFixed(0)} KM/H`);
        break;
      }
      case 'wallHit': {
        sfx.wall(Math.min(1, e.impact / 4));
        // Put the exact rail contact into the trail and route, so both bend at the rail.
        const c = { x: e.point.x - Math.sign(e.point.x) * puckR * (isSideRail(e.point) ? 1 : 0), y: e.point.y - Math.sign(e.point.y) * puckR * (isSideRail(e.point) ? 0 : 1) };
        pushTrail(c.x, c.y); route.push({ x: c.x, z: c.y });
        break;
      }
      case 'ouch': {
        mallets[e.side].userData.ouch = 1;
        if (playing) {
          sfx.ouch();
          shotCue(e.side === NEAR ? 'OUCH! · SLOWED' : 'CPU OUCH!', 800, '#ff5a7a');
          if (e.side === NEAR) { try { navigator.vibrate?.([12, 40, 12]); } catch { /* not supported */ } }
        }
        break;
      }
      case 'ouchEnded': mallets[e.side].userData.ouch = 0; mallets[e.side].userData.back = 1; break;
      case 'bankGoal': {
        bankPending = true;
        flashRing.position.set(e.railPoint.x - Math.sign(e.railPoint.x) * 0.01, SURF + 0.003, e.railPoint.y);
        (flashRing.material as THREE.MeshBasicMaterial).color.setHex(WARM); flashLife = 1;
        burst(e.railPoint, 0.9, WARM);
        showRoute(game.world.puck.p);
        if (playing) sfx.bank();
        break;
      }
      case 'challengeShot':
        clearTrail(); route.length = 0;
        if (playing) shotCue(`SHOT ${e.number} OF ${BANK_CHALLENGE.shots}`, 1300, '#eaf6ff');
        break;
      case 'challengeMiss':
        if (playing) shotCue(e.direct ? 'HIT A SIDE RAIL FIRST' : 'NO GOAL', 1400, e.direct ? '#ffb45c' : '#9fb3c8');
        break;
      case 'challengeEnded':
        if (playing) window.setTimeout(() => showChallengeResult(e.cleared, e.shot), e.cleared ? 400 : 0);
        break;
      case 'goal': {
        const flash = goalFlash[e.scorer === NEAR ? FAR : NEAR];
        flashT[e.scorer === NEAR ? FAR : NEAR] = 1;
        void flash;
        shake = 0.6;
        if (playing) {
          const mine = e.scorer === NEAR, bank = bankPending;
          sfx.goal(mine);
          if (game.setup.mode === 'bankChallenge') {
            if (mine && bank) callout(`BANK GOAL!\nSHOT ${game.challengeShot} OF ${BANK_CHALLENGE.shots}`, '#ffb45c');
          } else if (game.setup.mode === 'practice') callout(mine ? (bank ? 'BANK GOAL!' : 'GOAL!') : 'CLEARED', mine ? (bank ? '#ffb45c' : '#00e5ff') : '#c9b8ff');
          else callout(bank ? (mine ? 'BANK GOAL!' : 'CPU BANK GOAL') : (mine ? 'GOAL!' : 'CPU SCORES'), bank ? '#ffb45c' : mine ? '#00e5ff' : '#a98bff');
        }
        bankPending = false;
        clearTrail();
        break;
      }
      case 'faceoff':
        clearTrail();
        if (playing && game.setup.mode === 'match') {
          const n = game.score[NEAR], c = game.score[FAR], g = GOALS_TO_WIN;
          if (n === g - 1 && c === g - 1) shotCue('NEXT GOAL WINS', 1500, '#ffb45c');
          else if (n === g - 1 || c === g - 1) shotCue('MATCH POINT', 1500, n === g - 1 ? '#00e5ff' : '#a98bff');
          else if (e.receiver === NEAR) shotCue('YOUR PUCK', 1200, '#eaf6ff');
        }
        break;
      case 'matchWon':
        if (playing) showResults();
        else game = attractGame();
        break;
      default: break;
    }
  }
  if (playing && events.length) refreshHud();
}

let bankPending = false;
function showChallengeResult(cleared: boolean, shot: number) {
  if (screen !== 'play') return;
  screen = 'results';
  cleared ? sfx.win() : sfx.lose();
  $('resTitle').textContent = cleared ? 'CLEARED!' : 'NO BANK';
  $('resTitle').style.color = cleared ? '#ffb45c' : '#a98bff';
  $('resScore').textContent = cleared ? `Bank goal on shot ${shot} of ${BANK_CHALLENGE.shots}` : `No bank in ${BANK_CHALLENGE.shots} shots`;
  $('resStats').innerHTML = cleared
    ? (shot > 1 ? '<p class="tip">Retry for a first-shot clear, or try the other rail.</p>' : '<p class="tip">First-shot clear! Try it off the other rail.</p>')
    : '<p class="tip">Aim at the side rail so the puck comes off it toward the goal, past the defender.</p>';
  $('again').textContent = 'RETRY';
  show('results', true);
}

function showResults() {
  $('again').textContent = 'PLAY AGAIN';
  screen = 'results';
  const won = game.winner === NEAR, st = game.stats;
  won ? sfx.win() : sfx.lose();
  $('resTitle').textContent = won ? 'VICTORY' : 'DEFEAT';
  $('resTitle').style.color = won ? '#00e5ff' : '#a98bff';
  $('resScore').textContent = `${game.score[NEAR]} – ${game.score[FAR]}`;
  const rows: [string, string][] = [
    ['Shots on goal', `${st.shotsOnGoal} of ${st.shots}`],
    ['Fastest shot', `${(st.fastest * 3.6).toFixed(0)} km/h`],
    ['Saves', String(st.saves)],
    ['Longest rally', `${st.longestRally} hits`],
  ];
  $('resStats').innerHTML = rows.map(([a, b]) => `<div><span>${a}</span><b>${b}</b></div>`).join('');
  show('results', true);
}

// MARK: Input: drag anywhere, the mallet follows the finger

const ray = new THREE.Raycaster();
const plane = new THREE.Plane(new THREE.Vector3(0, 1, 0), -(SURF + 0.02));
const hit = new THREE.Vector3();
let pointerId: number | null = null;
const FINGER_OFFSET = 0.06; // mallet sits a little ahead of the fingertip so the finger never hides it

function pointerToRink(e: PointerEvent): Vec | null {
  const r = canvas.getBoundingClientRect();
  const ndc = new THREE.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1);
  ray.setFromCamera(ndc, camera);
  if (!ray.ray.intersectPlane(plane, hit)) return null;
  const touch = e.pointerType === 'touch';
  return { x: hit.x, y: hit.z - (touch ? FINGER_OFFSET : 0) };
}
canvas.addEventListener('pointerdown', (e) => {
  unlockAudio();
  if (screen !== 'play' || pointerId !== null) return;
  pointerId = e.pointerId;
  canvas.setPointerCapture(e.pointerId);
  const p = pointerToRink(e);
  if (p && game.player) game.player.finger = p;
  e.preventDefault();
});
canvas.addEventListener('pointermove', (e) => {
  if (screen !== 'play') return;
  if (pointerId !== null && e.pointerId !== pointerId) return;
  if (pointerId === null && e.pointerType === 'touch') return;
  const p = pointerToRink(e);
  if (p && game.player) game.player.finger = p;
});
const release = (e: PointerEvent) => { if (e.pointerId === pointerId) pointerId = null; };
canvas.addEventListener('pointerup', release);
canvas.addEventListener('pointercancel', release);

// MARK: Buttons

const diffs: Difficulty[] = ['easy', 'normal', 'hard'];

function segment(id: string, values: (string | number)[], current: () => string | number, set: (v: any) => void) {
  const el = $(id);
  const draw = () => el.querySelectorAll('button').forEach((b, i) => b.setAttribute('aria-pressed', String(values[i] === current())));
  el.querySelectorAll('button').forEach((b, i) => b.addEventListener('click', () => { unlockAudio(); sfx.tick(); set(values[i]); saveSettings(); draw(); }));
  draw();
}
segment('diff', diffs, () => settings.difficulty, (v) => (settings.difficulty = v));
$('play').addEventListener('click', () => startGame('match'));
$('practice').addEventListener('click', () => { unlockAudio(); sfx.tick(); show('practiceSheet', true); });
$('freePractice').addEventListener('click', () => startGame('practice'));
$('bankChallenge').addEventListener('click', () => startGame('bankChallenge', true));
$('practiceClose').addEventListener('click', () => show('practiceSheet', false));
$('objectiveStart').addEventListener('click', () => { sfx.tick(); show('objective', false); screen = 'play'; });
$('howBtn').addEventListener('click', () => { unlockAudio(); sfx.tick(); show('how', true); });
$('howClose').addEventListener('click', () => show('how', false));
const soundBtn = $('sound');
const SPEAKER = '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor"/>';
const drawSound = () => {
  soundBtn.innerHTML = SPEAKER + (settings.sound
    ? '<path d="M16 8.5a5 5 0 0 1 0 7M18.5 6a8.5 8.5 0 0 1 0 12" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/></svg>'
    : '<path d="M16 9l6 6M22 9l-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>');
  soundBtn.setAttribute('aria-pressed', String(settings.sound));
  soundBtn.setAttribute('aria-label', settings.sound ? 'Sound on' : 'Sound off');
};
soundBtn.addEventListener('click', () => { unlockAudio(); settings.sound = !settings.sound; saveSettings(); drawSound(); sfx.tick(); });
drawSound();
$('pauseBtn').addEventListener('click', () => { if (screen === 'play') { screen = 'paused'; show('pause', true); sfx.tick(); } });
$('resume').addEventListener('click', () => { screen = 'play'; show('pause', false); sfx.tick(); });
$('restart').addEventListener('click', () => startGame(game.setup.mode));
$('again').addEventListener('click', () => startGame(game.setup.mode));
for (const id of ['quit', 'menuBtn']) $(id).addEventListener('click', () => { sfx.tick(); toMenu(); });
document.addEventListener('visibilitychange', () => { if (document.hidden && screen === 'play') { screen = 'paused'; show('pause', true); } });

// Studio footer: the Cnmbuck Orb beside the studio name.
{
  const c = $<HTMLCanvasElement>('orbMark');
  drawOrbIcon(c.getContext('2d')!, c.width);
}

// MARK: Camera

// Play: high and nearly overhead, so the far end shrinks only ~10% and the far goal is easy to aim at.
const camPlay = new THREE.Vector3(0, SURF + 3.6, 0.95), lookPlay = new THREE.Vector3(0, SURF, 0.04);
// Home screen: a three-quarter view of the whole table.
const camMenu = new THREE.Vector3(1.35, SURF + 1.75, 2.25), lookMenu = new THREE.Vector3(0, SURF - 0.12, 0);
const CW = HW + RAIL_T + APRON;
const tableTop = [[-CW, -CAB_HL], [CW, -CAB_HL], [-CW, CAB_HL], [CW, CAB_HL]].map(([x, z]) => new THREE.Vector3(x, SURF + RAIL_H, z));
const tableAll = [...tableTop, ...[[-CW, -CAB_HL], [CW, -CAB_HL], [-CW, CAB_HL], [CW, CAB_HL]].map(([x, z]) => new THREE.Vector3(x * 0.92, 0, z * 0.92))];

/** Point the camera at `look` from `pos`, then set the field of view and shift the projection so
 * `pts` exactly fill `rect` (CSS pixels) on the full-screen canvas. Raycasts stay correct because
 * the inverse projection is rebuilt too. */
function fitView(pos: THREE.Vector3, look: THREE.Vector3, pts: THREE.Vector3[], rect: { x: number; y: number; w: number; h: number }, alignBottom = false) {
  const W = window.innerWidth, H = window.innerHeight;
  camera.aspect = W / H;
  camera.position.copy(pos); camera.lookAt(look);
  camera.fov = 40; camera.updateProjectionMatrix(); camera.updateMatrixWorld();
  const pr = pts.map((p) => p.clone().project(camera));
  const minX = Math.min(...pr.map((p) => p.x)), maxX = Math.max(...pr.map((p) => p.x));
  const minY = Math.min(...pr.map((p) => p.y)), maxY = Math.max(...pr.map((p) => p.y));
  const rx0 = rect.x / W * 2 - 1, rx1 = (rect.x + rect.w) / W * 2 - 1;
  const ry0 = 1 - (rect.y + rect.h) / H * 2, ry1 = 1 - rect.y / H * 2;
  const k = Math.max((maxX - minX) / (rx1 - rx0), (maxY - minY) / (ry1 - ry0));
  camera.fov = 2 * Math.atan(Math.tan(THREE.MathUtils.degToRad(20)) * k) * 180 / Math.PI;
  camera.updateProjectionMatrix();
  const e = camera.projectionMatrix.elements;
  e[8] -= (rx0 + rx1) / 2 - (minX + maxX) / 2 / k;
  // Vertical: centre, or with alignBottom, sit the table on the bottom of the rect.
  // With alignBottom, most of any spare height goes above the table (a little stays below).
  const slack = (ry1 - ry0) - (maxY - minY) / k;
  e[9] -= alignBottom ? ry0 + Math.min(slack * 0.3, 0.06) - minY / k : (ry0 + ry1) / 2 - (minY + maxY) / 2 / k;
  camera.projectionMatrixInverse.copy(camera.projectionMatrix).invert();
}
function safeBottom() { return parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--sab')) || 0; }
function fitCamera() {
  const w = window.innerWidth, h = window.innerHeight;
  renderer.setSize(w, h, false);
  if (screen === 'menu') {
    const r = $('art').getBoundingClientRect();
    fitView(camMenu, lookMenu, tableAll, { x: r.left, y: r.top, w: r.width, h: Math.max(40, r.height) });
  } else {
    // The whole table, goal recesses included, between the scoreboard line and the bottom edge.
    const top = $('cue').getBoundingClientRect().bottom + 4;
    fitView(camPlay, lookPlay, tableTop, { x: 4, y: top, w: w - 8, h: h - top - Math.max(6, safeBottom()) }, true);
  }
}
addEventListener('resize', fitCamera);

let menuT = 0;

// MARK: Loop

const flashT = [0, 0];
let last = performance.now();
function frame(now: number) {
  const dt = Math.min(0.1, (now - last) / 1000);
  last = now;
  if (screen === 'play') game.advance(dt);
  handle(game.drain());

  const w = game.world;
  let pp = w.puck.p, sp = Math.hypot(w.puck.v.x, w.puck.v.y);
  if (screen === 'menu') {
    const prev = menuT;
    menuT = (menuT + dt) % LOOP;
    const b = bankScene(menuT);
    mallets[NEAR].position.set(b.near.x, SURF, b.near.y);
    mallets[FAR].position.set(b.far.x, SURF, b.far.y);
    pp = b.p; sp = b.moving ? 2.4 : 0;
    puck.visible = true;
    if (prev < b.bankAt && menuT >= b.bankAt) {
      flashRing.position.set(b.bank.x - 0.01, SURF + 0.003, b.bank.y);
      (flashRing.material as THREE.MeshBasicMaterial).color.setHex(WARM); flashLife = 1;
    }
    if (prev < b.goalAt && menuT >= b.goalAt) flashT[FAR] = 0.8;
    if (menuT < prev) clearTrail();
  } else {
    game.world.mallets.forEach((m, i) => mallets[i].position.set(m.p.x, SURF, m.p.y));
    puck.visible = w.puckActive;
  }
  puck.position.set(pp.x, SURF, pp.y);
  // Trail: from the real path; cleared whenever the puck is reset (no line from the old spot).
  const style = trailSlap ? TRAIL.slap : TRAIL.normal;
  for (const t of trailPts) t.age += dt;
  while (trailPts.length && trailPts[0].age > style.life) trailPts.shift();
  const lastT = trailPts[trailPts.length - 1];
  if (!puck.visible || (lastT && Math.hypot(lastT.x - pp.x, lastT.z - pp.y) > 0.35)) clearTrail();
  if (puck.visible && sp > 1.2) pushTrail(pp.x, pp.y);
  if (sp < 2.5) trailSlap = false;
  if (puck.visible && sp > 1.2) route.push({ x: pp.x, z: pp.y });
  drawTrail(puck.visible && sp > 1.2 ? pp : null);
  if (routeLife > 0) {
    routeLife = Math.max(0, routeLife - dt / 1.4);
    (routeLine.material as THREE.LineBasicMaterial).opacity = Math.min(1, routeLife * 2);
    routeLine.visible = routeLife > 0;
  }
  // Ouch: the hit mallet's rim turns hot pink and pulses while slowed, then flashes back.
  for (const m of mallets) {
    const u = m.userData as { rim: THREE.MeshBasicMaterial; cap: THREE.MeshBasicMaterial; color: number; ouch?: number; back?: number };
    const c = new THREE.Color(u.color);
    if (u.ouch) c.setHex(0xff3b6b).multiplyScalar(1.2 + 0.8 * Math.abs(Math.sin(now / 45)));
    else if (u.back) { u.back = Math.max(0, u.back - dt * 6); c.lerp(new THREE.Color(0xffffff), u.back).multiplyScalar(1 + u.back); }
    u.rim.color.copy(c).multiplyScalar(1.6); u.cap.color.copy(c).multiplyScalar(1.4);
  }
  // Contact flash.
  if (flashLife > 0) {
    flashLife = Math.max(0, flashLife - dt * 5);
    flashRing.visible = flashLife > 0;
    const r = PHYS.puckRadius * (1 + (1 - flashLife) * 2.2);
    flashRing.scale.set(r, r, 1);
    (flashRing.material as THREE.MeshBasicMaterial).opacity = flashLife * 0.8;
  }

  // Sparks.
  for (const k of sparks) {
    if (!k.s.visible) continue;
    k.life -= dt * 2.4;
    if (k.life <= 0) { k.s.visible = false; continue; }
    k.v.y -= 3 * dt;
    k.s.position.addScaledVector(k.v, dt);
    (k.s.material as THREE.SpriteMaterial).opacity = k.life;
    k.s.scale.setScalar(0.035 * k.life + 0.005);
  }
  // Goal lights.
  for (const s of [NEAR, FAR] as Side[]) {
    flashT[s] = Math.max(0, flashT[s] - dt * 0.7);
    const t = flashT[s];
    (goalFlash[s].material as THREE.MeshBasicMaterial).opacity = t > 0 ? Math.min(1, t * 1.6) * (0.75 + 0.25 * Math.sin(now / 40)) : 0;
  }

  // Camera: fixed per screen (fitCamera sets the view); goals shake it a little.
  shake = Math.max(0, shake - dt * 1.8);
  camera.position.copy(screen === 'menu' ? camMenu : camPlay);
  if (shake > 0) camera.position.add(new THREE.Vector3((Math.random() - 0.5) * shake * 0.03, 0, (Math.random() - 0.5) * shake * 0.03));
  camera.updateMatrixWorld();

  renderer.render(scene, camera);
  if (!manualClock) requestAnimationFrame(frame);
}
fitCamera();
requestAnimationFrame(frame);
$('loading').remove();
