// Neon Slapshot simulation: a line-for-line port of Packages/HockeyCore (Swift), so the
// browser build plays exactly like the iOS app. Rink x runs across, y runs along: your goal
// is at +y (bottom of the screen), the CPU's at -y.

export type Vec = { x: number; y: number };
const v = (x: number, y: number): Vec => ({ x, y });
const add = (a: Vec, b: Vec) => v(a.x + b.x, a.y + b.y);
const sub = (a: Vec, b: Vec) => v(a.x - b.x, a.y - b.y);
const mul = (a: Vec, s: number) => v(a.x * s, a.y * s);
const dot = (a: Vec, b: Vec) => a.x * b.x + a.y * b.y;
const len = (a: Vec) => Math.hypot(a.x, a.y);
const norm = (a: Vec) => { const l = len(a); return l > 1e-12 ? v(a.x / l, a.y / l) : v(0, 0); };
const perp = (a: Vec) => v(-a.y, a.x);
const clampLen = (a: Vec, m: number) => { const l = len(a); return l > m && l > 0 ? mul(a, m / l) : a; };
const clamp = (x: number, lo: number, hi: number) => Math.min(Math.max(x, lo), hi);

export type Side = 0 | 1; // 0 = near (you), 1 = far (CPU)
export const NEAR: Side = 0, FAR: Side = 1;
export const sideSign = (s: Side) => (s === NEAR ? 1 : -1);
const other = (s: Side): Side => (s === NEAR ? FAR : NEAR);

export const RINK = { width: 1.1, length: 2.0, cornerRadius: 0.14, goalWidth: 0.34 };
export const HW = RINK.width / 2, HL = RINK.length / 2, GHW = RINK.goalWidth / 2;
export const PHYS = {
  puckRadius: 0.048, malletRadius: 0.064, wallRestitution: 0.88, malletRestitution: 0.9,
  airDrag: 0.16, maxPuckSpeed: 6.0, step: 1 / 240,
};

/** Seedable PRNG (SplitMix64 on BigInt, same stream as the Swift RandomSource). */
export class Rng {
  private s: bigint;
  constructor(seed: number) { this.s = BigInt.asUintN(64, BigInt(Math.floor(seed))); }
  private next(): bigint {
    this.s = BigInt.asUintN(64, this.s + 0x9e3779b97f4a7c15n);
    let z = this.s;
    z = BigInt.asUintN(64, (z ^ (z >> 30n)) * 0xbf58476d1ce4e5b9n);
    z = BigInt.asUintN(64, (z ^ (z >> 27n)) * 0x94d049bb133111ebn);
    return z ^ (z >> 31n);
  }
  double() { return Number(this.next() >> 11n) / 9007199254740992; }
  uniform(lo: number, hi: number) { return lo + (hi - lo) * this.double(); }
  gaussian(sd = 1) { const u1 = Math.max(this.double(), 1e-12), u2 = this.double(); return sd * Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2); }
  chance(p: number) { return this.double() < p; }
}

export type Mallet = { p: Vec; v: Vec };
export type Contact =
  | { kind: 'mallet'; side: Side; speed: number; point: Vec }
  | { kind: 'wall'; impact: number; point: Vec }
  | { kind: 'goal'; defender: Side };

export class World {
  puck = { p: v(0, 0), v: v(0, 0) };
  mallets: Mallet[] = [{ p: home(NEAR), v: v(0, 0) }, { p: home(FAR), v: v(0, 0) }];
  puckActive = true;

