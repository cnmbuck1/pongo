// Neon Slapshot, browser playtest build. Same rules, physics and CPU as the iOS app
// (src/engine.ts is a port of Packages/HockeyCore), drawn with three.js.
import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { drawOrbIcon } from './orb/cnmbuck-orb';
import { drawOrbWordmark } from './examples/orb-wordmark';
import {
  Game, AIDriver, PROFILES, NEAR, FAR, PHYS, RINK, HW, HL, GHW, sideSign,
  type Difficulty, type GameEvent, type Side, type Vec,
} from './engine';

const SURF = 0.76;              // table surface height (m)
const RAIL_T = 0.06, RAIL_H = 0.04;
const POCKET_DROP = 0.05, POCKET_DEPTH = 0.13;   // goal recess: depth below the surface, length behind the goal line
const CYAN = 0x00e0ff, VIOLET = 0x8f66ff;
const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

// MARK: Settings

// Matches are first to 7. The CPU level starts on Easy and remembers the last choice.
const GOALS_TO_WIN = 7;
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
    // The Orb at centre ice, faint, so it never reads as a second puck.
    const s = r * 1.4;
    g.globalAlpha = 0.13;
    drawOrbIcon(g, s, W / 2 - s / 2, L / 2 - s / 2, 0, false);
    g.globalAlpha = 1;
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
    gr.addColorStop(back ? 1 : 0, `rgba(${rgb},0.75)`);
    gr.addColorStop(back ? 0 : 1, 'rgba(2,4,9,1)');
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
  const top = new THREE.MeshStandardMaterial({ color: 0x0b1424, metalness: 0.6, roughness: 0.3 });
  const body = new THREE.MeshStandardMaterial({ color: 0x0d111a, metalness: 0.85, roughness: 0.35 });
  for (const s of [-1, 1]) {
    // Rails reach down to the cabinet so the goal recesses below the surface are walled in.
    const geo = new THREE.ExtrudeGeometry(railShape(s), { depth: RAIL_H + POCKET_DROP + 0.01, bevelEnabled: false, curveSegments: 4 });
    const m = new THREE.Mesh(geo, [top, body]);
    m.rotation.x = -Math.PI / 2;
    m.position.y = SURF - POCKET_DROP - 0.01;
    g.add(m);
    // Neon lip along the inner edge of the rail.
    const lip = new THREE.Mesh(new THREE.ExtrudeGeometry(railShape(s, 0.009), { depth: 0.003, bevelEnabled: false }), glowMat(CYAN, 1.2));
    lip.rotation.x = -Math.PI / 2;
    lip.position.y = SURF + RAIL_H;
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
    const back = new THREE.Mesh(new THREE.PlaneGeometry(gw, POCKET_DROP + RAIL_H), glowMat(color, 0.55));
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
    // Goal line across the mouth.
    const line = new THREE.Mesh(new THREE.PlaneGeometry(gw, 0.008), glowMat(color, 1.4));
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
  const cw = HW + RAIL_T, cl = HL + RAIL_T, cr = RINK.cornerRadius + RAIL_T;
  const cs = new THREE.Shape();
  cs.moveTo(-cw + cr, -cl); cs.lineTo(cw - cr, -cl); cs.quadraticCurveTo(cw, -cl, cw, -cl + cr);
  cs.lineTo(cw, cl - cr); cs.quadraticCurveTo(cw, cl, cw - cr, cl); cs.lineTo(-cw + cr, cl);
  cs.quadraticCurveTo(-cw, cl, -cw, cl - cr); cs.lineTo(-cw, -cl + cr); cs.quadraticCurveTo(-cw, -cl, -cw + cr, -cl);
  const cab = new THREE.Mesh(new THREE.ExtrudeGeometry(cs, { depth: 0.16, bevelEnabled: false }),
    new THREE.MeshStandardMaterial({ color: 0x0a0d16, metalness: 0.7, roughness: 0.4 }));
  cab.rotation.x = -Math.PI / 2;
  cab.position.y = SURF - POCKET_DROP - 0.17;
  g.add(cab);
  const legMat = new THREE.MeshStandardMaterial({ color: 0x14161c, metalness: 0.9, roughness: 0.4 });
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) {
    const leg = new THREE.Mesh(new THREE.BoxGeometry(0.07, SURF - 0.16, 0.07), legMat);
    leg.position.set(sx * (HW - 0.05), (SURF - 0.16) / 2, sz * (HL - 0.1));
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
  const ring = new THREE.Mesh(new THREE.TorusGeometry(3.2, 0.012, 6, 96), glowMat(0x00a8c0, 0.8));
  ring.rotation.x = Math.PI / 2; ring.scale.set(0.8, 1.3, 1); ring.position.y = 0.005;
  g.add(ring);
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
  const board = new THREE.Mesh(new THREE.PlaneGeometry(5, 1.25), new THREE.MeshBasicMaterial({ map: wordmarkTexture(1600, 400, true), toneMapped: false, transparent: true }));
  board.position.set(0, 5.2, -9);
  g.add(board);
  return g;
}

