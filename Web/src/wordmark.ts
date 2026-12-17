// NEON SLAPSHOT title lettering: plain letters (a regular O), a tight gap between the
// two words and a soft glow. Shared by the web build's arena board and the iOS asset renderer.
import { drawOrbIcon } from './orb/cnmbuck-orb';

function spaced(g: CanvasRenderingContext2D, word: string, cx: number, cy: number, fs: number, track: number, fill: string, glow: string) {
  g.font = `800 ${fs}px -apple-system, "Helvetica Neue", Arial, sans-serif`;
  g.textBaseline = 'middle'; g.textAlign = 'left';
  const sp = fs * track;
  const widths = [...word].map((c) => g.measureText(c).width);
  let x = cx - (widths.reduce((a, b) => a + b, 0) + sp * (word.length - 1)) / 2;
  [...word].forEach((c, i) => {
    g.shadowColor = glow; g.shadowBlur = fs * 0.14;
    g.fillStyle = fill; g.fillText(c, x, cy);
    g.shadowBlur = 0; g.fillText(c, x, cy);
    x += widths[i] + sp;
  });
}

/** The title centred in a w×h box: NEON over SLAPSHOT. */
export function drawWordmark(g: CanvasRenderingContext2D, w: number, h: number) {
  const fs = Math.min(w / 4.2, h / 1.75);
  g.save();
  spaced(g, 'NEON', w / 2, h / 2 - fs * 0.3, fs, 0.08, '#eef8ff', 'rgba(10,140,255,0.55)');
  spaced(g, 'SLAPSHOT', w / 2, h / 2 + fs * 0.47, fs * 0.44, 0.32, '#00e5ff', 'rgba(0,229,255,0.45)');
  g.restore();
}

/** iOS launch image: the Cnmbuck Orb (brand kit, unchanged) above the title. */
export function drawLaunch(g: CanvasRenderingContext2D, w: number, h: number) {
  const orb = Math.min(w, h) * 0.42;
  drawOrbIcon(g, orb, w / 2 - orb / 2, 0);
  g.save();
  g.translate(0, orb * 0.9);
  drawWordmark(g, w, h - orb * 0.9);
  g.restore();
}