  step(dt: number): Contact[] {
    if (!this.puckActive) return [];
    const out: Contact[] = [];
    const reach = PHYS.malletRadius + PHYS.puckRadius;
    const pk = this.puck;
    pk.v = mul(pk.v, Math.exp(-PHYS.airDrag * dt));
    let remaining = dt;
    const hitAlready = new Set<Side>();
    for (let iter = 0; iter < 2; iter++) {
      let best: { t: number; side: Side } | null = null;
      for (const side of [NEAR, FAR] as Side[]) {
        if (hitAlready.has(side)) continue;
        const m = this.mallets[side];
        const mNow = sub(m.p, mul(m.v, remaining));
        const t = firstContact(sub(pk.p, mNow), sub(pk.v, m.v), reach, remaining);
        if (t !== null && (best === null || t < best.t)) best = { t, side };
      }
      if (!best) break;
      hitAlready.add(best.side);
      pk.p = add(pk.p, mul(pk.v, best.t));
      remaining -= best.t;
      const m = this.mallets[best.side];
      const mNow = sub(m.p, mul(m.v, remaining));
      let n = norm(sub(pk.p, mNow));
      if (n.x === 0 && n.y === 0) n = v(0, -sideSign(best.side));
      pk.p = add(mNow, mul(n, reach));
      const vn = dot(sub(pk.v, m.v), n);
      if (vn < 0) {
        pk.v = sub(pk.v, mul(n, (1 + PHYS.malletRestitution) * vn));
        const push = dot(m.v, n);
        if (push > 0 && dot(pk.v, n) < push) pk.v = add(pk.v, mul(n, push - dot(pk.v, n)));
        pk.v = clampLen(pk.v, PHYS.maxPuckSpeed);
        out.push({ kind: 'mallet', side: best.side, speed: len(pk.v), point: sub(pk.p, mul(n, PHYS.puckRadius)) });
      }
    }
    pk.p = add(pk.p, mul(pk.v, remaining));
    for (const side of [NEAR, FAR] as Side[]) {
      const m = this.mallets[side];
      const d = sub(pk.p, m.p);
      if (len(d) < reach) {
        const n = len(d) > 1e-9 ? norm(d) : v(0, -sideSign(side));
        pk.p = add(m.p, mul(n, reach));
        const vn = dot(sub(pk.v, m.v), n);
        if (vn < 0) pk.v = sub(pk.v, mul(n, vn));
      }
    }
    out.push(...this.walls());
    for (const side of [NEAR, FAR] as Side[]) {
      const m = this.mallets[side];
      const d = sub(m.p, pk.p);
      if (len(d) < reach - 1e-6) {
        const n = len(d) > 1e-9 ? norm(d) : v(0, sideSign(side));
        m.p = constrainMallet(add(pk.p, mul(n, reach)), side);
        const vn = dot(m.v, mul(n, -1));
        if (vn > 0) m.v = add(m.v, mul(n, vn));
      }
    }
    if (Math.abs(pk.p.y) > HL + PHYS.puckRadius) {
      out.push({ kind: 'goal', defender: pk.p.y > 0 ? NEAR : FAR });
      this.puckActive = false;
      pk.v = v(0, 0);
    }
    return out;
  }

  private walls(): Contact[] {
    const out: Contact[] = [];
    const pr = PHYS.puckRadius, e = PHYS.wallRestitution, cr = RINK.cornerRadius;
    let p = this.puck.p, vel = this.puck.v;
    const bounce = (n: Vec, contact: Vec) => {
      const vn = dot(vel, n);
      if (vn < 0) { vel = sub(vel, mul(n, (1 + e) * vn)); out.push({ kind: 'wall', impact: -vn, point: contact }); }
    };
    const cx = HW - cr, cy = HL - cr;
    if (Math.abs(p.x) > cx && Math.abs(p.y) > cy) {
      const c = v(p.x > 0 ? cx : -cx, p.y > 0 ? cy : -cy);
      const d = sub(p, c), maxD = cr - pr;
      if (len(d) > maxD) {
        const n = mul(norm(d), -1);
        p = sub(c, mul(n, maxD));
        bounce(n, sub(c, mul(n, cr)));
      }
    } else {
      if (p.x > HW - pr) { p = v(HW - pr, p.y); bounce(v(-1, 0), v(HW, p.y)); }
      else if (p.x < -HW + pr) { p = v(-HW + pr, p.y); bounce(v(1, 0), v(-HW, p.y)); }
      if (Math.abs(p.y) > HL - pr && Math.abs(p.x) > GHW && Math.abs(p.y) < HL) {
        const s = p.y > 0 ? 1 : -1;
        p = v(p.x, s * (HL - pr));
        bounce(v(0, -s), v(p.x, s * HL));
      }
    }
    for (const sx of [-1, 1]) for (const sy of [-1, 1]) {
      const post = v(sx * GHW, sy * HL);
      const d = sub(p, post);
      if (len(d) < pr) {
        let n = norm(d);
        if (n.x === 0 && n.y === 0) n = v(-sx, 0);
        p = add(post, mul(n, pr));
        bounce(n, post);
      }
    }
    if (Math.abs(p.y) > HL) {
      const lim = GHW - pr;
      if (p.x > lim) { p = v(lim, p.y); if (vel.x > 0) vel = v(-vel.x * 0.3, vel.y); }
      if (p.x < -lim) { p = v(-lim, p.y); if (vel.x < 0) vel = v(-vel.x * 0.3, vel.y); }
    }
    this.puck.p = p; this.puck.v = vel;
    return out;
  }
}

