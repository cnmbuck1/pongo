// Builds dist/index.html: one self-contained page (three.js and the game bundled inline).
import { build } from 'esbuild';
import { mkdirSync, writeFileSync } from 'node:fs';

const js = await build({
  entryPoints: ['src/main.ts'],
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'es2020',
  write: false,
  legalComments: 'none',
});
const code = js.outputFiles[0].text.replace(/<\/script/gi, '<\\/script');

const html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<title>Neon Slapshot</title>
<meta name="claude:search" content="Neon Slapshot is a 3D neon air hockey game you play in the browser against a CPU opponent. Drag your finger to move your mallet, bank the glowing puck off the rails and score in the CPU's goal. It has three difficulty levels, a practice mode and a match scoreboard, in a dark arcade arena look.">
<meta name="theme-color" content="#04070f">
<style>
:root{color-scheme:dark;--cyan:#00e5ff;--violet:#a98bff;--ink:#eaf6ff;--dim:#9fb3c8;--bg:#04070f}
*{box-sizing:border-box;min-width:0;-webkit-tap-highlight-color:transparent}
html,body{margin:0;height:100%;background:var(--bg);color:var(--ink);font:16px/1.4 -apple-system,"Helvetica Neue",Arial,sans-serif;overflow:hidden;user-select:none;-webkit-user-select:none;touch-action:none}
canvas#c{position:fixed;inset:0;width:100%;height:100%;display:block;touch-action:none}
.layer{position:fixed;inset:0;display:none;pointer-events:none}
.layer.on{display:flex}
button{font:inherit;color:inherit;cursor:pointer;pointer-events:auto}
button:focus-visible{outline:2px solid var(--cyan);outline-offset:2px}
:root{--sab:env(safe-area-inset-bottom)}
#menu{flex-direction:column;align-items:center;gap:clamp(8px,1.6vh,16px);padding:max(18px,env(safe-area-inset-top)) 20px max(10px,env(safe-area-inset-bottom));background:linear-gradient(#04070fe6,#04070f00 22%,#04070f00 50%,#04070fee 66%)}
#title{flex:none;text-align:center;line-height:1;margin-top:clamp(4px,2vh,18px)}
#title .t1{font-size:min(17vw,9.5vh,76px);font-weight:800;letter-spacing:.08em;color:#eef8ff;text-shadow:0 0 14px #0a8cff66}
#title .t2{font-size:min(7.4vw,4.2vh,33px);font-weight:800;letter-spacing:.32em;margin:.12em 0 0 .32em;color:var(--cyan);text-shadow:0 0 10px #00e5ff55}
#art{flex:1 1 0;width:100%;min-height:90px}
.panel{width:min(100%,420px);display:grid;gap:10px;pointer-events:auto;flex:none}
.label{font-size:12px;color:var(--dim);font-weight:800;letter-spacing:.12em;text-transform:uppercase;margin:0 0 -4px 2px}
.seg{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));background:#ffffff0d;border:1px solid #00e5ff40;border-radius:12px;padding:3px;gap:3px}
.seg button{border:0;background:none;border-radius:9px;min-height:42px;font-size:15px;font-weight:700;white-space:nowrap}
.seg button[aria-pressed=true]{background:var(--cyan);color:#04121a}
.btn{min-height:50px;border-radius:14px;border:1.2px solid #00e5ff88;background:#ffffff0d;font-size:16px;font-weight:800;letter-spacing:.04em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;padding:0 8px}
.btn.primary{background:var(--cyan);color:#04121a;border:0;font-size:19px;min-height:56px;box-shadow:0 0 24px #00e5ff88}
.row{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.secondary{min-height:46px;font-size:15px}
footer{width:min(100%,420px);display:grid;grid-template-columns:44px 1fr 44px;align-items:center;flex:none;pointer-events:auto}
#sound{width:44px;height:44px;border-radius:22px;border:1px solid #ffffff22;background:#ffffff0d;display:grid;place-items:center;color:var(--ink)}
#sound[aria-pressed=false]{color:var(--dim)}
.studio{display:flex;align-items:center;justify-content:center;gap:6px;font-size:11px;color:var(--dim);font-weight:700;letter-spacing:.2em}
.studio canvas{width:16px;height:16px}
#hud{flex-direction:column;align-items:stretch;padding:max(10px,env(safe-area-inset-top)) 10px 0}
.top{display:grid;grid-template-columns:minmax(0,1fr) 44px;gap:10px;align-items:center;width:min(100%,520px);margin:0 auto}
.bar{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;gap:6px;background:#050a16d9;border:1px solid #00e5ff40;border-radius:16px;padding:4px 12px;min-height:44px}
.bar .side{display:flex;align-items:center;gap:8px;white-space:nowrap}
.bar .side.r{justify-content:flex-end}
.bar .n{font-size:26px;font-weight:900;font-variant-numeric:tabular-nums;min-width:1.1em;text-align:center;line-height:1}
.bar .who{font-size:12px;font-weight:800;letter-spacing:.08em}
.bar .mid{font-size:11px;font-weight:800;color:var(--dim);letter-spacing:.08em;white-space:nowrap;text-align:center}
#cue{height:20px;margin-top:6px;text-align:center;font-size:13px;font-weight:900;letter-spacing:.08em;white-space:nowrap;overflow:hidden;color:var(--cyan);text-shadow:0 0 8px currentColor;opacity:0;transition:opacity .15s}
#cue.on{opacity:1}
#cue.pulse{animation:pulse 1.1s ease-in-out infinite alternate}
#pauseBtn{width:44px;height:44px;border-radius:22px;border:1px solid #ffffff22;background:#ffffff14;font-size:15px;font-weight:900;pointer-events:auto}
#pauseLevel{color:var(--dim);font-weight:700;margin:-4px 0 8px}
#callout{white-space:pre-line;line-height:1.1;position:fixed;left:0;right:0;top:44%;text-align:center;font-size:clamp(30px,9vw,54px);font-weight:900;letter-spacing:.06em;opacity:0;transform:scale(.85);text-shadow:0 0 18px currentColor;pointer-events:none}
#callout.pop{animation:pop 1.3s ease-out forwards}
@keyframes pop{0%{opacity:0;transform:scale(.8)}12%{opacity:1;transform:scale(1.04)}20%{transform:scale(1)}75%{opacity:1}100%{opacity:0}}
@keyframes pulse{from{opacity:.45}to{opacity:1}}
.sheet{align-items:center;justify-content:center;background:#02050cf2;padding:24px}
.sheet .panel{text-align:center}
.sheet h2{margin:0 0 4px;font-size:44px;font-weight:900;letter-spacing:.08em;text-shadow:0 0 16px currentColor}
#resScore{font-size:28px;font-weight:900;margin-bottom:6px}
#resStats{display:grid;gap:6px;margin:6px 0 14px}
#resStats div{display:flex;justify-content:space-between;border-bottom:1px solid #ffffff18;padding:6px 2px;font-size:16px}
#resStats span{color:var(--dim)}
.tip{color:var(--dim);font-size:15px;margin:4px 0 8px}
.sheet p{margin:0 0 10px}
.choice{display:grid;gap:4px;text-align:left;padding:14px 16px;min-height:64px;white-space:normal}
.choice small{font-size:13px;font-weight:600;color:var(--dim);letter-spacing:0}
#how .panel{text-align:left;max-width:420px}
#how li{margin:0 0 10px}
#how h3{margin:0 0 10px;font-size:24px;color:var(--cyan)}
#loading{position:fixed;inset:0;display:grid;place-items:center;color:var(--dim);font-weight:700}
@media (prefers-reduced-motion:reduce){#callout.pop,#cue.pulse{animation:none;opacity:1}}
</style>
</head>
<body>
<canvas id="c"></canvas>
<div id="loading">Loading Neon Slapshot…</div>
<div id="menu" class="layer on">
  <h1 id="title" aria-label="Neon Slapshot" style="margin:0"><div class="t1">NEON</div><div class="t2">SLAPSHOT</div></h1>
  <div id="art" aria-hidden="true"></div>
  <div class="panel">
    <div class="label" id="diffLabel">Difficulty</div>
    <div class="seg" id="diff" role="group" aria-labelledby="diffLabel"><button>Easy</button><button>Normal</button><button>Hard</button></div>
    <button class="btn primary" id="play">PLAY VS CPU</button>
    <div class="row"><button class="btn secondary" id="practice">Practice</button><button class="btn secondary" id="howBtn">How to Play</button></div>
  </div>
  <footer><button id="sound" aria-label="Sound on"></button><div class="studio"><canvas id="orbMark" width="64" height="64"></canvas>CNMBUCK STUDIOS</div><span></span></footer>
</div>
<div id="hud" class="layer">
  <div class="top">
    <div class="bar" id="bar">
      <div class="side"><span class="who" id="youName" style="color:var(--cyan)">YOU</span><span class="n" id="you" style="color:var(--cyan)">0</span></div>
      <span class="mid" id="label">FIRST TO 7</span>
      <div class="side r"><span class="n" id="cpu" style="color:var(--violet)">0</span><span class="who" id="cpuName" style="color:var(--violet)">CPU</span></div>
    </div>
    <button id="pauseBtn" aria-label="Pause">II</button>
  </div>
  <div id="cue"></div>
</div>
<div id="callout"></div>
<div id="practiceSheet" class="layer sheet"><div class="panel">
  <h3 style="margin:0 0 6px;font-size:24px;color:var(--cyan)">Practice</h3>
  <button class="btn choice" id="freePractice">Free Practice<small>A goalie who only blocks. Work on any shot.</small></button>
  <button class="btn choice" id="bankChallenge">Bank Shot Challenge<small>Score off either side rail in 3 shots.</small></button>
  <button class="btn secondary" id="practiceClose">Back</button>
</div></div>
<div id="objective" class="layer sheet"><div class="panel">
  <h3 style="margin:0 0 6px;font-size:24px;color:#ffb45c">Bank Shot Challenge</h3>
  <p style="font-size:20px;font-weight:800">Score off either side rail in 3 shots.</p>
  <p class="tip">A defender blocks the straight path. Hit a side rail after your last strike, then into the goal. Posts and end walls don't count.</p>
  <button class="btn primary" id="objectiveStart">START</button>
</div></div>
<div id="pause" class="layer sheet"><div class="panel">
  <h2 style="color:var(--ink)">PAUSED</h2>
  <div id="pauseLevel"></div>
  <button class="btn primary" id="resume">RESUME</button>
  <button class="btn" id="restart">RESTART</button>
  <button class="btn" id="quit">MAIN MENU</button>
</div></div>
<div id="results" class="layer sheet"><div class="panel">
  <h2 id="resTitle">VICTORY</h2>
  <div id="resScore">7 – 3</div>
  <div id="resStats"></div>
  <button class="btn primary" id="again">PLAY AGAIN</button>
  <button class="btn" id="menuBtn">MAIN MENU</button>
</div></div>
<div id="how" class="layer sheet"><div class="panel">
  <h3>How to play</h3>
  <ul>
    <li><b>Drag anywhere</b> on the screen. Your cyan mallet follows your finger, a little ahead of it so you can always see it.</li>
    <li><b>Hit the puck</b> (the flat orange disc) into the purple goal at the far end. A quick flick through the puck is a slapshot; a slow push is a soft shot you can place.</li>
    <li>The puck goes where you hit it: strike it dead centre to go straight, or off-centre to angle it. <b>Bank</b> it off a side rail to get round the CPU.</li>
    <li>You can't cross the centre line. <b>Defend</b> by staying between the puck and your goal.</li>
    <li>First to 7 goals wins. Start on <b>Easy</b>; move up to Normal and Hard when you're ready. After a goal, the player who was scored on gets the puck.</li>
    <li><b>Ouch!</b> If the puck smacks into your mallet while you're not hitting it, your mallet is slowed for half a second. The same goes for the CPU.</li>
    <li><b>Bank goals</b>: score off a side rail after your last hit for a BANK GOAL! It still counts one point.</li>
    <li><b>Practice</b> has Free Practice (a goalie who only blocks) and the <b>Bank Shot Challenge</b>: score off either side rail in 3 shots.</li>
  </ul>
  <button class="btn primary" id="howClose">GOT IT</button>
</div></div>
<script>${code}</script>
</body>
</html>`;

mkdirSync('dist', { recursive: true });
writeFileSync('dist/index.html', html);
console.log('dist/index.html', (html.length / 1024).toFixed(0), 'KB');
