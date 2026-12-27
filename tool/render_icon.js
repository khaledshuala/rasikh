// Renders tool/icon.svg into the launcher icons. Usage: node tool/render_icon.js
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
(async () => {
  const root = path.join(__dirname, '..');
  const svg = fs.readFileSync(path.join(__dirname, 'icon.svg'), 'utf8');
  const res = path.join(root, 'android/app/src/main/res');
  const b = await chromium.launch();
  const page = await b.newPage();
  async function shot(file, size, { bg = 'transparent', radius = 0, zoom = 1 }) {
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<body style="margin:0;background:transparent"><div style="width:${size}px;height:${size}px;overflow:hidden;border-radius:${radius * 100}%;background:${bg}">
      <div style="width:100%;height:100%;transform:scale(${zoom})">${svg}</div></div>`);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    await page.screenshot({ path: file, omitBackground: true });
  }
  for (const [d, k] of [['mdpi', 1], ['hdpi', 1.5], ['xhdpi', 2], ['xxhdpi', 3], ['xxxhdpi', 4]]) {
    await shot(path.join(res, `mipmap-${d}/ic_launcher_foreground.png`), 108 * k, {});
    await shot(path.join(res, `mipmap-${d}/ic_launcher.png`), 48 * k, { bg: '#1B6B52', radius: 0.22, zoom: 1.45 });
  }
  await shot(path.join(root, 'assets/icon.png'), 512, { bg: '#1B6B52', zoom: 1.45 });
  await b.close();
})();
