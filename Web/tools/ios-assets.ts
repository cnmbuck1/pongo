// Draws the iOS app's 2D assets (app icon, wordmark, launch image) with the brand kit.
// Run: node tools/render-ios-assets.mjs (writes into App/NeonSlapshot/Resources/Assets.xcassets).
import { drawOrbIcon } from '../src/orb/cnmbuck-orb';
import { drawWordmark, drawLaunch } from '../src/wordmark';

const png = (c: HTMLCanvasElement) => c.toDataURL('image/png').split(',')[1];
function canvas(w: number, h = w) { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; }

/** App icon: the Orb as the puck on a dark rink, between a cyan and a purple mallet arc. No transparency. */
function appIcon() {
  const S = 1024, c = canvas(S), g = c.getContext('2d')!;
  g.fillStyle = '#04070f'; g.fillRect(0, 0, S, S);
  const glow = g.createRadialGradient(S / 2, S / 2, 0, S / 2, S / 2, S * 0.62);
  glow.addColorStop(0, '#0c2350'); glow.addColorStop(1, '#04070f');
  g.fillStyle = glow; g.fillRect(0, 0, S, S);
  const neon = (color: string, draw: () => void, w: number) => {
    g.save(); g.strokeStyle = color; g.lineWidth = w; g.shadowColor = color; g.shadowBlur = 40; g.lineCap = 'round';
    g.beginPath(); draw(); g.stroke(); g.restore();
  };
  // Centre line and circle
  neon('rgba(0,229,255,0.45)', () => { g.moveTo(S * 0.06, S / 2); g.lineTo(S * 0.94, S / 2); }, 10);
  neon('rgba(0,229,255,0.45)', () => g.arc(S / 2, S / 2, S * 0.33, 0, Math.PI * 2), 10);
  // Goal creases
  neon('#00e5ff', () => g.arc(S / 2, S * 1.02, S * 0.2, Math.PI, 0), 18);
  neon('#b44dff', () => g.arc(S / 2, -S * 0.02, S * 0.2, 0, Math.PI), 18);
  drawOrbIcon(g, S * 0.56, S * 0.22, S * 0.22);
  return c;
}

function wordmark() {
  const c = canvas(1600, 640);
  drawWordmark(c.getContext('2d')!, 1600, 640);
  return c;
}

/** Launch screen image: the Orb above the title, on a transparent background. */
function launch() {
  const c = canvas(1200, 1100);
  drawLaunch(c.getContext('2d')!, 1200, 1100);
  return c;
}

(window as unknown as { assets: unknown }).assets = {
  'AppIcon.appiconset/AppIcon-1024.png': png(appIcon()),
  'Wordmark.imageset/Wordmark.png': png(wordmark()),
  'Launch.imageset/Launch.png': png(launch()),
};