export function home(side: Side): Vec { return v(0, sideSign(side) * (HL - 0.22)); }

export function constrainMallet(p: Vec, side: Side): Vec {
  const R = PHYS.malletRadius;
  let q = v(clamp(p.x, -HW + R, HW - R), side === NEAR ? clamp(p.y, R, HL - R) : clamp(p.y, -HL + R, -R));
  const cx = HW - RINK.cornerRadius, cy = HL - RINK.cornerRadius;
  if (Math.abs(q.x) > cx && Math.abs(q.y) > cy) {
    const c = v(q.x > 0 ? cx : -cx, q.y > 0 ? cy : -cy);
    const d = sub(q, c), maxD = Math.max(0, RINK.cornerRadius - R);
    if (len(d) > maxD) q = add(c, mul(norm(d), maxD));
  }
  return q;
}

function firstContact(d0: Vec, vel: Vec, radius: number, within: number): number | null {
  const c = dot(d0, d0) - radius * radius;
  const b = dot(d0, vel);
  if (c <= 0) return b < 0 ? 0 : null;
  const a = dot(vel, vel);
  if (a <= 1e-12 || b >= 0) return null;
  const disc = b * b - a * c;
  if (disc < 0) return null;
  const t = (-b - Math.sqrt(disc)) / a;
  return t >= 0 && t <= within ? t : null;
}

function steer(m: Mallet, target: Vec, maxSpeed: number, accel: number, dt: number): Mallet {
  const to = sub(target, m.p);
  const dist = len(to);
  const stop = Math.sqrt(2 * accel * dist);
  let desired = dist > 1e-9 ? mul(norm(to), Math.min(maxSpeed, stop, dist / dt)) : v(0, 0);
  const dv = sub(desired, m.v);
  const maxDv = accel * dt;
  if (len(dv) > maxDv) desired = add(m.v, mul(norm(dv), maxDv));
  return { v: desired, p: add(m.p, mul(desired, dt)) };
}

// MARK: Drivers

export type Phase = 'faceoff' | 'playing' | 'goalScored' | 'matchEnded';
export interface Ctx { world: World; phase: Phase; phaseTime: number }
export interface Driver {
  side: Side;
  maxSpeed: number;
  accel: number;
  target(ctx: Ctx, dt: number): Vec | null;
  reset(): void;
}

export class PlayerDriver implements Driver {
  side: Side = NEAR;
  maxSpeed = 5.0;
  accel = 160;
  finger: Vec | null = null;
  target() { return this.finger; }
  reset() {}
}

