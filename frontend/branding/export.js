// Exporte les PNG à partir des SVG (npm/Playwright requis). Usage : node branding/export.js
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const here = __dirname;
const web = path.join(here, '..', 'web');
const svg = (n) => fs.readFileSync(path.join(here, 'svg', n), 'utf8');
const font = (f) => 'data:font/ttf;base64,' + fs.readFileSync(path.join(here, '..', 'assets', 'fonts', f)).toString('base64');

const jobs = [
  ['icon.svg', 192, 'icons/Icon-192.png'],
  ['icon.svg', 512, 'icons/Icon-512.png'],
  ['icon-maskable.svg', 192, 'icons/Icon-maskable-192.png'],
  ['icon-maskable.svg', 512, 'icons/Icon-maskable-512.png'],
  ['icon-maskable.svg', 180, 'apple-touch-icon.png'], // iOS arrondit lui-même
  ['favicon.svg', 32, 'favicon.png'],
  ['favicon.svg', 48, 'favicon-48.png'],
];

(async () => {
  const b = await chromium.launch();
  for (const [file, size, out] of jobs) {
    const p = await b.newPage({ viewport: { width: size, height: size } });
    await p.setContent(`<body style="margin:0;background:transparent">${svg(file).replace('<svg ', `<svg width="${size}" height="${size}" `)}</body>`);
    await p.screenshot({ path: path.join(web, out), omitBackground: true });
    await p.close();
  }
  // Image Open Graph 1200x630
  const mark = svg('logo-mark.svg').replace('<svg ', '<svg width="330" height="330" ');
  const p = await b.newPage({ viewport: { width: 1200, height: 630 } });
  await p.setContent(`<style>
    @font-face{font-family:B;src:url(${font('BodoniModa.ttf')});font-weight:400 900}
    @font-face{font-family:D;src:url(${font('DMSans.ttf')});font-weight:100 1000}
    body{margin:0;width:1200px;height:630px;background:radial-gradient(circle at 25% 50%,#1d1b16 0,#101214 60%);
      display:flex;align-items:center;font-family:D;color:#F2EFE8;position:relative;overflow:hidden}
    .m{margin-left:110px;margin-right:80px}
    h1{font-family:B;font-size:128px;font-weight:700;margin:0;letter-spacing:1px;line-height:1}
    h1 span{color:#D8B36D}
    p{font-size:36px;margin:22px 0 0;color:#B9B7B0;letter-spacing:.5px}
    .r{position:absolute;left:0;right:0;height:10px;background:repeating-linear-gradient(90deg,#D8B36D 0 26px,transparent 26px 52px);opacity:.55}
  </style><div class="r" style="top:36px"></div><div class="r" style="bottom:36px"></div>
  <div class="m">${mark}</div><div><h1>Cine<span>Book</span></h1><p>Le cinéma, par atmosphère</p></div>`);
  await p.evaluate(() => document.fonts.ready);
  await p.screenshot({ path: path.join(web, 'og-image.png') });
  await b.close();
})();
