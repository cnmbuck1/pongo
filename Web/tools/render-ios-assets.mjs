// Renders tools/ios-assets.ts in headless Chromium and writes the PNGs into the app's asset catalog.
import { build } from 'esbuild';
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const out = resolve(here, '../../App/NeonSlapshot/Resources/Assets.xcassets');
const js = (await build({ entryPoints: [resolve(here, 'ios-assets.ts')], bundle: true, write: false, format: 'iife' })).outputFiles[0].text;
const { chromium } = createRequire(import.meta.url)('playwright');
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  page.on('pageerror', (e) => console.error(e));
  await page.setContent('<html><body></body></html>');
  await page.addScriptTag({ content: js });
  const assets = await page.evaluate(() => window.assets);
  for (const [path, data] of Object.entries(assets)) {
    mkdirSync(dirname(resolve(out, path)), { recursive: true });
    writeFileSync(resolve(out, path), Buffer.from(data, 'base64'));
    console.log('wrote', path);
  }
} finally { await browser.close(); }