export type Difficulty = 'easy' | 'normal' | 'hard';
export type Anticipation = 'none' | 'straight' | 'banks';
export interface Profile {
  maxSpeed: number; accel: number; strikeSpeed: number; reactionTime: number; recoveryDelay: number;
  anticipation: Anticipation; bankRead: number; readError: number; coverage: number;
  aimError: number; bankChance: number; defenseDepth: number; hesitation: number; defendOnly?: boolean;
}
export const PROFILES: Record<Difficulty, Profile> = {
  easy: { maxSpeed: 0.85, accel: 5, strikeSpeed: 1.5, reactionTime: 0.38, recoveryDelay: 0.55, anticipation: 'none', bankRead: 0, readError: 0.09, coverage: 0.7, aimError: 0.24, bankChance: 0, defenseDepth: 0.16, hesitation: 0.45 },
  normal: { maxSpeed: 1.5, accel: 10, strikeSpeed: 2.5, reactionTime: 0.2, recoveryDelay: 0.25, anticipation: 'straight', bankRead: 0, readError: 0.05, coverage: 0.85, aimError: 0.13, bankChance: 0.12, defenseDepth: 0.2, hesitation: 0.15 },
  hard: { maxSpeed: 2.3, accel: 18, strikeSpeed: 3.6, reactionTime: 0.11, recoveryDelay: 0.08, anticipation: 'banks', bankRead: 0.6, readError: 0.03, coverage: 1.0, aimError: 0.07, bankChance: 0.3, defenseDepth: 0.22, hesitation: 0.03 },
};
export const PRACTICE: Profile = { ...PROFILES.easy, defendOnly: true, maxSpeed: 1.1, strikeSpeed: 1.2, hesitation: 0 };

type Mode = 'recover' | 'defend' | 'lineUp' | 'strike' | 'followThrough';

export class AIDriver implements Driver {
  mode: Mode = 'recover';
  private thinkTimer = 0;
  private goal = v(0, 0);
  private aim = v(0, 0);
  private attackTime = 0;
  private strikeTime = 0;
  private holdUntil = 0;
  private clock = 0;
  private rng: Rng;
  constructor(public side: Side, public profile: Profile, seed: number) { this.rng = new Rng(seed); }
  get maxSpeed() { return this.mode === 'strike' ? this.profile.strikeSpeed : this.profile.maxSpeed; }
  get accel() { return this.mode === 'strike' ? this.profile.accel * 1.6 : this.profile.accel; }
  reset() { this.mode = 'recover'; this.thinkTimer = 0; this.attackTime = 0; this.strikeTime = 0; this.holdUntil = 0; }
  didHit() {
    if (this.mode === 'followThrough') return;
    this.mode = 'followThrough';
    this.holdUntil = this.clock + this.profile.recoveryDelay;
  }

  target(ctx: Ctx, dt: number): Vec | null {
    this.clock += dt;
    const w = ctx.world, P = this.profile, s = sideSign(this.side);
    const m = w.mallets[this.side], me = m.p, puck = w.puck.p, pv = w.puck.v;
    const homeY = s * (HL - P.defenseDepth);
    if (!w.puckActive) return v(0, homeY);
    if (ctx.phase === 'faceoff' && ctx.phaseTime < 0.6) return v(0, homeY);
    if (this.mode === 'followThrough') {
      if (this.clock < this.holdUntil) return add(me, mul(m.v, 0.05));
      this.mode = 'recover'; this.thinkTimer = 0;
    }
    this.thinkTimer -= dt;
    if (this.mode === 'lineUp' || this.mode === 'strike') this.attackTime += dt;
    if (this.mode === 'strike') this.strikeTime += dt;
    const onMySide = puck.y * s > 0;
    const towardMe = pv.y * s;
    const speed = len(pv);
    if (this.mode === 'strike' && (towardMe < -0.6 || this.strikeTime > 0.45 || !onMySide)) { this.mode = 'recover'; this.thinkTimer = 0.05; }
    if (this.mode === 'lineUp' && (this.attackTime > 2.2 || !onMySide)) { this.mode = 'recover'; this.thinkTimer = 0; }
    if (this.thinkTimer <= 0 && this.mode !== 'strike') {
      this.thinkTimer = P.reactionTime * this.rng.uniform(0.8, 1.25);
      this.decide(onMySide, towardMe, speed, w);
    }
    switch (this.mode as Mode) {
      case 'recover': case 'followThrough': return v(clamp(puck.x * 0.45 * P.coverage, -GHW, GHW), homeY);
      case 'defend': return this.goal;
      default: return this.attackTarget(me, puck);
    }
  }