/** NE(O)N SLAPSHOT, with the Orb as the O (brand kit wordmark helper). */
function drawWordmark(g: CanvasRenderingContext2D, w: number, h: number) {
  const fs = Math.min(w / 7.2, h / 2.3);
  drawOrbWordmark(g, 'NE', 'N', w / 2, h * 0.32, fs);
  // Second line in the same lettering as the helper.
  g.save();
  g.font = `800 ${fs * 0.62}px -apple-system, "Helvetica Neue", Arial, sans-serif`;
  g.textBaseline = 'middle'; g.textAlign = 'center';
  const word = 'SLAPSHOT', spacing = fs * 0.62 * 0.3;
  const widths = [...word].map((c) => g.measureText(c).width);
  let x = w / 2 - (widths.reduce((a, b) => a + b, 0) + spacing * (word.length - 1)) / 2;
  g.textAlign = 'left';
  [...word].forEach((c, i) => {
    g.shadowColor = '#0a8cff'; g.shadowBlur = fs * 0.25;
    g.fillStyle = '#00e5ff'; g.fillText(c, x, h * 0.76);
    g.shadowBlur = 0;
    x += widths[i] + spacing;
  });
  g.restore();
}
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
  return g;
}

const rink = buildRink();
scene.add(rink, buildArena());
const mallets = [buildMallet(CYAN), buildMallet(VIOLET)];
scene.add(...mallets);
const puckR = PHYS.puckRadius;
// The puck: a bright, solid white-hot core in an orange rim, so it never
// reads as either mallet (cyan = you, purple = CPU).
const PUCK_H = 0.016;
const puck = new THREE.Group();
{
  const ORANGE = 0xff9a1a;
  const body = new THREE.Mesh(new THREE.CylinderGeometry(puckR, puckR, PUCK_H, 40), [
    glowMat(ORANGE, 1.1), glowMat(0xffffff, 1), glowMat(0x331a00, 1)]);
  body.position.y = PUCK_H / 2;
  puck.add(body);
  const core = new THREE.Mesh(new THREE.CircleGeometry(puckR * 0.62, 32), glowMat(0xfff4dc, 1.6));
  core.rotation.x = -Math.PI / 2; core.position.y = PUCK_H + 0.0008;
  const ring = new THREE.Mesh(new THREE.RingGeometry(puckR * 0.72, puckR * 0.98, 40), glowMat(ORANGE, 1.5));
  ring.rotation.x = -Math.PI / 2; ring.position.y = PUCK_H + 0.0006;
  puck.add(core, ring);
  const halo = new THREE.Mesh(new THREE.PlaneGeometry(puckR * 5, puckR * 5), addSprite(dot('rgba(255,190,110,0.7)')));
  halo.rotation.x = -Math.PI / 2; halo.position.y = 0.002;
  puck.add(halo);
}
scene.add(puck);
// Short trail: a few fading dots behind a fast puck.
const trailTex = dot('rgba(255,220,170,1)');
const trail = Array.from({ length: 7 }, () => {
  const s = new THREE.Sprite(new THREE.SpriteMaterial({ map: trailTex, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, toneMapped: false, color: 0xffa040 }));
  s.visible = false; scene.add(s);
  return s;
});
const trailPts: { x: number; z: number; age: number }[] = [];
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

