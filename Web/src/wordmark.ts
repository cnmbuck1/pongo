// NE(O)N SLAPSHOT wordmark: the brand kit's orb wordmark plus a second line. Shared by the web build and the iOS asset renderer.
import { drawOrbWordmark } from './examples/orb-wordmark';

export function drawWordmark(g: CanvasRenderingContext2D, w: number, h: number) {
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