  private read(puck: { p: Vec; v: Vec }, lineY: number): number {
    const xl = HW - PHYS.puckRadius;
    const straight = () => {
      if (Math.abs(puck.v.y) <= 1e-4) return puck.p.x;
      const t = (lineY - puck.p.y) / puck.v.y;
      if (t <= 0) return puck.p.x;
      return clamp(puck.p.x + puck.v.x * t, -xl, xl);
    };
    switch (this.profile.anticipation) {
      case 'none': return puck.p.x;
      case 'straight': return straight();
      case 'banks': {
        if (this.rng.chance(this.profile.bankRead)) { const x = predictCrossing(puck, lineY); if (x !== null) return x; }
        return straight();
      }
    }
  }

  private decide(onMySide: boolean, towardMe: number, speed: number, w: World) {
    const P = this.profile, s = sideSign(this.side), puck = w.puck.p;
    if (towardMe > 0.35) {
      const defY = s * (HL - P.defenseDepth);
      let x = this.read(w.puck, defY) * P.coverage;
      x += this.rng.gaussian(P.readError);
      x = clamp(x, -GHW - 0.08, GHW + 0.08);
      this.goal = v(x, defY);
      this.mode = 'defend';
      if (onMySide && speed < 0.9 && !this.rng.chance(P.hesitation)) this.startAttack(puck);
      return;
    }
    if (onMySide && (speed < 1.4 || towardMe <= 0.35)) {
      if (this.mode === 'lineUp') return;
      if (this.rng.chance(P.hesitation)) { this.mode = 'recover'; return; }
      this.startAttack(puck);
      return;
    }
    this.mode = 'recover';
  }

  private startAttack(puck: Vec) {
    const P = this.profile, ts = sideSign(other(this.side));
    if (P.defendOnly) {
      const wall = (this.rng.chance(0.5) ? 1 : -1) * HW;
      this.aim = v(wall, ts * HL * 0.25);
    } else {
      let gx = this.rng.gaussian(P.aimError);
      gx = clamp(gx, -GHW * 1.6, GHW * 1.6);
      if (this.rng.chance(P.bankChance)) {
        const wall = (puck.x >= 0 ? 1 : -1) * (HW - PHYS.puckRadius);
        gx = 2 * wall - gx;
      }
      this.aim = v(gx, ts * HL);
    }
    this.mode = 'lineUp';
    this.attackTime = 0;
    this.strikeTime = 0;
  }

  private attackTarget(me: Vec, puck: Vec): Vec {
    const reach = PHYS.malletRadius + PHYS.puckRadius;
    const dir = norm(sub(this.aim, puck));
    const behind = sub(puck, mul(dir, reach + 0.035));
    if (this.mode === 'strike') return add(puck, mul(dir, 0.3));
    const rel = sub(me, puck);
    const along = dot(rel, dir), lateral = dot(rel, perp(dir));
    if (along < -reach * 0.6 && Math.abs(lateral) < PHYS.malletRadius * 0.7 && len(sub(me, behind)) < 0.07) {
      this.mode = 'strike';
      this.strikeTime = 0;
      return add(puck, mul(dir, 0.3));
    }
    if (along > -reach * 0.3) {
      const ss = lateral >= 0 ? 1 : -1;
      return add(behind, mul(perp(dir), ss * (reach + 0.04)));
    }
    return behind;
  }
}

export function predictCrossing(puck: { p: Vec; v: Vec }, y: number): number | null {
  let p = puck.p, vel = puck.v;
  if (Math.abs(vel.y) <= 1e-4 || (y - p.y) * vel.y <= 0) return null;
  const xl = HW - PHYS.puckRadius;
  let t = (y - p.y) / vel.y;
  for (let i = 0; i < 6; i++) {
    if (Math.abs(vel.x) <= 1e-6) return p.x;
    const wallX = vel.x > 0 ? xl : -xl;
    const tw = (wallX - p.x) / vel.x;
    if (tw >= t) return p.x + vel.x * t;
    p = add(p, mul(vel, tw));
    t -= tw;
    vel = v(-vel.x, vel.y);
  }
  return clamp(p.x, -xl, xl);
}

// MARK: Bank Shot Challenge defender