function startGame(mode: 'match' | 'practice') {
  unlockAudio(); sfx.tick();
  game = new Game({ mode, difficulty: settings.difficulty, goalsToWin: GOALS_TO_WIN, seed: Math.floor(Math.random() * 1e9) });
  screen = 'play';
  show('menu', false); show('results', false); show('pause', false); show('hud', true);
  fitCamera();
  $('label').textContent = mode === 'practice' ? 'PRACTICE' : `${settings.difficulty.toUpperCase()}\nFIRST TO ${GOALS_TO_WIN}`;
  $('cpuName').textContent = mode === 'practice' ? 'SHOTS' : 'CPU';
  tutorial = !settings.tutorialDone;
  refreshHud();
  callout(mode === 'practice' ? 'PRACTICE' : 'FACE OFF', '#eaf6ff');
  setHint(tutorial ? 'Drag anywhere to move your mallet' : '');
}

function toMenu() {
  screen = 'menu';
  game = attractGame();
  show('hud', false); show('pause', false); show('results', false); show('menu', true);
  setHint('');
}

function show(id: string, on: boolean) { $(id).classList.toggle('on', on); }

function refreshHud() {
  if (game.setup.mode === 'practice') {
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
function shotCue(text: string) {
  const el = $('cue');
  el.textContent = text;
  el.classList.add('on');
  clearTimeout(cueTimer);
  cueTimer = window.setTimeout(() => el.classList.remove('on'), 900);
}
function setHint(t: string) { $('hint').textContent = t; $('hint').classList.toggle('on', !!t); }

function handle(events: GameEvent[]) {
  const playing = screen === 'play';
  for (const e of events) {
    switch (e.kind) {
      case 'malletHit': {
        const k = Math.min(1, e.speed / PHYS.maxPuckSpeed);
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
        if (playing && e.side === NEAR && k > 0.85) shotCue(`SLAPSHOT · ${(e.speed * 3.6).toFixed(0)} km/h`);
        break;
      }
      case 'wallHit': sfx.wall(Math.min(1, e.impact / 4)); break;
      case 'goal': {
        const flash = goalFlash[e.scorer === NEAR ? FAR : NEAR];
        flashT[e.scorer === NEAR ? FAR : NEAR] = 1;
        void flash;
        shake = 0.6;
        if (playing) {
          sfx.goal(e.scorer === NEAR);
          if (game.setup.mode === 'practice') callout(e.scorer === NEAR ? 'GOAL!' : 'CLEARED', e.scorer === NEAR ? '#00e5ff' : '#c9b8ff');
          else callout(e.scorer === NEAR ? 'GOAL!' : 'CPU SCORES', e.scorer === NEAR ? '#00e5ff' : '#a98bff');
        }
        break;
      }
      case 'faceoff':
        if (playing && game.setup.mode === 'match') {
          const n = game.score[NEAR], c = game.score[FAR], g = GOALS_TO_WIN;
          if (n === g - 1 && c === g - 1) callout('NEXT GOAL WINS', '#ff9a1a');
          else if (n === g - 1 || c === g - 1) callout('MATCH POINT', n === g - 1 ? '#00e5ff' : '#a98bff');
          else if (e.receiver === NEAR) callout('YOUR PUCK', '#eaf6ff');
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

function showResults() {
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
$('practice').addEventListener('click', () => startGame('practice'));
$('howBtn').addEventListener('click', () => { unlockAudio(); sfx.tick(); show('how', true); });
$('howClose').addEventListener('click', () => show('how', false));
const soundBtn = $('sound');
const drawSound = () => { soundBtn.textContent = settings.sound ? 'Sound on' : 'Sound off'; soundBtn.setAttribute('aria-pressed', String(settings.sound)); };
soundBtn.addEventListener('click', () => { unlockAudio(); settings.sound = !settings.sound; saveSettings(); drawSound(); sfx.tick(); });
drawSound();
$('pauseBtn').addEventListener('click', () => { if (screen === 'play') { screen = 'paused'; show('pause', true); sfx.tick(); } });
$('resume').addEventListener('click', () => { screen = 'play'; show('pause', false); sfx.tick(); });
$('restart').addEventListener('click', () => startGame(game.setup.mode));
$('again').addEventListener('click', () => startGame('match'));
for (const id of ['quit', 'menuBtn']) $(id).addEventListener('click', () => { sfx.tick(); toMenu(); });
document.addEventListener('visibilitychange', () => { if (document.hidden && screen === 'play') { screen = 'paused'; show('pause', true); } });

// Title wordmark.
{
  const c = $<HTMLCanvasElement>('wordmark');
  const g = c.getContext('2d')!;
  drawWordmark(g, c.width, c.height);
}

// MARK: Camera

// A high, steep camera: the far end shrinks only ~20%, so the far goal reads clearly.
const camPlay = new THREE.Vector3(0, SURF + 2.0, 0.5), lookPlay = new THREE.Vector3(0, SURF, 0.1);
function fitCamera() {
  const w = window.innerWidth, h = window.innerHeight;
  renderer.setSize(w, h, false);
  camera.aspect = w / h;
  // Fit the whole rink, goal pockets included, between the scoreboard and the bottom
  // edge, with the rails inside the sides: the narrowest field of view that fits.
  const hudBottom = ($('bar').getBoundingClientRect().bottom || 80) + 30;
  const topLimit = 1 - (2 * hudBottom) / h;
  const ext = HL + POCKET_DEPTH + 0.02, side = HW + RAIL_T + 0.01;
  const corners = [[-side, -ext], [side, -ext], [-side, ext], [side, ext]].map(([x, z]) => new THREE.Vector3(x, SURF, z));
  camera.position.copy(camPlay);
  camera.lookAt(lookPlay);
  for (let fov = 30; fov <= 120; fov += 0.5) {
    camera.fov = fov;
    camera.updateProjectionMatrix();
    camera.updateMatrixWorld();
    const pr = corners.map((c) => c.clone().project(camera));
    if (pr.every((p) => Math.abs(p.x) <= 0.97 && p.y <= topLimit && p.y >= -0.97)) break;
  }
  camera.updateProjectionMatrix();
}
addEventListener('resize', fitCamera);
fitCamera();

let orbit = 0;
const camPos = camPlay.clone(), camLook = lookPlay.clone();

// MARK: Loop

const flashT = [0, 0];
let last = performance.now();
function frame(now: number) {
  const dt = Math.min(0.1, (now - last) / 1000);
  last = now;
  if (screen === 'play' || screen === 'menu') game.advance(dt);
  handle(game.drain());

  // Mallets.
  game.world.mallets.forEach((m, i) => mallets[i].position.set(m.p.x, SURF, m.p.y));
  // Puck: the Orb, rolling with its motion.
  const w = game.world;
  puck.visible = w.puckActive;
  puck.position.set(w.puck.p.x, SURF, w.puck.p.y);
  const sp = Math.hypot(w.puck.v.x, w.puck.v.y);
  // Trail: only when fast, and short (about 0.12 s).
  for (const t of trailPts) t.age += dt;
  while (trailPts.length && trailPts[0].age > 0.12) trailPts.shift();
  if (puck.visible && sp > 1.5) {
    const lastP = trailPts[trailPts.length - 1];
    if (!lastP || Math.hypot(lastP.x - w.puck.p.x, lastP.z - w.puck.p.y) > puckR * 0.6) trailPts.push({ x: w.puck.p.x, z: w.puck.p.y, age: 0 });
    if (trailPts.length > trail.length) trailPts.shift();
  }
  if (!puck.visible) trailPts.length = 0;
  trail.forEach((s, i) => {
    const t = trailPts[i];
    s.visible = !!t;
    if (!t) return;
    const k = 1 - t.age / 0.12;
    s.position.set(t.x, SURF + PUCK_H * 0.6, t.z);
    s.scale.setScalar(puckR * 2.2 * (0.4 + 0.6 * k));
    (s.material as THREE.SpriteMaterial).opacity = 0.55 * k;
  });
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

  // Camera.
  if (screen === 'menu') {
    orbit += dt * 0.12;
    const r = 2.5;
    camPos.set(Math.sin(orbit) * r * 0.75, SURF + 1.35, Math.cos(orbit) * r);
    camLook.set(0, SURF, 0);
  } else {
    camPos.lerp(camPlay, 1 - Math.exp(-dt * 6));
    camLook.lerp(lookPlay, 1 - Math.exp(-dt * 6));
  }
  shake = Math.max(0, shake - dt * 1.8);
  camera.position.copy(camPos);
  if (shake > 0) camera.position.add(new THREE.Vector3((Math.random() - 0.5) * shake * 0.03, (Math.random() - 0.5) * shake * 0.03, 0));
  camera.lookAt(camLook);

  renderer.render(scene, camera);
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
$('loading').remove();