/** Stands on the straight line between the puck's start and the goal and only shuffles a little. */
export class BlockerDriver implements Driver {
  side: Side = FAR;
  maxSpeed = 0.8;
  accel = 6;
  static post = v(0, -0.65);
  reach = 0.03;
  target(ctx: Ctx) { return v(BlockerDriver.post.x + clamp(ctx.world.puck.p.x * 0.5, -this.reach, this.reach), BlockerDriver.post.y); }
  reset() {}
}

/** "Ouch!": a fast puck smacks a mallet that wasn't striking it; that mallet is slowed briefly. Tunable. */
export const OUCH = { enabled: true, slowdown: 0.2, duration: 0.5, minImpact: 3.0, maxPush: 0.6 };
export const BANK_CHALLENGE = { shots: 3, puckStart: v(0, 0.35), shotTimeout: 5.0 };
export function isSideRail(p: Vec) {
  return Math.abs(Math.abs(p.x) - HW) < 1e-9 && Math.abs(p.y) <= HL - RINK.cornerRadius + 1e-9;
}

// MARK: Game

export type GameEvent =
  | { kind: 'malletHit'; side: Side; speed: number; point: Vec }
  | { kind: 'wallHit'; impact: number; point: Vec }
  | { kind: 'goal'; scorer: Side }
  | { kind: 'faceoff'; receiver: Side }
  | { kind: 'phase'; phase: Phase }
  | { kind: 'matchWon'; by: Side }
  | { kind: 'ouch'; side: Side; point: Vec }
  | { kind: 'ouchEnded'; side: Side }
  | { kind: 'bankGoal'; scorer: Side; railPoint: Vec }
  | { kind: 'challengeShot'; number: number }
  | { kind: 'challengeMiss'; direct: boolean }
  | { kind: 'challengeEnded'; cleared: boolean; shot: number };

export type GameMode = 'match' | 'practice' | 'bankChallenge';
export interface Setup { mode: GameMode; difficulty: Difficulty; goalsToWin: number; seed: number; ouch?: typeof OUCH }

export class Game {
  world = new World();
  near: Driver;
  far: Driver;
  score = [0, 0];
  phase: Phase = 'faceoff';
  phaseTime = 0;
  faceoffSide: Side = NEAR;
  winner: Side | null = null;
  stats = { shots: 0, shotsOnGoal: 0, saves: 0, hits: 0, fastest: 0, longestRally: 0, rally: 0 };
  private acc = 0;
  private events: GameEvent[] = [];
  private slow = 0;
  private lastScorer: Side | null = null;
  time = 0;
  /** Seconds of Ouch penalty left per side. */
  penalty = [0, 0];
  challengeShot = 0;
  challengeCleared = false;
  lastStriker: Side | null = null;
  railSinceStrike: Vec | null = null;
  private settle = 0;
  get ouch() { return this.setup.ouch ?? OUCH; }

  constructor(public setup: Setup, near?: Driver, far?: Driver) {
    this.near = near ?? new PlayerDriver();
    if (setup.mode === 'bankChallenge') this.far = far ?? new BlockerDriver();
    else this.far = far ?? new AIDriver(FAR, setup.mode === 'practice' ? PRACTICE : PROFILES[setup.difficulty], setup.seed);
    if (setup.mode === 'bankChallenge') this.startChallengeShot(1, false); else this.startFaceoff(NEAR, false);
  }

  get player() { return this.near instanceof PlayerDriver ? this.near : null; }

  drain() { const e = this.events; this.events = []; return e; }

  advance(elapsed: number) {
    this.acc += Math.max(0, elapsed);
    let n = Math.floor(this.acc / PHYS.step + 1e-9);
    if (n > 24) { n = 24; this.acc = 0; } else this.acc -= n * PHYS.step;
    for (let i = 0; i < n; i++) this.step();
  }

  restart() {
    this.score = [0, 0]; this.winner = null; this.lastScorer = null;
    this.stats = { shots: 0, shotsOnGoal: 0, saves: 0, hits: 0, fastest: 0, longestRally: 0, rally: 0 };
    this.world = new World();
    this.near.reset(); this.far.reset();
    this.clearPenalties();
    if (this.setup.mode === 'bankChallenge') { this.challengeCleared = false; this.startChallengeShot(1, true); }
    else this.startFaceoff(NEAR, true);
  }

  step() {
    const dt = PHYS.step;
    this.time += dt;
    this.phaseTime += dt;
    for (const side of [NEAR, FAR] as Side[]) {
      if (this.penalty[side] > 0) {
        this.penalty[side] -= dt;
        if (this.penalty[side] <= 0) { this.penalty[side] = 0; this.events.push({ kind: 'ouchEnded', side }); }
      }
    }
    const ctx: Ctx = { world: this.world, phase: this.phase, phaseTime: this.phaseTime };
    for (const d of [this.near, this.far]) {
      let m = this.world.mallets[d.side];
      if (this.phase === 'matchEnded') { m.v = v(0, 0); continue; }
      const t = d.target(ctx, dt);
      if (t) {
        const goal = constrainMallet(t, d.side);
        const before = m.p;
        const top = d.maxSpeed * (this.penalty[d.side] > 0 ? 1 - this.ouch.slowdown : 1);
        m = steer(m, goal, top, d.accel, dt);
        m.p = constrainMallet(m.p, d.side);
        m.v = mul(sub(m.p, before), 1 / dt);
      } else m.v = v(0, 0);
      this.world.mallets[d.side] = m;
    }
    if (this.phase === 'goalScored') { if (this.phaseTime >= 1.4) this.afterGoal(); return; }
    if (this.phase === 'matchEnded') return;
    const before = { p: this.world.puck.p, v: this.world.puck.v };
    for (const c of this.world.step(dt)) {
      if (c.kind === 'mallet') {
        this.events.push({ kind: 'malletHit', side: c.side, speed: c.speed, point: c.point });
        this.checkOuch(c.side, c.point, before);
        this.recordHit(c.side, before, c.speed);
        const d = c.side === NEAR ? this.near : this.far;
        if (d instanceof AIDriver) d.didHit();
        this.lastStriker = c.side; this.railSinceStrike = null;
        if (this.phase === 'faceoff') this.setPhase('playing');
      } else if (c.kind === 'wall') {
        if (c.impact > 0.05) this.events.push({ kind: 'wallHit', impact: c.impact, point: c.point });
        if (this.lastStriker !== null && this.railSinceStrike === null && isSideRail(c.point)) this.railSinceStrike = c.point;
      } else {
        this.goalScored(other(c.defender));
        return;
      }
    }
    if (this.setup.mode === 'bankChallenge') { this.challengeStep(dt); return; }
    if (this.phase === 'faceoff' && this.phaseTime > 0.8) this.setPhase('playing');
    if (len(this.world.puck.v) < 0.03) {
      this.slow += dt;
      if (this.slow > 7) this.startFaceoff(this.world.puck.p.y >= 0 ? NEAR : FAR, true);
    } else this.slow = 0;
  }

  private recordHit(side: Side, before: { p: Vec; v: Vec }, speed: number) {
    const st = this.stats;
    st.rally++; st.longestRally = Math.max(st.longestRally, st.rally);
    if (side !== NEAR) return;
    st.hits++;
    const pv = this.world.puck.v;
    if (before.v.y > 1.0 && before.p.y > HL * 0.3) st.saves++;
    if (pv.y < -0.8) {
      st.shots++;
      st.fastest = Math.max(st.fastest, speed);
      const x = predictCrossing(this.world.puck, -HL);
      if (x !== null && Math.abs(x) < GHW) st.shotsOnGoal++;
    }
  }

  private goalScored(scorer: Side) {
    const bank = this.lastStriker === scorer ? this.railSinceStrike : null;
    if (bank) this.events.push({ kind: 'bankGoal', scorer, railPoint: bank });
    this.clearPenalties();
    if (this.setup.mode === 'bankChallenge') {
      this.lastScorer = scorer;
      this.events.push({ kind: 'goal', scorer });
      if (scorer === NEAR && bank) { this.challengeCleared = true; this.score[NEAR]++; }
      else this.events.push({ kind: 'challengeMiss', direct: scorer === NEAR });
      this.setPhase('goalScored');
      return;
    }
    if (this.setup.mode === 'match' || scorer === NEAR) this.score[scorer]++;
    this.lastScorer = scorer;
    this.stats.rally = 0;
    this.events.push({ kind: 'goal', scorer });
    this.setPhase('goalScored');
    if (this.setup.mode === 'match' && this.score[scorer] >= this.setup.goalsToWin) this.winner = scorer;
  }

  private afterGoal() {
    if (this.setup.mode === 'bankChallenge') {
      if (this.challengeCleared || this.challengeShot >= BANK_CHALLENGE.shots) {
        this.setPhase('matchEnded');
        this.events.push({ kind: 'challengeEnded', cleared: this.challengeCleared, shot: this.challengeShot });
      } else this.startChallengeShot(this.challengeShot + 1, true);
      return;
    }
    if (this.winner !== null) { this.setPhase('matchEnded'); this.events.push({ kind: 'matchWon', by: this.winner }); return; }
    this.startFaceoff(this.lastScorer !== null ? other(this.lastScorer) : NEAR, true);
  }

  // Ouch: a fast puck into a mallet that wasn't pushing into it. Once per impact; never stacks.
  private checkOuch(side: Side, point: Vec, before: { p: Vec; v: Vec }) {
    const o = this.ouch;
    if (!o.enabled || !(this.phase === 'playing' || this.phase === 'faceoff') || this.penalty[side] !== 0) return;
    const m = this.world.mallets[side];
    const n = norm(sub(point, m.p));
    if (n.x === 0 && n.y === 0) return;
    if (-dot(before.v, n) >= o.minImpact && dot(m.v, n) < o.maxPush) {
      this.penalty[side] = o.duration;
      this.events.push({ kind: 'ouch', side, point });
    }
  }

  private clearPenalties() {
    for (const side of [NEAR, FAR] as Side[]) {
      if (this.penalty[side] > 0) { this.penalty[side] = 0; this.events.push({ kind: 'ouchEnded', side }); }
    }
  }

  private startChallengeShot(n: number, emit: boolean) {
    this.challengeShot = n;
    this.settle = 0; this.slow = 0;
    this.lastStriker = null; this.railSinceStrike = null;
    this.clearPenalties();
    this.world.puckActive = true;
    this.world.puck = { p: { ...BANK_CHALLENGE.puckStart }, v: v(0, 0) };
    this.world.mallets[NEAR] = { p: home(NEAR), v: v(0, 0) };
    this.world.mallets[FAR] = { p: { ...BlockerDriver.post }, v: v(0, 0) };
    if (this.player) this.player.finger = null;
    this.far.reset();
    this.faceoffSide = NEAR;
    this.setPhase('faceoff', emit);
    if (emit) this.events.push({ kind: 'challengeShot', number: n });
  }

  private challengeStep(dt: number) {
    if (this.phase !== 'playing') return;
    this.settle = len(this.world.puck.v) < 0.05 ? this.settle + dt : 0;
    if (this.settle > 0.4 || this.phaseTime > BANK_CHALLENGE.shotTimeout) {
      this.events.push({ kind: 'challengeMiss', direct: false });
      this.setPhase('goalScored');
    }
  }

  private startFaceoff(receiver: Side, emit: boolean) {
    this.faceoffSide = receiver;
    this.slow = 0;
    this.lastStriker = null; this.railSinceStrike = null;
    this.clearPenalties();
    this.world.puckActive = true;
    this.world.puck = { p: v(0, sideSign(receiver) * HL * 0.42), v: v(0, 0) };
    for (const side of [NEAR, FAR] as Side[]) {
      const m = this.world.mallets[side];
      if (len(sub(m.p, this.world.puck.p)) < PHYS.malletRadius + PHYS.puckRadius + 0.02) m.p = home(side);
      m.v = v(0, 0);
    }
    this.far.reset();
    if (emit) this.events.push({ kind: 'faceoff', receiver });
    this.setPhase('faceoff', emit);
  }

  private setPhase(p: Phase, emit = true) {
    this.phase = p; this.phaseTime = 0;
    if (emit) this.events.push({ kind: 'phase', phase: p });
  }
}
