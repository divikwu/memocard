import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createRequire } from 'node:module';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { before, after, test } from 'node:test';

const uiRoot = fileURLToPath(new URL('../apps/ui/', import.meta.url));
const require = createRequire(`${uiRoot}package.json`);
const { chromium, webkit } = require('playwright');
let server;
let baseURL;
let manifest;
const openNotes = async page => {
  await page.getByRole('navigation', {name: '顶部导航'}).getByRole('button', {name: '笔记', exact: true}).click();
};
const topbarCreate = page => page.locator('.web-top-actions').getByRole('button', {name: '新建笔记', exact: true});
const newNote = async page => {
  await openNotes(page);
  await topbarCreate(page).click();
};
const returnToNotes = async page => {
  await page.getByRole('navigation', {name: '当前位置'}).getByRole('button', {name: '所有笔记', exact: true}).click();
  await page.getByRole('heading', {name: '所有笔记', level: 1, exact: true}).waitFor();
};
before(async () => {
  manifest = JSON.parse(await readFile(`${uiRoot}dist/.vite/manifest.json`, 'utf8'));
  const { preview } = await import(require.resolve('vite'));
  server = await preview({ configFile: false, root: uiRoot, base: './', logLevel: 'error', build: { outDir: `${uiRoot}dist` }, preview: { host: '127.0.0.1', port: 0, strictPort: true } });
  baseURL = `http://127.0.0.1:${server.httpServer.address().port}`;
});
after(async () => { if (server) await new Promise(resolve => server.httpServer.close(resolve)); });

test('edits creation time in local time and persists it across reopening a Web note', {timeout:45_000}, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({timezoneId:'Asia/Shanghai'});
    await page.addInitScript(() => { window.showDirectoryPicker = () => navigator.storage.getDirectory(); });
    await page.goto(baseURL);
    await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      const file = await (await root.getFileHandle('Example.md',{create:true})).createWritable();
      await file.write('---\ncreatedAt: personal field\n---\nExample body');
      await file.close();
    });
    await page.getByRole('button',{name:'打开已有笔记库',exact:true}).click();
    await openNotes(page);
    await page.getByRole('button',{name:'打开 Example',exact:true}).click();
    const edit = page.getByRole('button',{name:'编辑创建时间',exact:true});
    const more = page.getByRole('button',{name:'更多属性',exact:true});
    if (!(await edit.isVisible())) await more.click();
    await edit.click();
    const picker = page.getByLabel('创建日期和时间');
    const original = await picker.inputValue();
    await picker.fill('2024-02-29T01:30');
    await page.getByRole('button',{name:'取消',exact:true}).click();
    await edit.click();
    assert.equal(await picker.inputValue(),original);
    await picker.fill('2024-02-29T01:30');
    await page.getByRole('button',{name:'保存',exact:true}).click();
    await picker.waitFor({state:'hidden'});
    const instant = '2024-02-28T17:30:00.000Z';
    assert.equal(await edit.locator('time').getAttribute('datetime'),instant);
    const stored = await page.evaluate(async () => (await (await (await navigator.storage.getDirectory()).getFileHandle('Example.md')).getFile()).text());
    const {parse} = require('yaml');
    assert.deepEqual(parse(stored.split('---')[1]),{createdAt:'personal field','memocard:createdAt':instant});
    await page.reload();
    await page.getByRole('textbox',{name:'笔记内容',exact:true}).waitFor();
    if (!(await edit.isVisible())) await more.click();
    await edit.click();
    assert.equal(await picker.inputValue(),'2024-02-29T01:30');
  } finally { await browser.close(); }
});

test('quick capture keeps successful images in order when one file in a mixed DNG selection fails', { timeout: 45_000 }, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
    await page.addInitScript(() => {
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
      Object.defineProperty(window, 'webkit', { value: { messageHandlers: { memocard: {
        postMessage() { throw new Error('File-backed Web must use the browser transport'); },
      } } } });
    });
    await page.goto(baseURL + '/#/home');
    await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      const seed = await (await root.getFileHandle('Seed.md', { create: true })).createWritable();
      await seed.write('Seed'); await seed.close();
    });
    await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
    await page.getByRole('button', { name: '打开快速记录', exact: true }).click();
    const [picker] = await Promise.all([
      page.waitForEvent('filechooser'), page.getByRole('button', { name: '添加图片', exact: true }).click(),
    ]);
    const original = Buffer.alloc(21 * 1024 * 1024);
    const fixture = await readFile(new URL('../tests/fixtures/images/gradient.dng', import.meta.url));
    fixture.copy(original);
    assert.equal(picker.isMultiple(), true);
    await picker.setFiles([
      { name: 'icon.png', mimeType: 'image/png', buffer: await readFile(uiRoot + 'dist/favicon.png') },
      { name: 'broken.DNG', mimeType: 'application/octet-stream', buffer: Buffer.from('invalid') },
      { name: 'photo.DNG', mimeType: 'application/octet-stream', buffer: original },
    ]);
    await page.getByText(/broken\.DNG/).waitFor();
    await page.waitForFunction(() => document.querySelectorAll('.ui-capture-images img')[1]?.naturalWidth === 64);
    await page.getByRole('button', { name: '记录', exact: true }).click();
    await page.waitForFunction(() => !document.querySelector('.ui-capture-images img'));
    const saved = await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      const assets = await root.getDirectoryHandle('assets');
      const names = await Array.fromAsync(assets.keys());
      const dng = names.find(name => name.endsWith('.dng'));
      const file = await (await assets.getFileHandle(dng)).getFile();
      const digest = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
      const notes = (await Array.fromAsync(root.keys())).filter(name => name.endsWith('.md') && name !== 'Seed.md');
      const markdown = await (await (await root.getFileHandle(notes[0])).getFile()).text();
      return { names, markdown, digest: Array.from(new Uint8Array(digest)) };
    });
    assert.equal(saved.names.length, 2);
    assert.match(saved.markdown, /!\[[^\]]*\]\(assets\/[^)]+\.png\)[\s\S]*!\[[^\]]*\]\(assets\/[^)]+\.dng\)/);
    assert.deepEqual(Buffer.from(saved.digest), createHash('sha256').update(original).digest());
  } finally { await browser.close(); }
});

for (const interfaceTheme of ['minimal', 'classic']) {
  test(`photo info reads the existing attachment only on demand on desktop and H5 in ${interfaceTheme}`, { timeout: 45_000 },
    () => checkPhotoInfo(interfaceTheme));
}

// One full-tile water polygon exercises the real MVT decoder, clipping and palettes offline.
function photoWaterTile() {
  const { PbfWriter } = require('pbf');
  const tile = new PbfWriter();
  tile.writeMessage(3, (_, layer) => {
    layer.writeVarintField(15, 2);
    layer.writeStringField(1, 'water_polygons');
    layer.writeVarintField(5, 256);
    layer.writeMessage(2, (_, feature) => {
      feature.writeVarintField(3, 3);
      feature.writePackedVarint(4, [9, 0, 0, 26, 512, 0, 0, 512, 511, 0, 15]);
    }, null);
  }, null);
  return Buffer.from(tile.finish());
}

async function checkPhotoInfo(interfaceTheme) {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ colorScheme: 'light', deviceScaleFactor: 2 });
    const tiles = [];
    const tile = photoWaterTile();
    await page.route('https://vector.openstreetmap.org/**', route => {
      tiles.push(route.request());
      return route.fulfill({ contentType: 'application/vnd.mapbox-vector-tile', headers: { 'Access-Control-Allow-Origin': '*' }, body: tile });
    });
    await page.addInitScript(() => { navigator.clipboard.writeText = async text => { window.copied = text; }; });
    const workers = [];
    page.on('worker', worker => workers.push(worker.url()));
    await page.addInitScript(interfaceTheme => {
      localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme, theme: 'system' }));
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
    }, interfaceTheme);
    await page.goto(baseURL + '/#/notes');
    let original = await readFile(new URL('../tests/fixtures/images/info.jpg', import.meta.url));
    if (interfaceTheme === 'classic') {
      // Large APP segments can push the frame dimensions past the initial 256 KiB read.
      const frame = original.indexOf(Buffer.from([0xff, 0xc0]));
      assert.ok(frame > 0);
      const app = Buffer.alloc(65537);
      app.set([0xff, 0xe2, 0xff, 0xff]);
      original = Buffer.concat([original.subarray(0, frame), ...Array(5).fill(app), original.subarray(frame)]);
    }
    const file = await page.evaluateHandle(async bytes => {
      const root = await navigator.storage.getDirectory();
      const dir = await root.getDirectoryHandle('相片', { create: true });
      const file = await dir.getFileHandle('R0009313.jpg', { create: true });
      const image = await file.createWritable();
      await image.write(new Uint8Array(bytes)); await image.close();
      const note = await (await root.getFileHandle('旧图.md', { create: true })).createWritable();
      await note.write('![](相片/R0009313.jpg)'); await note.close();
      return file;
    }, Array.from(original));
    await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
    await page.getByRole('button', { name: '打开 旧图', exact: true }).click();
    await page.getByRole('button', { name: '查看大图', exact: true }).click();
    const dialog = page.locator('.ui-note-viewer');
    const stage = dialog.locator('.photo-stage');
    const toggle = dialog.getByRole('button', { name: '照片信息' });
    const modal = page.getByRole('dialog', { name: '照片信息', exact: true });
    const panel = modal.locator('.photo-info');
    await toggle.waitFor();
    assert.ok(!workers.some(url => url.includes('photo-info.worker')));
    const hasLocation = interfaceTheme === 'minimal';
    const place = '拍摄地点示例 · ' + 'VeryLongPlace'.repeat(6);
    await file.evaluate(async (handle, { withLocation, place }) => {
      const root = await navigator.storage.getDirectory();
      const dir = await root.getDirectoryHandle('.memocard', { create: true });
      const hex = async data => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', data)),
        byte => byte.toString(16).padStart(2, '0')).join('');
      const name = 'photo-info-' + await hex(new TextEncoder().encode('相片/R0009313.jpg')) + '.json';
      const writer = await (await dir.getFileHandle(name, { create: true })).createWritable();
      const digest = await hex(await (await handle.getFile()).arrayBuffer());
      await writer.write(JSON.stringify({ version: 1, digest, fields: {
        originalFilename: 'R0009313.JPG', iso: 42, model: 'ignored', latitude: 19, width: 4,
        ...(withLocation && { longitude: 0, place }),
      } }));
      await writer.close();
    }, { withLocation: hasLocation, place });
    assert.equal(tiles.length, 0);
    for (const width of [1280, 375]) {
      await page.setViewportSize({ width, height: 760 });
      await page.waitForFunction(w => {
        const frame = document.querySelector('.photo-stage').getBoundingClientRect();
        return frame.width === w && frame.height === 760;
      }, width);
      const closeButton = stage.getByRole('button', { name: '关闭图片', exact: true });
      await closeButton.waitFor({ state: 'visible', timeout: 3000 });
      await toggle.click({ trial: true });
      const button = await toggle.boundingBox();
      const close = await closeButton.boundingBox();
      assert.ok(button.y < 64 && Math.abs(button.y - close.y) < 1 && button.x + button.width <= close.x);
      const bounds = await stage.boundingBox();
      await toggle.click();
      await panel.getByText('RICOH GR IIIx HDF', { exact: true }).waitFor({timeout: 6000});
      const content = await panel.innerText();
      assert.doesNotMatch(content, /无法读取/);
      for (const text of ['已从系统相册补全', '原文件名 R0009313.JPG', '2026年12月12日', '15:44', '96 × 128', '无镜头信息', 'ISO 250', '40 mm', '0.3 ev', 'ƒ2.8', '1/40 s']) assert.ok(content.includes(text), content);
      const pixel = () => panel.locator('canvas').evaluate(node =>
        Array.from(node.getContext('2d').getImageData(10, 10, 1, 1).data));
      if (hasLocation) {
        const map = panel.locator('.photo-map[data-state=ready]');
        await map.waitFor({ timeout: 4000 });
        await map.locator('img').evaluate(img => img.decode());
        assert.ok(tiles.length > 0);
        for (const tile of tiles) {
          assert.match(tile.url(), /^https:\/\/vector\.openstreetmap\.org\/shortbread_v1\/14\/\d+\/\d+\.mvt$/);
          assert.equal(tile.headers().referer, baseURL + '/');
        }
        const link = panel.getByRole('link', { name: '在地图中查看 拍摄地点示例' });
        assert.equal(await link.getAttribute('target'), '_blank');
        assert.equal(await link.getAttribute('aria-label'), '在地图中查看 ' + place);
        const url = new URL(await link.getAttribute('href'));
        assert.equal(url.origin, 'https://maps.apple.com');
        assert.equal(url.searchParams.get('ll'), '19,0');
        assert.equal(await panel.getByRole('link', { name: /OpenStreetMap/ }).getAttribute('href'), 'https://www.openstreetmap.org/copyright');
        await map.scrollIntoViewIfNeeded();
        assert.ok(await map.evaluate(el => {
          const { x, y, width, height } = el.getBoundingClientRect();
          return document.elementFromPoint(x + width / 2, y + height / 2)?.closest('a')?.hostname === 'maps.apple.com';
        }));
        const copy = panel.getByRole('button', { name: '复制坐标' });
        const card = panel.locator('.photo-location');
        assert.deepEqual(await pixel(), [140, 219, 245, 255]);
        assert.deepEqual(await card.evaluate(el => {
          const node = selector => el.querySelector(selector);
          const marker = node('.photo-marker');
          const preview = node('.photo-map');
          const box = preview.getBoundingClientRect();
          const pin = marker.getBoundingClientRect();
          const bounds = selector => node(selector).getBoundingClientRect();
          const canvas = node('canvas');
          return [
            getComputedStyle(el).borderRadius, getComputedStyle(node('.photo-place-open')).borderRadius,
            getComputedStyle(preview).borderTopLeftRadius, getComputedStyle(preview).borderBottomRightRadius,
            box.height, canvas.height, canvas.width === Math.round(box.width) * 2,
            pin.width, pin.height, getComputedStyle(marker).borderRadius, getComputedStyle(marker).borderWidth,
            Math.abs(pin.x + 22 - box.x - box.width / 2) < 1, Math.abs(pin.y + 22 - box.y - 80) < 1,
            bounds('.photo-place svg').right <= bounds('.photo-place-copy').left,
            bounds('.photo-place-copy').width, bounds('.photo-place-copy').height,
          ];
        }), ['8px', '8px', '8px', '0px', 160, 320, true, 44, 44, '10px', '3px', true, true, true, 44, 44]);
        const height = (await card.boundingBox()).height;
        await copy.click();
        assert.equal(await page.evaluate(() => window.copied), '19.000000, 0.000000');
        await panel.getByText('已复制坐标').waitFor({ state: 'attached' });
        assert.equal((await card.boundingBox()).height, height);
        await page.evaluate(() => { navigator.clipboard.writeText = async () => { throw new Error('denied'); }; });
        await copy.click();
        const coordinates = panel.getByText('19.000000, 0.000000');
        await coordinates.waitFor({ timeout: 2000 });
        assert.equal(await coordinates.evaluate(el => getComputedStyle(el).userSelect), 'all');
        await map.locator('img').dispatchEvent('error');
        await map.locator('.photo-marker svg').waitFor();
        await page.evaluate(() => { navigator.clipboard.writeText = async text => { window.copied = text; }; });
      } else {
        assert.equal(await panel.locator('.photo-map').count(), 0);
        assert.equal(tiles.length, 0);
      }
      assert.deepEqual(await stage.boundingBox(), bounds);
      assert.ok(await panel.evaluate(node => node.scrollWidth === node.clientWidth));
      assert.equal(await modal.getAttribute('data-slot'), 'drawer-popup');
      assert.equal(await modal.getAttribute('data-swipe-direction'), width === 375 ? 'down' : 'right');
      assert.equal(await modal.locator('[data-slot="drawer-swipe-handle"]').count(), width === 375 ? 1 : 0);
      const colors = () => modal.evaluate(node => ({
        sheet: getComputedStyle(node).backgroundColor,
        card: getComputedStyle(node.querySelector('.photo-info-card')).backgroundColor,
        text: getComputedStyle(node.querySelector('.photo-info')).color,
      }));
      const countBeforeTheme = tiles.length;
      const light = await colors();
      assert.equal(await modal.getAttribute('data-interface-theme'), interfaceTheme);
      assert.notEqual(light.sheet, light.card);
      assert.equal(interfaceTheme === 'minimal' ? light.card : light.sheet, 'rgb(255, 255, 255)');
      await page.emulateMedia({ colorScheme: 'dark' });
      await page.locator('.photo-info-dialog[data-ui-theme=dark]').waitFor();
      const dark = await colors();
      if (hasLocation) {
        assert.equal(await panel.locator('canvas').evaluate(node => getComputedStyle(node).filter), 'none');
        assert.deepEqual(await pixel(), [19, 54, 79, 255]);
      }
      assert.notEqual(dark.sheet, light.sheet);
      assert.notEqual(dark.card, light.card);
      assert.notEqual(dark.text, light.text);
      await page.emulateMedia({ colorScheme: 'light' });
      await page.locator('.photo-info-dialog[data-ui-theme=light]').waitFor();
      assert.deepEqual(await colors(), light);
      if (hasLocation) {
        assert.deepEqual(await pixel(), [140, 219, 245, 255]);
        assert.equal(tiles.length, countBeforeTheme);
      }
      await page.keyboard.press('Tab');
      assert.ok(await modal.evaluate(node => node.contains(document.activeElement)));
      if (width === 375) await modal.getByRole('button', { name: '关闭照片信息' }).click();
      else await page.keyboard.press('Escape');
      await modal.waitFor({ state: 'hidden', timeout: 2000 });
      await page.waitForFunction(() => document.activeElement?.classList.contains('photo-info-toggle'), null, { timeout: 2000 });
      const zoom = dialog.locator('.note-viewer-zoom button');
      if (await zoom.count()) assert.equal(await zoom.evaluateAll(buttons => new Set(buttons.map(node => node.offsetTop)).size), 1);
    }
    await page.keyboard.press('Escape');
    await dialog.waitFor({ state: 'hidden' });
    assert.deepEqual(Buffer.from(await file.evaluate(async handle => Array.from(new Uint8Array(await (await handle.getFile()).arrayBuffer())))), original);
  } finally { await browser.close(); }
}

test('a note imported on iOS plays its Live Photo and keeps the cover when motion is missing', { timeout: 30_000 }, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.route('https://vector.openstreetmap.org/**', route => route.abort());
    await page.addInitScript(() => { window.showDirectoryPicker = () => navigator.storage.getDirectory(); });
    await page.goto(baseURL + '/#/notes');
    // This synthetic photo and its H.264 rendition came through the iOS Photos picker.
    const fixture = new URL('../tests/fixtures/images/sample.livephoto/', import.meta.url);
    const cover = await readFile(new URL('cover.jpg', fixture));
    const motion = await readFile(new URL('motion.mp4', fixture));
    const directory = await page.evaluateHandle(async bytes => {
      const root = await navigator.storage.getDirectory();
      const assets = await root.getDirectoryHandle('assets', { create: true });
      const pair = await assets.getDirectoryHandle('sample.livephoto', { create: true });
      const poster = await (await pair.getFileHandle('cover.jpg', { create: true })).createWritable();
      await poster.write(new Uint8Array(bytes));
      await poster.close();
      const note = await (await root.getFileHandle('Live Photo.md', { create: true })).createWritable();
      await note.write('![](assets/sample.livephoto/cover.jpg)');
      await note.close();
      return pair;
    }, Array.from(cover));
    await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
    await page.getByRole('button', { name: '打开 Live Photo', exact: true }).click();
    await page.getByRole('button', { name: /播放实况照片/ }).click();
    const dialog = page.getByRole('dialog');
    await dialog.getByRole('alert').filter({ hasText: '实况视频暂时无法播放' }).waitFor();
    assert.ok(await dialog.getByRole('img').isVisible());
    await directory.evaluate(async (pair, bytes) => {
      const file = await (await pair.getFileHandle('original.heic', { create: true })).createWritable();
      await file.write(new Uint8Array(bytes)); await file.close();
    }, Array.from(await readFile(new URL('../info.heic', fixture))));
    const info = dialog.getByRole('button', { name: '照片信息' });
    await info.click();
    const panel = page.getByRole('dialog', { name: '照片信息' }).locator('.photo-info');
    await panel.getByText('Apple iPhone 16 Pro').waitFor({ timeout: 6000 });
    for (const text of ['HEIF', '实况', 'ISO 800', '24 mm', '0 ev', 'ƒ1.78', '1/58 s']) assert.ok((await panel.innerText()).includes(text));
    await panel.getByText('地图预览暂不可用').waitFor({ timeout: 4000 });
    assert.doesNotMatch(await panel.innerText(), /-1\.25|-2\.5/);
    const location = panel.getByRole('link', { name: '在地图中查看 拍摄地点' });
    await page.evaluate(() => { navigator.clipboard.writeText = async text => { window.copied = text; }; });
    await panel.getByRole('button', { name: '复制坐标' }).click();
    assert.equal(await page.evaluate(() => window.copied), '-1.250000, -2.500000');
    assert.equal(new URL(await location.getAttribute('href')).searchParams.get('ll'), '-1.25,-2.5');
    await page.getByRole('button', { name: '关闭照片信息' }).click();
    await panel.waitFor({ state: 'hidden' });
    await directory.evaluate(async (pair, bytes) => {
      const file = await (await pair.getFileHandle('motion.mp4', { create: true })).createWritable();
      await file.write(new Uint8Array(bytes));
      await file.close();
    }, Array.from(motion));
    await dialog.getByRole('button', { name: '重试', exact: true }).click();
    await page.waitForFunction(() => {
      const player = document.querySelector('[role="dialog"] video');
      return player?.videoWidth === 320 && player.currentTime > 0.15;
    });
    await dialog.getByRole('button', { name: '关闭图片' }).click();
    assert.equal(await page.locator('video').count(), 0);
  } finally { await browser.close(); }
});

test('DNG with no embedded preview renders from the original file', { timeout: 30_000 }, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.addInitScript(() => { window.showDirectoryPicker = () => navigator.storage.getDirectory(); });
    await page.goto(baseURL + '/#/notes');
    // Synthetic 128 × 96 Bayer gradient. Decoding at half size should produce a 64 × 48 preview.
    const original = await readFile(new URL('../tests/fixtures/images/gradient.dng', import.meta.url));
    await page.evaluate(async bytes => {
      const root = await navigator.storage.getDirectory();
      const assets = await root.getDirectoryHandle('assets', { create: true });
      const image = await (await assets.getFileHandle('gradient.DNG', { create: true })).createWritable();
      await image.write(new Uint8Array(bytes)); await image.close();
      const note = await (await root.getFileHandle('Gradient.md', { create: true })).createWritable();
      await note.write('![](assets/gradient.DNG)'); await note.close();
    }, Array.from(original));
    await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
    const note = page.getByRole('button', { name: '打开 Gradient', exact: true });
    const cover = page.locator('.ui-note-card [data-image-state=loaded] img:not([data-cover-preview])').first();
    const geometry = await cover.evaluate(img => [img.naturalWidth, img.naturalHeight, img.clientWidth / img.clientHeight]);
    assert.equal(geometry[0], 64);
    assert.equal(geometry[1], Math.round(64 / geometry[2]));
    await note.click();
    await page.getByRole('button', { name: '查看大图', exact: true }).click();
    await page.waitForFunction(() => {
      const img = document.querySelector('[role="dialog"] img');
      return img?.naturalWidth === 64 && img.naturalHeight === 48;
    });
    await page.getByRole('button', { name: '照片信息' }).click();
    await page.locator('.photo-info').getByText('MemoCard QA').waitFor({ timeout: 6000 });
    assert.doesNotMatch(await page.locator('.photo-info').innerText(), /64 × 48/);
    const saved = await page.evaluate(async () => {
      const assets = await (await navigator.storage.getDirectory()).getDirectoryHandle('assets');
      const file = await (await assets.getFileHandle('gradient.DNG')).getFile();
      return { names: await Array.fromAsync(assets.keys()), bytes: Array.from(new Uint8Array(await file.arrayBuffer())) };
    });
    assert.deepEqual(saved.names, ['gradient.DNG']);
    assert.deepEqual(Buffer.from(saved.bytes), original);
  } finally { await browser.close(); }
});

for (const [interfaceTheme, layout] of [['classic', 'rail'], ['minimal', 'topbar']]) {
  test(`cold start reserves the selected ${layout} layout while its navigation loads`, { timeout: 20_000 }, async () => {
    const browser = await chromium.launch();
    const gate = Promise.withResolvers();
    try {
      const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
      await page.addInitScript(interfaceTheme => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme })), interfaceTheme);
      const resource = manifest[`ui/web/layouts/${layout}.tsx`].file;
      const other = manifest[`ui/web/layouts/${layout === 'rail' ? 'topbar' : 'rail'}.tsx`].file;
      const requests = [];
      page.on('request', request => requests.push(request.url()));
      await page.route(`${baseURL}/${resource}`, async route => { await gate.promise; await route.continue(); });
      await page.goto(`${baseURL}/#/home`, { waitUntil: 'domcontentloaded' });
      await page.locator('.web-page-content[data-view=home]').waitFor();
      const frame = page.locator('.web-app');
      assert.equal(await frame.getAttribute('data-workspace-layout'), layout);
      assert.equal(await frame.getAttribute('data-interface-theme'), interfaceTheme);
      assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).count(), 0);
      const shell = frame.locator('.web-app-shell');
      const before = await shell.boundingBox();
      gate.resolve();
      await page.getByRole('navigation', { name: layout === 'rail' ? '桌面导航' : '顶部导航', exact: true }).waitFor();
      assert.deepEqual(await shell.boundingBox(), before);
      assert.ok(!requests.includes(`${baseURL}/${other}`));
    } finally { gate.resolve(); await browser.close(); }
  });
}

function recordRefreshFrames() {
  window.refreshFrames = new Set();
  function sample() {
    const content = document.querySelector('.web-page-content');
    if (content) {
      const layout = content.closest('.web-app').dataset.workspaceLayout;
      const oldSidebar = Boolean(document.querySelector('[data-slot="sidebar-container"]'));
      const { x, y, width } = content.getBoundingClientRect();
      window.refreshFrames.add(JSON.stringify([layout, content.dataset.view, content.hasAttribute('data-detail'), oldSidebar, x, y, width, getComputedStyle(content).paddingTop]));
    }
    requestAnimationFrame(sample);
  }
  requestAnimationFrame(sample);
}

async function assertStableRefresh(page, view, layout) {
  const frames = await page.evaluate(async () => {
    await new Promise(requestAnimationFrame);
    return Array.from(window.refreshFrames, value => JSON.parse(value));
  });
  assert.equal(frames.length, 1, JSON.stringify({ view, layout, frames }));
  assert.deepEqual(frames[0].slice(0, 4), [layout, view === 'detail' ? 'notes' : view, view === 'detail', false]);
}

function refreshGeometry(selectors = ['.web-app-shell', '.web-app-main', '.web-page-content', '.web-collection-heading h1', '.web-crumb', '.ui-note-cards', '.ui-note-list', '.ui-tag-directory-panel', '.ui-tag-directory-groups', '.note-page-title']) {
  return Object.fromEntries(selectors.flatMap(selector => {
    const element = document.querySelector(selector);
    if (!element) return [];
    const { x, y, width } = element.getBoundingClientRect();
    const { paddingTop, paddingLeft } = getComputedStyle(element);
    return [[selector, [x, y, width, paddingTop, paddingLeft]]];
  }));
}

for (const [interfaceTheme, desktopLayout] of [['classic', 'rail'], ['minimal', 'topbar']]) {
  test(`refresh preserves collection and detail geometry in ${interfaceTheme}`, { timeout: 60_000 }, async () => {
    const browser = await chromium.launch();
    try {
      const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
      page.setDefaultTimeout(5000);
      await page.addInitScript(theme => {
        window.showDirectoryPicker = () => navigator.storage.getDirectory();
        localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: theme }));
      }, interfaceTheme);
      await page.addInitScript(recordRefreshFrames);
      await page.goto(baseURL + '/#/notes');
      await page.evaluate(async () => {
        const root = await navigator.storage.getDirectory();
        const file = await root.getFileHandle('Refresh proof.md', { create: true });
        const stream = await file.createWritable();
        await stream.write('---\ntags: [refresh]\n---\nExample body.');
        await stream.close();
      });
      await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
      const note = page.getByRole('button', { name: '打开 Refresh proof', exact: true });
      await note.click();
      const editor = page.getByRole('textbox', { name: '笔记内容', exact: true });
      await editor.waitFor();
      const routes = [
        ['notes', '#/notes', note],
        ['tags', '#/tags', page.locator('.ui-tag-directory-groups')],
        ['detail', new URL(page.url()).hash, editor],
      ];
      for (const width of [1440, 390]) {
        await page.setViewportSize({ width, height: 900 });
        for (const [view, hash, ready] of routes) {
          await page.goto(baseURL + '/' + hash);
          await ready.waitFor();
          const gate = Promise.withResolvers();
          const layout = width < 768 ? 'drawer' : desktopLayout;
          const resources = [manifest[`ui/web/appearance/themes/${interfaceTheme}.css?inline`].file];
          if (layout !== 'drawer') resources.push(manifest[`ui/web/layouts/${layout}.tsx`].file);
          const hold = async route => { await gate.promise; await route.continue(); };
          try {
            for (const file of resources) await page.route(baseURL + '/' + file, hold);
            await page.reload({ waitUntil: 'domcontentloaded' });
            await ready.waitFor();
            const frame = page.locator('.web-app');
            assert.equal(await frame.getAttribute('data-workspace-layout'), layout);
            assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).count(), 0);
            const before = await page.evaluate(refreshGeometry);
            gate.resolve();
            await page.locator(`style[data-workspace-style="${interfaceTheme}"]`).waitFor({ state: 'attached' });
            if (layout === 'rail' && view === 'detail') await page.getByRole('button', { name: '导航菜单' }).waitFor();
            else if (layout !== 'drawer') await page.getByRole('navigation', { name: layout === 'rail' ? '桌面导航' : '顶部导航', exact: true }).waitFor();
            assert.deepEqual(await page.evaluate(refreshGeometry), before, `${view}, ${width}px, ${layout}`);
            await assertStableRefresh(page, view, layout);
          } finally {
            gate.resolve();
            for (const file of resources) await page.unroute(baseURL + '/' + file, hold);
          }
        }
      }
    } finally { await browser.close(); }
  });
}

test('refresh and layout switches keep the note toolbar and first row in place', { timeout: 60_000 }, async () => {
  const browser = await chromium.launch();
  const html = (await readFile(uiRoot + 'dist/index.html', 'utf8')).replace('<head>', '<head><meta name="memocard-local-web" content="1">');
  const notes = Array.from({ length: 32 }, (_, i) => ({
    id: String(i), sourceUrl: i + '.md', relativePath: i + '.md', contentHash: 'hash', title: 'Note ' + i, body: 'Example', tags: [],
    createdAt: '2026-01-01', updatedAt: '2026-01-01',
  }));
  try {
    for (const width of [1440, 390]) for (const theme of ['classic', 'minimal']) {
      const page = await browser.newPage({ viewport: { width, height: 900 } });
      const capabilities = ['getStatus', 'queryNotes', 'getNote', 'saveNote'];
      const coverage = { complete: true, indexed: notes.length, pending: 0, issues: 0 };
      let pending;
      try {
        await page.addInitScript(theme => {
          localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: theme }));
          requestAnimationFrame(function firstCollectionFrame() {
            const collection = document.querySelector('.ui-note-collection');
            if (collection) window.firstCollectionLayout = collection.dataset.layout;
            else requestAnimationFrame(firstCollectionFrame);
          });
        }, theme);
        await page.route(baseURL + '/', route => route.fulfill({ contentType: 'text/html', body: html }));
        await page.route(baseURL + '/api/bridge', async route => {
          const { operation } = route.request().postDataJSON();
          let data;
          if (operation === 'getEnvironment') data = { platform: 'web', storage: 'local-web', capabilities };
          else if (operation === 'getStatus') data = { connected: true, vaultId: 'test', vaultName: 'Test', capabilities, coverage };
          else {
            assert.equal(operation, 'queryNotes');
            await pending?.promise;
            data = { notes, nextCursor: null, coverage };
          }
          await route.fulfill({ json: { ok: true, data } });
        });
        const switchTo = async layout => {
          if (width < 768) {
            await page.getByRole('button', { name: /^视图选项/ }).click();
            await page.getByRole('menuitemradio', { name: layout === 'cards' ? '卡片' : '列表', exact: true }).click();
          } else await page.getByRole('button', { name: layout === 'cards' ? '卡片布局' : '列表布局', exact: true }).click();
        };
        const measure = async (layout, loading) => (await page.waitForFunction(({ layout, loading }) => {
          const collection = document.querySelector(`.web-app-scroll .ui-note-collection[data-layout=${layout}]`);
          const items = collection?.querySelector(loading ? '[data-slot=collection-skeleton]' : 'ul.ui-note-items');
          if (!items?.firstElementChild) return false;
          const scroller = collection.closest('.web-app-scroll');
          const toolbar = collection.querySelector('.ui-note-toolbar');
          const rect = element => {
            const { x, y, width, height } = element.getBoundingClientRect();
            return [x, y, width, height];
          };
          return { toolbar: rect(toolbar), first: rect(items.firstElementChild), scroll: scroller.scrollTop,
            excess: loading ? scroller.scrollHeight - scroller.clientHeight : 0 };
        }, { layout, loading })).jsonValue();
        for (const view of ['home', 'notes']) {
          await page.goto(baseURL + '/#/' + view);
          await page.locator('ul.ui-note-items').waitFor();
          for (const layout of ['cards', 'list']) {
            const other = layout === 'cards' ? 'list' : 'cards';
            await switchTo(layout);
            const ready = await measure(layout, false);
            pending = Promise.withResolvers();
            await page.reload({ waitUntil: 'domcontentloaded' });
            const loading = await measure(layout, true);
            assert.equal(await (await page.waitForFunction(() => window.firstCollectionLayout)).jsonValue(), layout);
            assert.deepEqual(loading, ready, `${theme} ${view} ${width}px refresh ${layout}`);
            if (width === 1440 && theme === 'minimal' && view === 'home' && layout === 'list') {
              const top = await page.locator('[data-slot=collection-skeleton]').evaluate(items => items.getBoundingClientRect().top);
              await page.setViewportSize({ width, height: Math.ceil(top) + 8 });
              await page.waitForFunction(() => {
                const scroller = document.querySelector('.web-app-scroll');
                return scroller.scrollHeight === scroller.clientHeight;
              });
              await page.setViewportSize({ width, height: 900 });
            }
            await switchTo(other);
            const switched = await measure(other, true);
            assert.deepEqual(switched.toolbar, ready.toolbar);
            pending.resolve();
            assert.deepEqual(await measure(other, false), switched, `${theme} ${view} ${width}px switched to ${other}`);
          }
        }
      } finally { pending?.resolve(); await page.close(); }
    }
  } finally { await browser.close(); }
});

for (const view of ['settings', 'trash']) {
  test(`refresh keeps the ${view} layout while the vault, page and theme load`, { timeout: 60_000 }, async () => {
    const browser = await chromium.launch();
    const html = (await readFile(`${uiRoot}dist/index.html`, 'utf8')).replace('<head>', '<head><meta name="memocard-local-web" content="1">');
    const feature = manifest[view === 'settings' ? 'ui/web/WebSettings.tsx' : 'ui/business/TrashPage.tsx'].file;
    try {
      for (const width of [1440, 390]) for (const [theme, desktop] of [['classic', 'rail'], ['minimal', 'topbar']]) {
        const page = await browser.newPage({ viewport: { width, height: 900 } });
        page.setDefaultTimeout(5000);
        const vault = Promise.withResolvers(), featureCode = Promise.withResolvers(), appearance = Promise.withResolvers(), rows = Promise.withResolvers();
        const layout = width < 768 ? 'drawer' : desktop;
        const context = `${view}, ${theme}, ${width}px`;
        const surface = page.locator(view === 'settings' ? '.web-settings' : '.ui-trash');
        try {
          let connected = true;
          await page.addInitScript(recordRefreshFrames);
          await page.addInitScript(theme => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: theme })), theme);
          await page.goto(baseURL + '/#/' + view);
          await page.route(baseURL + '/', route => route.fulfill({ contentType: 'text/html', body: html }));
          await page.route(baseURL + '/api/bridge', async route => {
            const { operation } = route.request().postDataJSON();
            const capabilities = ['getEnvironment', 'getStatus', 'getTrash', 'restoreNote', 'permanentlyDeleteNote'];
            let data;
            if (operation === 'getEnvironment') data = { platform: 'web', storage: 'local-web', capabilities };
            else if (operation === 'getStatus') {
              await vault.promise;
              data = { connected, ...(connected && { vaultId: 'refresh', vaultName: 'Refresh' }), capabilities, coverage: { complete: true, indexed: 0, pending: 0, issues: 0 } };
            } else {
              assert.equal(operation, 'getTrash');
              await rows.promise;
              data = { notes: [{ trashKey: 'example', title: 'Example', relativePath: 'Example.md', deletedAt: '2026-01-01T00:00:00Z' }], issues: [] };
            }
            await route.fulfill({ json: { ok: true, data } });
          });
          await page.route(baseURL + '/' + feature, async route => { await featureCode.promise; await route.continue(); });
          for (const file of [manifest[`ui/web/appearance/themes/${theme}.css?inline`].file, ...(layout === 'drawer' ? [] : [manifest[`ui/web/layouts/${layout}.tsx`].file])]) {
            await page.route(baseURL + '/' + file, async route => { await appearance.promise; await route.continue(); });
          }
          await page.reload({ waitUntil: 'domcontentloaded' });
          await page.locator(`.web-page-content[data-view=${view}]`).waitFor();
          assert.equal(await page.locator('.web-app').getAttribute('data-workspace-layout'), layout, context);
          assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).count(), 0, context);
          await surface.waitFor();
          const measure = () => page.evaluate(refreshGeometry, view === 'settings'
            ? ['.web-settings-title', '.web-settings-panel', '.web-settings-panel > section:first-of-type > [data-slot=card]', '.web-setting-section-heading']
            : ['.ui-trash > header', '.ui-trash h1', '.ui-trash-list', '.ui-trash-card']);
          const initial = await measure();
          const stages = [initial];
          if (view === 'settings' && width < 768) {
            const downloaded = page.waitForResponse(baseURL + '/' + feature);
            featureCode.resolve();
            await downloaded;
            assert.equal(await page.getByText('尚未连接笔记库', { exact: true }).count(), 0, context);
          }
          vault.resolve();
          if (view === 'settings' && width >= 768) {
            await page.locator('[data-slot=settings-skeleton] .web-setting-section-heading').waitFor();
            stages.push(await measure());
          }
          const requestedRows = view === 'trash' && page.waitForRequest(request => request.url().endsWith('/api/bridge') && request.postDataJSON()?.operation === 'getTrash');
          featureCode.resolve();
          if (requestedRows) await requestedRows;
          else await page.getByText('本机文件状态', { exact: true }).waitFor();
          stages.push(await measure());
          appearance.resolve();
          rows.resolve();
          await page.locator(`style[data-workspace-style="${theme}"]`).waitFor({ state: 'attached' });
          if (layout !== 'drawer') await page.getByRole('navigation', { name: layout === 'rail' ? '桌面导航' : '顶部导航', exact: true }).waitFor();
          if (view === 'trash') await page.getByRole('list', { name: '已删除笔记' }).waitFor();
          const final = await measure();
          for (const stage of stages) {
            for (const [selector, box] of Object.entries(stage)) assert.deepEqual(box, final[selector], `${context} ${selector}`);
          }
          await assertStableRefresh(page, view, layout);
          connected = false;
          await page.reload();
          await page.getByText(view === 'settings' ? '尚未连接笔记库' : '连接笔记库后查看回收站', { exact: true }).waitFor();
          const disconnected = await measure();
          const title = view === 'settings' ? '.web-settings-title' : '.ui-trash > header';
          assert.deepEqual(disconnected[title], final[title], context);
        } finally {
          for (const gate of [vault, featureCode, appearance, rows]) gate.resolve();
          await page.close();
        }
      }
    } finally { await browser.close(); }
  });
}

test('mobile refresh can open the drawer before theme styles finish loading', { timeout: 20_000 }, async () => {
  const browser = await chromium.launch();
  const gate = Promise.withResolvers();
  const desktop = Promise.withResolvers();
  try {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
    await page.addInitScript(() => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: 'minimal' })));
    const styles = manifest['ui/web/appearance/themes/minimal.css?inline'].file;
    await page.route(`${baseURL}/${styles}`, async route => { await gate.promise; await route.continue(); });
    await page.goto(`${baseURL}/#/home`, { waitUntil: 'domcontentloaded' });
    const pageFrame = page.locator('.web-app');
    await page.getByRole('button', { name: '打开导航', exact: true }).waitFor();
    assert.equal(await pageFrame.getAttribute('data-workspace-layout'), 'drawer');
    assert.equal(await pageFrame.getAttribute('data-interface-theme'), 'minimal');
    assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).count(), 0);
    await page.getByRole('button', { name: '打开导航', exact: true }).click();
    await page.getByRole('dialog').getByRole('navigation', { name: '主要导航', exact: true }).waitFor();
    gate.resolve();
    await page.locator('style[data-workspace-style="minimal"]').waitFor({ state: 'attached' });
    await page.keyboard.press('Escape');
    await page.getByRole('dialog').waitFor({ state: 'hidden' });
    const resource = baseURL + '/' + manifest['ui/web/layouts/topbar.tsx'].file;
    await page.route(resource, async route => { await desktop.promise; await route.continue(); });
    const requested = page.waitForRequest(resource);
    await page.setViewportSize({ width: 1024, height: 844 });
    await requested;
    assert.equal(await pageFrame.getAttribute('data-workspace-layout'), 'topbar');
    assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).count(), 0);
    desktop.resolve();
    await page.getByRole('navigation', { name: '顶部导航', exact: true }).waitFor();
  } finally { gate.resolve(); desktop.resolve(); await browser.close(); }
});

test('applies the stored system scheme before React loads and follows later system changes', { timeout: 20_000 }, async () => {
  const browser = await chromium.launch();
  const gate = Promise.withResolvers();
  try {
    const page = await browser.newPage({ colorScheme: 'dark' });
    await page.addInitScript(() => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ theme: 'system' })));
    await page.route(baseURL + '/' + manifest['index.html'].file, async route => { await gate.promise; await route.continue(); });
    await page.goto(baseURL + '/#/settings', { waitUntil: 'commit' });
    await page.locator('html[data-ui-theme=dark] body').waitFor({ state: 'attached' });
    assert.equal(await page.locator('#root').innerHTML(), '');
    assert.equal(await page.locator('meta[name="color-scheme"]').getAttribute('content'), 'dark');
    assert.equal(await page.locator('meta[name="theme-color"]').getAttribute('content'), '#0a0a0a');
    gate.resolve();
    await page.getByRole('heading', { name: '设置', exact: true }).waitFor();
    await page.emulateMedia({ colorScheme: 'light' });
    await page.locator('html[data-ui-theme=light]').waitFor();
    assert.equal(await page.locator('meta[name="theme-color"]').getAttribute('content'), '#ffffff');
  } finally { gate.resolve(); await browser.close(); }
});

test('recovers from a failed layout download in the production UI', { timeout: 20_000 }, async () => {
  const browser = await chromium.launch();
  const gate = Promise.withResolvers();
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
    await page.addInitScript(() => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: 'classic' })));
    const resource = manifest['ui/web/layouts/rail.tsx'].file;
    const layoutURL = `${baseURL}/${resource}`;
    await page.route(layoutURL, route => route.abort());
    await page.goto(`${baseURL}/#/settings`, { waitUntil: 'domcontentloaded' });
    const retry = page.getByRole('button', { name: '重试加载界面主题', exact: true });
    await retry.waitFor({ timeout: 5000 });
    await page.getByRole('navigation', { name: '主要导航', exact: true }).waitFor({ timeout: 5000 });
    await page.unroute(layoutURL);
    await page.route(layoutURL, async route => { await gate.promise; await route.continue(); });
    const requested = page.waitForRequest(layoutURL);
    await retry.click();
    await requested;
    assert.equal(await page.getByRole('navigation', { name: '主要导航', exact: true }).isVisible(), true);
    gate.resolve();
    await page.getByRole('navigation', { name: '桌面导航', exact: true }).waitFor({ timeout: 5000 });
    assert.equal(await page.locator('.web-app[data-workspace-layout=rail]').evaluate(element => getComputedStyle(element).display), 'grid');
    await retry.waitFor({ state: 'detached' });
  } finally { gate.resolve(); await browser.close(); }
});

async function serveLinkedNote(page, authentication = Promise.resolve(), saveNote) {
  const html = (await readFile(`${uiRoot}dist/index.html`, 'utf8')).replace('<head>', '<head><meta name="memocard-local-web" content="1">');
  const id = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
  const vaultId = '11111111-2222-4333-8444-555555555555';
  const coverage = { complete: true, indexed: 1, pending: 0, issues: 0 };
  const capabilities = ['getStatus', 'getEnvironment', 'getNote', 'getDrafts', 'listTags', 'queryNotes'];
  if (saveNote) capabilities.push('saveNote');
  const note = { id, title: 'Linked note', body: 'Opened from its source URL', tags: [], relativePath: 'Linked note.md',
    contentHash: 'fixture-hash', createdAt: '2026-12-01T00:00:00Z', updatedAt: '2026-12-01T00:00:00Z',
    sourceUrl: `memocard://note/${id}?vault=${vaultId}` };
  const replies = {
    getStatus: { connected: true, vaultId, vaultName: 'QA vault', capabilities, coverage },
    getEnvironment: { platform: 'web', storage: 'local-web', capabilities },
    getNote: note,
    getDrafts: { drafts: [] },
    queryNotes: { notes: [note], nextCursor: null, coverage },
    listTags: { tags: [] },
  };
  const operations = [];
  await page.route(baseURL + '/', route => route.fulfill({ contentType: 'text/html', body: html }));
  await page.route(baseURL + '/api/session', async route => {
    await authentication;
    await route.fulfill({ json: { ok: true } });
  });
  await page.route(baseURL + '/api/bridge', async route => {
    const { operation, params } = route.request().postDataJSON();
    operations.push(operation);
    if (operation === 'saveNote' && saveNote) return route.fulfill({ json: await saveNote(note, params) });
    assert.ok(Object.hasOwn(replies, operation), operation);
    if (operation === 'getNote') assert.equal(params.id, id);
    return route.fulfill({ json: { ok: true, data: replies[operation] } });
  });
  return { note, operations, replies, url: baseURL + '/#/connect?token=fixture-token&note=' + id };
}

test('photo info preserves the original lens and keeps wrapped summaries clear of the file rows', { timeout: 30_000 }, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    const { note, replies, url } = await serveLinkedNote(page);
    note.body = '![Photo](./photo.jpg)';
    replies.getStatus.vaultBinding = replies.getEnvironment.vaultBinding = 'test-vault';
    const iphone = 'iPhone 16 Pro back triple camera 15.66mm f/2.8';
    const other = 'An unfamiliar lens with a name that wraps onto multiple lines';
    replies.getPhotoInfo = { make: 'Apple', model: 'iPhone 16 Pro', equivalent: 120, aperture: 2.8, focalLength: 15.66,
      width: 3024, height: 4032, format: 'HEIF', live: true, byteCount: 1300000, pairedByteCount: 3900000 };
    await page.route('**/api/cover-images/body-info/photo.jpg', r => r.fulfill({ json: { width: 96, height: 128, maxWidth: 96, version: 1 } }));
    await page.route('**/api/cover-images/viewer-version/photo.jpg', r => r.fulfill({ json: 1 }));
    await page.route(/\/api\/cover-images\/body-\d+\/photo.jpg/, r => r.fulfill({
      path: fileURLToPath(new URL('../tests/fixtures/images/info.jpg', import.meta.url)), contentType: 'image/jpeg',
    }));
    await page.goto(url);
    await page.getByRole('button', { name: '查看大图 Photo' }).click();
    const viewer = page.locator('.photo-stage');
    const panel = page.locator('.photo-info');
    for (const [width, lens] of [[1280, iphone], [320, iphone], [320, other]]) {
      replies.getPhotoInfo.lens = lens;
      await page.setViewportSize({ width, height: 760 });
      await viewer.getByRole('button', { name: '照片信息' }).click();
      const summary = panel.locator('summary');
      await summary.waitFor({ timeout: 5000 });
      assert.equal(await summary.innerText(), lens === iphone ? '后置三摄 · 等效 120 mm · ƒ2.8' : other + ' — 120 mm ƒ2.8');
      assert.equal(await panel.locator('.photo-resources').innerText(), '静态照片 1.3 MB · MOV 视频 3.9 MB');
      const layout = await panel.getByText('12 MP · 3024 × 4032', { exact: true }).evaluate(row => {
        const frame = row.parentElement.querySelector('summary').getBoundingClientRect();
        return { height: frame.height, gap: row.getBoundingClientRect().top - frame.bottom };
      });
      assert.ok(layout.height >= 44 && layout.gap >= 0, JSON.stringify(layout));
      if (lens === other) assert.ok(layout.height > 44);
      assert.ok(await panel.evaluate(node => node.scrollWidth === node.clientWidth));
      await summary.click();
      await panel.getByText('实际焦距 15.66 mm').waitFor();
      if (lens === iphone) assert.ok(await panel.getByText(lens, { exact: true }).isVisible());
      await page.getByRole('button', { name: '关闭照片信息' }).click();
      await panel.waitFor({ state: 'hidden' });
    }
  } finally { await browser.close(); }
});

for (const engine of [chromium, webkit]) {
  test(`responsive local covers select a card-sized resource in ${engine.name()}`, { timeout: 90_000 }, async () => {
    const browser = await engine.launch();
    try {
      for (const [width, dpr, portrait] of [[390, 1, false], [390, 2, true], [1200, 2, false]]) {
        const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr });
        const { note } = await serveLinkedNote(page);
        note.body = '![](./assets/cover.jpg)';
        const originals = [];
        page.on('request', request => { if (request.url().endsWith('/api/assets/assets/cover.jpg')) originals.push(request.url()); });
        await page.route('**/api/cover-images/dimensions/assets/cover.jpg', route => route.fulfill({ json: portrait ? { width: 1500, height: 3000 } : { width: 3000, height: 1500 } }));
        await page.route(/\/api\/cover-images\/\d+x\d+\/assets\/cover.jpg$/, route => route.fulfill({
          path: fileURLToPath(new URL('../tests/fixtures/images/sample.livephoto/cover.jpg', import.meta.url)), contentType: 'image/jpeg',
        }));
        await page.goto(baseURL + '/#/notes');
        const image = page.locator('.ui-note-card [data-image-state=loaded] img:not([data-cover-preview])').first();
        await image.evaluate(img => Object.assign(img.parentElement.style, { width: '299px', height: '299px' }));
        const expected = dpr === 2 ? '640x640' : '320x320';
        await page.waitForFunction(size => document.querySelector('.ui-note-card img[srcset]')?.currentSrc.includes('/' + size + '/'), expected);
        const selection = await image.evaluate(img => ({
          slot: img.getBoundingClientRect().width, sizes: parseFloat(img.sizes), url: new URL(img.currentSrc).pathname,
        }));
        assert.ok(Math.abs(selection.slot - selection.sizes) <= 1);
        const edge = [320, 640, 960, 1280, 1920].find(size => size >= selection.sizes * dpr) ?? 1920;
        assert.equal(selection.url, `/api/cover-images/${edge}x${edge}/assets/cover.jpg`);
        if (width === 390 && dpr === 1) {
          await image.evaluate(img => { Object.assign(img.parentElement.style, { width: '299px', height: '149.5px' }); });
          await page.waitForFunction(() => document.querySelector('.ui-note-card img[srcset]')?.currentSrc.includes('/320x160/'));
        }
        assert.equal(originals.length, 0);
        await page.close();
      }
    } finally { await browser.close(); }
  });
}

test('body image failures keep their place, reasons and individual retry controls', { timeout: 60_000 }, async () => {
  const jpeg = await readFile(new URL('../tests/fixtures/images/info.jpg', import.meta.url));
  for (const [engine, width, interfaceTheme, colorScheme] of [
    [chromium, 1273, 'classic', 'light'], [webkit, 375, 'minimal', 'dark'], [chromium, 320, 'classic', 'dark'],
  ]) {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({ viewport: { width, height: 1200 }, colorScheme, hasTouch: width < 600 });
      page.setDefaultTimeout(6000);
      await page.addInitScript(interfaceTheme => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme, theme: 'system' })), interfaceTheme);
      const { note, operations, url } = await serveLinkedNote(page, undefined, () => assert.fail('An image retry must not write the note'));
      note.body = ['![one](./one.jpg)', '![two](./two.jpg)',
        '<figure data-image-columns="75,25"><img src="./three.jpg" alt="three"><img src="same.jpg" alt="same" data-image-caption="保留图注"></figure>',
        '![five](./five.jpg)', '![missing](missing.jpg)', '![pending](./pending.jpg)', '![broken](./broken.jpg)',
      ].join('\n\n');
      const reads = [];
      await page.route('**/api/bridge', route => {
        const { operation, params } = route.request().postDataJSON();
        if (operation !== 'resolveLink') return route.fallback();
        reads.push(params.target);
        const code = params.target === 'same.jpg' ? 'AMBIGUOUS_LINK' : 'LINK_NOT_FOUND';
        return route.fulfill({ json: { ok: false, error: { code, message: 'fixture' } } });
      });
      let recovered = false;
      await page.route('**/api/cover-images/**', route => {
        const [selector, file] = new URL(route.request().url()).pathname.split('/').slice(-2);
        reads.push(selector + '/' + file);
        if (selector === 'body-info') {
          if (file === 'pending.jpg' && !recovered) return route.fulfill({ status: 409 });
          return route.fulfill({ json: { width: 320, height: 60, maxWidth: 320 } });
        }
        return route.fulfill({ contentType: 'image/jpeg', body: file === 'broken.jpg' ? Buffer.from('invalid') : jpeg });
      });
      await page.goto(url);
      const rows = page.locator('.rich-image');
      await rows.nth(7).locator('.note-image-failure').waitFor();
      await rows.locator('.note-image-failure').nth(3).waitFor();
      await rows.locator('[data-image-state=loaded]').nth(3).waitFor();
      await page.evaluate(() => document.fonts.ready);
      assert.equal(await page.locator('html').getAttribute('data-ui-theme'), colorScheme);
      assert.equal(await rows.count(), 8);
      assert.equal(await rows.locator('.note-image-caption').textContent(), '保留图注');
      assert.deepEqual(await rows.locator('.note-image-message').allTextContents(),
        ['有多张同名图片，请使用完整路径', '未找到对应图片，请检查链接', 'iCloud 图片正在下载，完成后可重试', '图片暂时无法显示']);
      for (const index of [3, 5, 6, 7]) {
        const row = rows.nth(index);
        assert.equal(await row.getByRole('button', {name:/查看大图/}).count(), 0);
        const geometry = await row.locator('.note-image-failure').evaluate(group => {
          const bounds = group.getBoundingClientRect();
          const [label, retry] = Array.from(group.children, child => child.getBoundingClientRect());
          const tools = group.closest('.rich-image').querySelector('.rich-image-tools')?.getBoundingClientRect();
          return {
            overflow: group.scrollWidth - group.clientWidth,
            offset: Math.abs(Math.min(label.left, retry.left) + Math.max(label.right, retry.right) - bounds.left - bounds.right),
            overlap: tools && tools.bottom > retry.top && tools.left < retry.right,
            sameLine: Math.abs(label.top + label.bottom - retry.top - retry.bottom) < 2,
            height: bounds.height, width: bounds.width,
          };
        });
        assert.ok(geometry.overflow <= 1 && geometry.offset < 2 && !geometry.overlap, JSON.stringify(geometry));
        if (width > 600 && index !== 3) assert.ok(geometry.sameLine);
        if (index === 5) assert.ok(geometry.height <= 90, 'A broken image with no dimensions should not reserve extra space');
        if (index === 7) assert.ok(geometry.height >= geometry.width * 60 / 320 - 1);
      }
      const pending = rows.nth(6);
      await pending.locator('.note-image-message').click();
      assert.equal(await page.locator('.photo-stage').count(), 0);
      const before = reads.length;
      const retry = pending.getByRole('button', { name: '重试读取图片 pending' });
      await retry.click();
      await retry.waitFor();
      recovered = true;
      await retry.click();
      await pending.locator('[data-image-state=loaded]').waitFor();
      assert.equal(await pending.locator('[data-image-error], .note-image-failure').count(), 0);
      assert.deepEqual(reads.slice(before), ['body-info/pending.jpg', 'body-info/pending.jpg', 'body-320/pending.jpg']);
      assert.equal(await rows.locator('.note-image-failure').count(), 3);
      assert.ok(!operations.includes('saveNote'));
      await pending.getByRole('button', { name: '查看大图 pending' }).click();
      await page.locator('.photo-stage').waitFor();
    } finally { await browser.close(); }
  }
});

test('local body images reserve the full composition, select each column independently and wait for far images', async () => {
  const browser = await chromium.launch();
  const hold = Promise.withResolvers();
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 1000 }, deviceScaleFactor: 2 });
    const { note, url } = await serveLinkedNote(page);
    note.body = ['![single](./single.png)', '<figure data-image-columns="30,70"><img src="./left.png" alt="left"><img src="./right.png" alt="right"></figure>',
      ...Array.from({ length: 50 }, (_, i) => 'Paragraph ' + i), '![far](./far.png)'].join('\n\n');
    const requests = [];
    page.on('request', req => requests.push(new URL(req.url()).pathname));
    await page.addInitScript(() => document.addEventListener('DOMContentLoaded', () => {
      const style = document.createElement('style');
      style.textContent = '.ui-note-markdown:not([data-compact]){width:616px;max-width:100%}';
      document.head.append(style);
    }));
    const pixel = await page.evaluate(() => {
      const c = document.createElement('canvas'); c.width = 4; c.height = 3;
      return c.toDataURL().split(',')[1];
    });
    await page.route('**/api/cover-images/body-info/*', r => r.fulfill({ json: { width: 2400, height: 1800, maxWidth: 1920 } }));
    await page.route(/\/api\/cover-images\/body-\d+\//, async r => {
      if (r.request().url().endsWith('/single.png')) await hold.promise;
      await r.fulfill({ contentType: 'image/png', body: Buffer.from(pixel, 'base64') });
    });
    await page.goto(url);
    const body = page.locator('.ui-note-markdown:not([data-compact])').filter({ has: page.locator('img[alt=single]') }).last();
    const single = body.locator('img[alt=single][srcset]');
    const reserved = await single.boundingBox();
    assert.equal(reserved.width, 600);
    assert.equal(reserved.height, 450);
    hold.resolve();
    await body.locator('[data-image-state=loaded] img[alt=single]').waitFor();
    assert.deepEqual(await single.boundingBox(), reserved);
    for (const [alt, width] of [['single', 1280], ['left', 640], ['right', 960]]) {
      const image = body.locator('img[alt=' + alt + ']');
      assert.ok((await image.evaluate(img => img.currentSrc)).includes('/body-' + width + '/'));
    }
    assert.ok(!requests.some(path => path.includes('body-') && path.endsWith('/far.png')));
    await body.locator('img[alt=far]').scrollIntoViewIfNeeded();
    await body.locator('[data-image-state=loaded] img[alt=far]').waitFor();
    assert.ok(!requests.some(path => path.startsWith('/api/assets/')));
  } finally { hold.resolve(); await browser.close(); }
});

for (const engine of [chromium, webkit]) {
  test(`viewer keeps the body photo through zoom, failed upgrades and close in ${engine.name()}`, { timeout: 45_000 }, async () => {
    const browser = await engine.launch();
    const hold = Promise.withResolvers();
    try {
      const page = await browser.newPage({viewport: {width: 1280, height: 1000}, deviceScaleFactor: 2});
      const {note, url} = await serveLinkedNote(page);
      note.body = '![Photo](./photo.jpg)';
      await page.route('**/api/cover-images/body-info/photo.jpg', r => r.fulfill({json:{width:4200,height:2800,maxWidth:1920,version:1}}));
      await page.route('**/api/cover-images/viewer-version/photo.jpg', r => r.fulfill({json:1}));
      const files = await page.evaluate(() => [1920, 4200].map(width => {
        const canvas = document.createElement('canvas');
        canvas.width = width; canvas.height = width * 2 / 3;
        return canvas.toDataURL('image/jpeg').split(',')[1];
      }));
      await page.route(/\/api\/cover-images\/body-\d+\/photo.jpg/, r => r.fulfill({contentType:'image/jpeg',body:Buffer.from(files[0], 'base64')}));
      let attempts = 0;
      await page.route('**/api/cover-images/viewer-original/photo.jpg*', async r => {
        attempts++;
        if (attempts === 1) return r.fulfill({status:404});
        if (attempts === 2) await hold.promise;
        await r.fulfill({contentType:'image/jpeg',body:Buffer.from(files[1], 'base64')});
      });
      await page.goto(url);
      const body = page.locator('.rich-image [data-image-state=loaded] img');
      const initial = await body.evaluate(i => i.currentSrc);
      const open = page.getByRole('button',{name:'查看大图 Photo'});
      const photo = page.getByRole('dialog').locator('img');
      await open.click();
      assert.equal(await photo.evaluate(i => i.currentSrc),initial);
      await page.waitForTimeout(200);
      assert.equal(attempts,0);
      const zoom = page.getByRole('button',{name:'放大图片'});
      await zoom.click();
      const retry = page.getByRole('button',{name:'重试高清图'});
      await retry.waitFor();
      assert.equal(await photo.evaluate(i=>i.currentSrc),initial);
      await retry.click();
      await page.waitForRequest('**/api/cover-images/viewer-original/photo.jpg*');
      await page.keyboard.press('Escape');
      await photo.waitFor({state:'detached'});
      hold.resolve();
      assert.equal(await body.evaluate(i=>i.currentSrc),initial);
      await open.click();
      await zoom.click();
      await zoom.click();
      await page.waitForFunction(()=>document.querySelector('[role=dialog] img')?.naturalWidth===4200);
      assert.ok(attempts >= 2 && attempts <= 3, 'A completed response can be reused on reopen');
      await page.getByRole('button',{name:'重置图片缩放'}).click();
      assert.equal(await photo.evaluate(i=>i.naturalWidth),4200);
      await page.keyboard.press('Escape');
      assert.equal(await body.evaluate(i=>i.currentSrc),initial);
    } finally { hold.resolve(); await browser.close(); }
  });
}

test('large JPEG folder previews use scaled decoding for cards, body and zoom on desktop and H5', { timeout: 60_000 }, async () => {
  const browser = await chromium.launch();
  const fixture = await readFile(new URL('../tests/fixtures/images/large-baseline.jpg', import.meta.url));
  try {
    for (const width of [1280, 390]) {
      const page = await browser.newPage({ viewport: { width, height: 950 }, deviceScaleFactor: 2 });
      page.setDefaultTimeout(9000);
      await page.addInitScript(() => {
        window.showDirectoryPicker = () => navigator.storage.getDirectory();
        window.largeFrames = [];
        const decode = ImageDecoder.prototype.decode;
        ImageDecoder.prototype.decode = async function (...args) {
          const frame = await decode.apply(this, args);
          window.largeFrames.push([frame.image.codedWidth, frame.image.codedHeight]);
          return frame;
        };
      });
      await page.goto(baseURL);
      await page.evaluate(async base64 => {
        const root = await navigator.storage.getDirectory();
        const jpeg = Uint8Array.from(atob(base64), c => c.charCodeAt(0));
        // Add a 90° EXIF orientation to a 102 MP JPEG. Padding exercises the large-file read limit.
        const orientation = Uint8Array.of(255,225,0,34,69,120,105,102,0,0,73,73,42,0,8,0,0,0,1,0,18,1,3,0,1,0,0,0,6,0,0,0,0,0,0,0);
        const file = new Blob([jpeg.slice(0, 2), orientation, jpeg.slice(2), new Uint8Array(21 * 1024 * 1024)]);
        for (const [name, data] of [['Large.jpg', file], ['Large.md', '![Large](./Large.jpg)']]) {
          const stream = await (await root.getFileHandle(name, {create: true})).createWritable();
          await stream.write(data);
          await stream.close();
        }
      }, fixture.toString('base64'));
      await page.getByRole('button', {name:'打开已有笔记库', exact:true}).click();
      await page.locator('.ui-note-card [data-image-state=loaded] img:not([data-cover-preview])').first().waitFor();
      await page.getByRole('button', {name:'打开 Large', exact:true}).click();
      const body = page.locator('.rich-image [data-image-state=loaded] img');
      const photo = await body.evaluate(img => {
        const ctx = document.createElement('canvas').getContext('2d');
        ctx.drawImage(img, 0, 0, 100, 100);
        return { ratio: img.naturalWidth / img.naturalHeight, left: [...ctx.getImageData(5, 50, 1, 1).data] };
      });
      assert.ok(Math.abs(photo.ratio - 4 / 3) < 0.01 && photo.left[2] > 190, JSON.stringify(photo));
      await body.click();
      const zoom = page.getByRole('button', {name:'放大图片'});
      for (let n = 0; n < 5; n++) await zoom.click();
      await page.waitForFunction(() => document.querySelector('[role=dialog] img')?.naturalWidth === 2560);
      const frames = await page.evaluate(() => window.largeFrames);
      assert.ok(frames.length >= 3 && frames.every(([w, h]) => w * h <= 8_000_000), JSON.stringify(frames));
      await page.keyboard.press('Escape');
      await page.reload();
      await body.waitFor();
      assert.equal(await page.evaluate(() => window.largeFrames.length), 0);
      await page.close();
    }
  } finally { await browser.close(); }
});

test('local preview-only photos never request the unsafe original or retry a confirmed limit', async () => {
  const browser = await webkit.launch();
  try {
    const page = await browser.newPage({viewport: {width: 390, height: 844}});
    const { note, url } = await serveLinkedNote(page);
    note.body = '![Photo](./photo.jpg)\n\n![Limit](./limit.png)';
    const reads = [];
    await page.route('**/api/cover-images/**', route => {
      const [selector, file] = new URL(route.request().url()).pathname.split('/').slice(-2);
      reads.push(selector);
      if (selector === 'body-info') return route.fulfill({ json: file === 'limit.png'
        ? {width:9000,height:5000,maxWidth:0,overBudget:1}
        : {width:8736,height:11648,maxWidth:1920,previewOnly:1,version:1} });
      if (selector === 'viewer-version') return route.fulfill({json:1});
      return route.fulfill({path:fileURLToPath(new URL('../tests/fixtures/images/info.jpg', import.meta.url)), contentType:'image/jpeg'});
    });
    await page.goto(url);
    await page.getByText('当前设备暂时无法预览此图片').waitFor();
    assert.equal(await page.getByRole('button', {name:/重试/}).count(), 0);
    await page.getByRole('button',{name:'查看大图 Photo'}).click();
    const zoom = page.getByRole('button',{name:'放大图片'});
    for (let n = 0; n < 6; n++) await zoom.click();
    await page.waitForTimeout(350);
    assert.ok(reads.includes('body-1920') && !reads.includes('viewer-original'), JSON.stringify(reads));
    assert.equal(await page.getByText('重试高清图').count(), 0);
  } finally { await browser.close(); }
});

test('responsive folder covers and proportional body images reuse separate thumbnails', { timeout: 90_000 }, async () => {
  const browser = await chromium.launch();
  try {
    for (const [dpr, portrait] of [[1, false], [2, false], [2, true]]) {
      const context = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: dpr });
      let page = await context.newPage();
      await context.addInitScript(() => {
        window.showDirectoryPicker = () => navigator.storage.getDirectory();
        window.coverReads = 0;
        window.coverDecodes = 0;
        const decode = window.createImageBitmap;
        window.createImageBitmap = (...args) => { window.coverDecodes++; return decode(...args); };
        // Exercise two different originals with exactly the same metadata.
        Object.defineProperty(File.prototype, 'lastModified', { get: () => 1700000000000 });
        const read = File.prototype.arrayBuffer;
        File.prototype.arrayBuffer = function () {
          if (this.name === 'Cover.jpg') window.coverReads++;
          return read.call(this);
        };
      });
      await page.goto(baseURL);
      await page.addStyleTag({ content: '.ui-note-card-cover { width: 299px; height: 299px; }' });
      await page.evaluate(async portrait => {
        const root = await navigator.storage.getDirectory();
        const canvas = document.createElement('canvas');
        canvas.width = portrait ? 1500 : 3000;
        canvas.height = portrait ? 3000 : 1500;
        const ctx = canvas.getContext('2d');
        ctx.fillStyle = 'red';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = 'lime';
        ctx.fillRect((canvas.width - 1500) / 2, (canvas.height - 1500) / 2, 1500, 1500);
        const jpg = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg'));
        for (const [name, data] of [['Cover.jpg', jpg], ['Responsive.md', '![](./Cover.jpg)']]) {
          const file = await (await root.getFileHandle(name, { create: true })).createWritable();
          await file.write(data);
          await file.close();
        }
      }, portrait);
      await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
      const loadedCover = () => page.locator('.ui-note-card [data-image-state=loaded] img:not([data-cover-preview])').first();
      let image = loadedCover();
      const first = await image.evaluate(img => {
        const canvas = document.createElement('canvas');
        const ctx = canvas.getContext('2d');
        ctx.drawImage(img, 0, 0);
        return { slot: img.getBoundingClientRect().width, pixels: img.naturalWidth, height: img.naturalHeight,
          corner: [...ctx.getImageData(4, 4, 1, 1).data], reads: window.coverReads };
      });
      assert.equal(first.slot, 299);
      assert.equal(first.height, first.pixels);
      assert.ok(first.corner[1] > 225 && first.corner[0] < 25, 'The red margins should be outside the crop');
      assert.equal(first.pixels, [320, 640, 960, 1280, 1920].find(edge => edge >= first.slot * dpr));
      assert.equal(first.reads, 1);
      await page.evaluate(() => { location.hash = '/settings'; });
      await image.waitFor({ state: 'detached' });
      await page.evaluate(() => { location.hash = '/notes'; });
      assert.equal(await image.evaluate(img => img.naturalWidth), first.pixels);
      assert.equal(await page.evaluate(() => window.coverReads), first.reads);
      const direct = img => !img.previousElementSibling.hasAttribute('src') && getComputedStyle(img).transitionDuration === '0s';
      assert.ok(await image.evaluate(direct), 'A memory hit renders without a preview or fade');
      // A new document loses all JS state and restores the folder with a new binding.
      if (portrait) {
        await page.close();
        page = await context.newPage();
        await page.goto(baseURL + '/#/notes');
        image = loadedCover();
      } else {
        await page.reload();
      }
      await page.addStyleTag({ content: '.ui-note-card-cover { width: 299px; height: 299px; }' });
      assert.equal(await image.evaluate(img => img.naturalWidth), first.pixels);
      assert.equal(await page.evaluate(() => window.coverDecodes), 0);
      assert.ok(await image.evaluate(direct), 'A verified IndexedDB hit renders without a preview or fade');
      if (dpr === 1) {
        await image.evaluate(img => { Object.assign(img.parentElement.style, { width: '299px', height: '149.5px' }); });
        await page.waitForFunction(() => document.querySelector('.ui-note-card img:not([data-cover-preview])')?.naturalHeight === 160);
      }
      await page.getByRole('button', { name: '打开 Responsive', exact: true }).click();
      const body = page.locator('.rich-image [data-image-state=loaded] img');
      const geometry = await body.evaluate(img => {
        const ctx = document.createElement('canvas').getContext('2d');
        ctx.drawImage(img, 0, 0, 100, 100);
        return { width: img.naturalWidth, height: img.naturalHeight, slot: img.getBoundingClientRect().width,
          corner: [...ctx.getImageData(2, 2, 1, 1).data] };
      });
      assert.equal(geometry.width, [320, 640, 960, 1280, 1920].find(w => w >= geometry.slot * dpr));
      assert.equal(geometry.height, geometry.width * (portrait ? 2 : 0.5));
      assert.ok(geometry.corner[0] > 225 && geometry.corner[1] < 25, 'Body keeps the margins of the full composition');
      await page.reload();
      assert.equal(await body.evaluate(img => img.naturalWidth), geometry.width);
      assert.equal(await page.evaluate(() => window.coverDecodes), 0, 'Disk hit must skip regeneration');
      const beforeViewer = await page.evaluate(() => [window.coverReads, window.coverDecodes]);
      const borrowed = await body.evaluate(img => img.currentSrc);
      await page.getByRole('button', {name:'查看大图',exact:true}).click();
      const dialogPhoto = page.getByRole('dialog').locator('img');
      assert.equal(await dialogPhoto.evaluate(img => img.currentSrc), borrowed);
      await page.waitForTimeout(225);
      assert.deepEqual(await page.evaluate(() => [window.coverReads, window.coverDecodes]), beforeViewer);
      await page.keyboard.press('Escape');
      await dialogPhoto.waitFor({state:'detached'});
      await body.evaluate(img => img.decode());
      if (dpr === 2 && portrait) {
        await page.evaluate(async () => {
          const root = await navigator.storage.getDirectory();
          const handle = await root.getFileHandle('Cover.jpg');
          const size = (await handle.getFile()).size;
          const canvas = document.createElement('canvas');
          canvas.width = canvas.height = 800;
          const ctx = canvas.getContext('2d');
          ctx.fillStyle = 'blue';
          ctx.fillRect(0, 0, canvas.width, canvas.height);
          const jpg = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg'));
          const writer = await handle.createWritable();
          await writer.write(new Blob([jpg, new Uint8Array(size - jpg.size)]));
          await writer.close();
          location.hash = '/notes';
        });
        await page.reload();
        await page.addStyleTag({ content: '.ui-note-card-cover { width: 299px; height: 299px; }' });
        const pixel = await image.evaluate(img => {
          const ctx = document.createElement('canvas').getContext('2d');
          ctx.drawImage(img, 0, 0);
          return [...ctx.getImageData(4, 4, 1, 1).data];
        });
        assert.ok(pixel[2] > 225 && pixel[1] < 25, 'Replaced attachment must use the new blue crop');
        assert.ok(await page.evaluate(() => window.coverDecodes > 0));
      }
      await context.close();
    }
  } finally { await browser.close(); }
});

test('folder viewer shares upgrades, releases late results and drops a replaced attachment', {timeout: 45_000}, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({viewport:{width:1280,height:1000}});
    await page.addInitScript(() => {
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
      window.zoomEncodes = [];
      const encode = HTMLCanvasElement.prototype.toBlob;
      HTMLCanvasElement.prototype.toBlob = function(callback, ...args) {
        if (window.holdZoom && this.width >= 960) {
          window.zoomEncodes.push(this.width);
          return encode.call(this, blob => { window.finishZoom = () => callback(blob); }, ...args);
        }
        return encode.call(this, callback, ...args);
      };
      const css = document.createElement('style');
      css.textContent = '.rich-image .ui-note-image {max-width:250px!important}';
      document.addEventListener('DOMContentLoaded', () => document.head.append(css));
    });
    await page.goto(baseURL + '/#/notes');
    await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory(), canvas = document.createElement('canvas');
      canvas.width = 3600; canvas.height = 2400;
      const ctx = canvas.getContext('2d');
      const photo = await root.getFileHandle('Photo.jpg',{create:true});
      async function writePhoto(color) {
        ctx.fillStyle=color; ctx.fillRect(0,0,canvas.width,canvas.height);
        const w=await photo.createWritable(); await w.write(await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg'))); await w.close();
      }
      await writePhoto('green'); window.replaceZoomPhoto=()=>writePhoto('blue');
      const w=await(await root.getFileHandle('Zoom.md',{create:true})).createWritable();
      await w.write('![Photo](./Photo.jpg)'); await w.close();
    });
    await page.getByRole('button',{name:'打开已有笔记库',exact:true}).click();
    await page.getByRole('button',{name:'打开 Zoom',exact:true}).click();
    const body=page.locator('.rich-image [data-image-state=loaded] img');
    const seed=await body.evaluate(img=>{window.holdZoom=true;return img.currentSrc});
    const open=page.getByRole('button',{name:'查看大图 Photo'}), popup=page.locator('[role=dialog] .note-zoom-image');
    await open.click();
    assert.equal(await popup.evaluate(img=>img.src),seed);
    await page.waitForFunction(()=>!!window.finishZoom);
    await page.keyboard.press('Escape'); await popup.waitFor({state:'detached'});
    await page.evaluate(()=>{window.holdZoom=false;window.finishZoom()});
    await body.evaluate(img=>img.decode());
    await open.click();
    await page.waitForFunction(()=>document.querySelector('[role=dialog] .note-zoom-image')?.naturalWidth===960);
    assert.equal(await page.evaluate(()=>window.zoomEncodes.length),1);
    const z=page.getByRole('button',{name:'放大图片'});
    await z.evaluate(btn=>{btn.click();btn.click()});
    await page.waitForFunction(()=>document.querySelector('[role=dialog] .note-zoom-image')?.naturalWidth>960);
    await page.evaluate(()=>window.replaceZoomPhoto());
    await page.getByRole('button', { name: '照片信息' }).click();
    const info = page.getByRole('dialog', { name: '照片信息' }).locator('.photo-info');
    await info.locator('[role=status]').filter({ hasText: '图片或笔记库授权已变更' }).waitFor({timeout: 4000});
    assert.equal(await info.locator('.photo-info-heading').count(), 0);
    await page.keyboard.press('Escape');
    await info.waitFor({state: 'hidden'});
    await page.evaluate(()=>window.dispatchEvent(new Event('focus')));
    await page.getByRole('alert').filter({hasText:'图片或笔记库授权已变更'}).waitFor();
    assert.equal(await popup.count(),0);
    await page.keyboard.press('Escape');
  } finally {await browser.close();}
});

test('two visible folder cards sharing a RAW reuse its verification, RAW decode and crop', async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 1000 } });
    await page.addInitScript(() => {
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
      window.counts = { reads: 0, raw: 0, crops: 0 };
      const read = File.prototype.arrayBuffer;
      File.prototype.arrayBuffer = function () {
        if (this.name === 'Shared.dng') window.counts.reads++;
        return read.call(this);
      };
      const send = Worker.prototype.postMessage;
      Worker.prototype.postMessage = function (...args) {
        if (args[0]?.file?.name === 'Shared.dng') window.counts.raw++;
        return send.apply(this, args);
      };
      const decode = window.createImageBitmap;
      window.createImageBitmap = (...args) => { window.counts.crops++; return decode(...args); };
    });
    await page.goto(baseURL + '/#/notes');
    const raw = await readFile(new URL('../tests/fixtures/images/gradient.dng', import.meta.url));
    await page.evaluate(async bytes => {
      const root = await navigator.storage.getDirectory();
      for (const [name, body] of [['Shared.dng', new Uint8Array(bytes)], ['One.md', '![](./Shared.dng)'], ['Two.md', '![](./Shared.dng)']]) {
        const writer = await (await root.getFileHandle(name, { create: true })).createWritable();
        await writer.write(body);
        await writer.close();
      }
    }, Array.from(raw));
    await page.getByRole('button', { name: '打开已有笔记库', exact: true }).click();
    await page.waitForFunction(() => document.querySelectorAll('.ui-note-card-cover[data-image-state="loaded"]').length === 2);
    assert.deepEqual(await page.evaluate(() => window.counts), { reads: 1, raw: 1, crops: 1 });
  } finally { await browser.close(); }
});

test('an over-budget folder cover skips pixel decoding and can retry after the file changes', async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.addInitScript(() => {
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
      window.decodeCount = 0;
      const decode = window.createImageBitmap;
      window.createImageBitmap = (...args) => { window.decodeCount++; return decode(...args); };
    });
    await page.goto(baseURL + '/#/notes');
    const large = await readFile(new URL('../tests/fixtures/images/large-monochrome.png', import.meta.url));
    await page.evaluate(async bytes => {
      const root = await navigator.storage.getDirectory();
      const canvas = document.createElement('canvas');
      const normal = await new Promise(resolve => canvas.toBlob(resolve));
      const handle = await root.getFileHandle('Large.png', {create:true});
      const write = async data => { const w = await handle.createWritable(); await w.write(data); await w.close(); };
      await write(new Uint8Array(bytes));
      window.replaceLarge = () => write(normal);
      const note = await (await root.getFileHandle('Large.md', {create:true})).createWritable();
      await note.write('![](./Large.png)'); await note.close();
    }, Array.from(large));
    await page.getByRole('button', {name:'打开已有笔记库', exact:true}).click();
    const retry = page.getByRole('button', {name:'重试加载封面'});
    await retry.waitFor();
    assert.equal(await page.evaluate(() => window.decodeCount), 0);
    assert.equal(await page.locator('.ui-note-card-cover img[src]').count(), 0);
    await page.evaluate(() => window.replaceLarge());
    await retry.click();
    await page.locator('.ui-note-card-cover[data-image-state="loaded"]').waitFor();
    assert.equal(await page.evaluate(() => window.decodeCount), 1);
  } finally { await browser.close(); }
});

for (const engine of [chromium, webkit]) {
  test(`opening an image note from the list leaves its blocks unselected in ${engine.name()}`, {timeout: 30_000}, async () => {
    const browser = await engine.launch();
    try {
      const image = '![](./assets/cover.jpg)';
      for (const [width, body] of [[1466, image], [1466, '#ai\n\n' + image], [390, '#ai\n\n' + image]]) {
        const page = await browser.newPage({viewport: {width, height: 950}});
        const {note, operations} = await serveLinkedNote(page, undefined, () => assert.fail('Opening a note must not save it'));
        note.body = body;
        await page.route('**/api/cover-images/body-info/assets/cover.jpg', route => route.fulfill({json:{width:320,height:180,maxWidth:320}}));
        await page.route('**/api/cover-images/body-320/assets/cover.jpg', route => route.fulfill({
          path: fileURLToPath(new URL('../tests/fixtures/images/sample.livephoto/cover.jpg', import.meta.url)),
          contentType: 'image/jpeg',
        }));
        await page.goto(baseURL + '/#/notes');
        await page.getByRole('button', {name: '打开 ' + note.title, exact: true}).click();
        const photo = page.locator('.rich-image img[src]');
        await photo.evaluate(img => img.decode());
        const editor = page.getByRole('textbox', {name:'笔记内容'});
        assert.equal(await editor.locator('.ProseMirror-selectednode').count(), 0, `Unexpected block selection at ${width}px in ${body}`);
        assert.equal(await page.locator('.rich-block-highlights path').count(), 0);
        if (body === image) {
          const gap = editor.locator('.ProseMirror-gapcursor');
          assert.equal(await gap.evaluate(el => getComputedStyle(el).display), 'none', 'Opening a photo should not show an insertion caret');
          await page.getByRole('textbox', {name:'页面标题'}).press('Enter');
          assert.equal(await gap.evaluate(el => getComputedStyle(el).display), 'block', 'Entering the body should reveal the insertion caret');
        }
        if (width === 1466) {
          await photo.hover();
          await page.getByRole('button', {name:'内容块操作'}).click();
          await editor.locator('.ProseMirror-selectednode .rich-image').waitFor();
          await page.locator('.rich-block-highlights path').waitFor();
        }
        assert.ok(!operations.includes('saveNote'));
        await page.close();
      }
    } finally { await browser.close(); }
  });

  test(`editing the title keeps the decoded Live Photo in place in ${engine.name()}`, {timeout: 30_000}, async () => {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage();
      const {note, url} = await serveLinkedNote(page, undefined, (saved, params) => {
        Object.assign(saved, {title: params.title, body: params.body, contentHash: 'updated-hash'});
        return {ok: true, data: saved};
      });
      note.body = '![](./assets/sample.livephoto/cover.jpg)';
      await page.route('**/api/cover-images/body-info/assets/sample.livephoto/cover.jpg', route => route.fulfill({json:{width:320,height:180,maxWidth:320}}));
      await page.route('**/api/cover-images/body-320/assets/sample.livephoto/cover.jpg', route => route.fulfill({
        path: fileURLToPath(new URL('../tests/fixtures/images/sample.livephoto/cover.jpg', import.meta.url)),
        contentType: 'image/jpeg',
      }));
      await page.goto(url);
      const image = page.locator('.rich-image img[src]');
      await image.evaluate(img => img.decode());
      const cover = await image.elementHandle();
      const title = page.getByRole('textbox', {name: '页面标题'});
      const original = await title.inputValue();
      await title.focus();
      await title.evaluate(el => el.setSelectionRange(el.value.length, el.value.length));
      const coverTop = await image.evaluate(img => img.getBoundingClientRect().top);
      await Promise.all([
        page.waitForResponse(response => response.url().endsWith('/api/bridge') && response.request().postDataJSON()?.operation === 'saveNote'),
        title.pressSequentially('abc'),
      ]);
      assert.equal(await title.inputValue(), original + 'abc');
      assert.equal(note.title, original + 'abc');
      assert.equal(note.body, '![](./assets/sample.livephoto/cover.jpg)');
      assert.ok(await image.evaluate((img, previous) => img === previous && img.naturalWidth > 0, cover), 'typing must retain the decoded image');
      assert.ok(Math.abs(await image.evaluate(img => img.getBoundingClientRect().top) - coverTop) < 1);
      await title.press('Control+z');
      assert.equal(await title.inputValue(), original);
      await title.press('Control+Shift+z');
      assert.equal(await title.inputValue(), original + 'abc');
      assert.ok(await title.evaluate(el => el === document.activeElement));
      assert.ok(await image.evaluate((img, previous) => img === previous && img.naturalWidth > 0, cover));
    } finally { await browser.close(); }
  });

  test(`quick capture tag picker stays transparent at the end of its exit in ${engine.name()}`, {timeout: 15_000}, async () => {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({viewport: {width: 1200, height: 800}, reducedMotion: 'no-preference'});
      page.setDefaultTimeout(5000);
      await serveLinkedNote(page, undefined, () => assert.fail('Unexpected note write'));
      await page.goto(baseURL + '/#/home');
      const trigger = page.getByRole('button', {name: '选择标签', exact: true});
      const picker = page.getByRole('dialog', {name: '选择标签', exact: true});
      await trigger.click();
      await picker.evaluate(async element => {
        await Promise.all(element.getAnimations().map(animation => animation.finished));
        element.addEventListener('animationend', event => {
          if (event.target === element && element.hasAttribute('data-closed')) {
            window.tagPickerExitOpacity = Number(getComputedStyle(element).opacity);
          }
        });
      });
      await page.keyboard.press('Escape');
      await page.waitForFunction(() => window.tagPickerExitOpacity !== undefined);
      assert.equal(await page.evaluate(() => window.tagPickerExitOpacity), 0);
      await picker.waitFor({state: 'detached'});
    } finally { await browser.close(); }
  });

  test(`preserves page history for native back and forward in ${engine.name()}`, {timeout: 30_000}, async () => {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({viewport: {width: 1200, height: 800}});
      page.setDefaultTimeout(5000);
      let failSave = true;
      let pauseSave;
      const { note } = await serveLinkedNote(page, undefined, async (current, params) => {
        if (pauseSave) await pauseSave.promise;
        if (failSave) return {ok: false, error: {code: 'WRITE_ERROR', message: '测试写入失败'}};
        Object.assign(current, {body: params.body, contentHash: 'saved-hash'});
        return {ok: true, data: current};
      });
      await page.addInitScript(() => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({interfaceTheme: 'minimal'})));
      await page.goto(baseURL + '/#/home');
      const navigation = page.getByRole('navigation', {name: '顶部导航'});
      const noteRow = page.getByRole('button', {name: '打开 ' + note.title, exact: true});
      const editor = page.getByRole('textbox', {name: '笔记内容'});
      async function replaceBody(text) {
        await editor.press('ControlOrMeta+a');
        await page.keyboard.insertText(text);
        assert.equal(await editor.innerText(), text);
      }
      await navigation.getByRole('button', {name: '笔记', exact: true}).click();
      await noteRow.waitFor();
      await navigation.getByRole('button', {name: '标签', exact: true}).click();
      await page.getByRole('heading', {name: '标签', exact: true}).waitFor();
      await page.goBack();
      await page.getByRole('heading', {name: '所有笔记', exact: true}).waitFor();
      assert.equal(new URL(page.url()).hash, '#/notes');
      await page.goBack();
      await page.locator('.web-page-content[data-view=home]').waitFor();
      await page.goForward();
      await noteRow.click();
      await editor.waitFor();
      const updated = 'Edited before swiping back';
      const detailURL = page.url();
      pauseSave = Promise.withResolvers();
      const failedWrite = page.waitForRequest(request => request.url().endsWith('/api/bridge') && request.postDataJSON()?.operation === 'saveNote');
      await replaceBody(updated);
      try {
        await page.goBack();
        await failedWrite;
        await page.goBack();
      } finally { pauseSave.resolve(); }
      await page.waitForURL(detailURL);
      assert.equal(await editor.innerText(), updated);
      failSave = false;
      await page.goBack();
      await page.getByRole('heading', {name: '所有笔记', exact: true}).waitFor();
      assert.equal(note.body, updated);
      await page.goForward();
      await editor.waitFor();
      assert.equal(await editor.innerText(), updated);
      assert.equal(new URL(page.url()).hash, '#/notes/' + note.id);
      assert.deepEqual(await page.locator('.web-app-scroll').evaluate(el => {
        const style = getComputedStyle(el);
        return [style.overscrollBehaviorX, style.overscrollBehaviorY];
      }), ['auto', 'contain']);
      await returnToNotes(page);
      await page.goForward();
      await editor.waitFor();
      assert.equal(await editor.innerText(), updated);
      pauseSave = Promise.withResolvers();
      const saving = page.waitForRequest(request => request.url().endsWith('/api/bridge') && request.postDataJSON()?.operation === 'saveNote');
      await replaceBody('Two quick swipes');
      try {
        await page.goBack();
        await saving;
        await page.goBack();
      } finally { pauseSave.resolve(); }
      await page.locator('.web-page-content[data-view=home]').waitFor();
      assert.equal(note.body, 'Two quick swipes');
    } finally { await browser.close(); }
  });

  test(`retries note appearance in place and restores keyboard navigation in ${engine.name()}`, {timeout: 30_000}, async () => {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({viewport: {width: 1440, height: 900}});
      const fixture = await serveLinkedNote(page);
      const url = baseURL + '/' + manifest['ui/web/NoteAppearanceMenu.tsx'].file;
      const retries = [];
      await page.route(request => request.origin + request.pathname === url, route => {
        const attempt = new URL(route.request().url()).searchParams.get('module-retry');
        if (attempt) retries.push(attempt);
        return attempt === '2' ? route.continue() : route.fulfill({status: 503, headers: {'cache-control': 'no-store'}, body: ''});
      });
      await page.goto(fixture.url);
      await page.getByRole('textbox', {name: '笔记内容'}).waitFor();
      await page.getByRole('button', {name: '页面操作'}).press('ArrowDown');
      const retry = page.getByRole('menuitem', {name: '重试加载笔记外观'});
      await retry.waitFor();
      const firstRetry = page.waitForResponse(url + '?module-retry=1');
      await retry.press('Enter');
      assert.equal((await firstRetry).status(), 503);
      await retry.waitFor();
      await retry.press('Enter');
      await page.getByRole('menuitem', {name: '外观和布局'}).waitFor();
      await page.keyboard.press('Home');
      await page.waitForFunction(() => document.activeElement?.textContent === '外观和布局');
      await page.keyboard.press('ArrowRight');
      const first = page.getByRole('menu', {name: '外观和布局'}).getByRole('menuitemradio').first();
      await first.waitFor();
      assert.deepEqual(retries, ['1', '2']);
      assert.equal(new URL(page.url()).hash, '#/notes/' + fixture.note.id);
      assert.equal(await first.evaluate(item => item === document.activeElement), true);
    } finally { await browser.close(); }
  });
}

test('a local Web note link removes its credential and opens the note after authentication', { timeout: 20_000 }, async () => {
  const browser = await chromium.launch();
  const authentication = Promise.withResolvers();
  try {
    const page = await browser.newPage();
    const { note, operations, url } = await serveLinkedNote(page, authentication.promise);
    const session = page.waitForRequest(baseURL + '/api/session');
    await page.goto(url, { waitUntil: 'domcontentloaded' });
    assert.deepEqual((await session).postDataJSON(), { token: 'fixture-token' });
    assert.equal(new URL(page.url()).hash, '#/home');
    assert.deepEqual(operations, []);
    authentication.resolve();
    const editor = page.getByRole('textbox', { name: '笔记内容', exact: true });
    await editor.waitFor();
    assert.equal(await editor.textContent(), note.body);
    assert.equal(new URL(page.url()).hash, '#/notes/' + note.id);
  } finally { authentication.resolve(); await browser.close(); }
});

for (const [interfaceTheme, oldBuild] of [['classic', true], ['minimal', true], ['minimal', false]]) {
  test(`local Web drawer in ${interfaceTheme} ${oldBuild ? 'refreshes an obsolete page' : 'keeps retry for a current page'} following a 404`, { timeout: 20_000 }, async () => {
    const browser = await chromium.launch();
    try {
      const page = await browser.newPage({ viewport: { width: 1205, height: 900 } });
      page.setDefaultTimeout(5000);
      await page.addInitScript(theme => localStorage.setItem('memocard-web-appearance-v1', JSON.stringify({ interfaceTheme: theme })), interfaceTheme);
      const entry = manifest['index.html'].file;
      const drawer = manifest['ui/web/WebMoreDrawer.tsx'].file;
      const html = (await readFile(`${uiRoot}dist/index.html`, 'utf8')).replace('<head>', '<head><meta name="memocard-local-web" content="1">');
      let updateAvailable = false, newDocument = false, failedDrawerRequests = 0;
      await page.route(baseURL + '/', route => {
        newDocument = updateAvailable;
        return route.fulfill({ contentType: 'text/html', headers: { 'cache-control': 'no-store' }, body: html });
      });
      const classic = interfaceTheme === 'classic';
      const path = classic ? '#/settings' : '#/tags';
      await page.route(baseURL + '/api/bridge', route => {
        if (!classic) return route.fulfill({ status: 401, json: {} });
        const { operation } = route.request().postDataJSON();
        const capabilities = ['getStatus', 'getEnvironment'];
        const data = operation === 'getEnvironment' ? { platform: 'web', storage: 'local-web', capabilities }
          : { connected: false, capabilities, coverage: { complete: true, indexed: 0, pending: 0, issues: 0 } };
        assert.ok(capabilities.includes(operation), operation);
        return route.fulfill({ json: { ok: true, data } });
      });
      await page.route(baseURL + '/' + entry, route =>
        oldBuild && updateAvailable && !newDocument ? route.fulfill({ status: 404, headers: { 'cache-control': 'no-store' }, body: '' }) : route.continue());
      await page.route(baseURL + '/' + drawer, route => {
        if (newDocument) return route.continue();
        failedDrawerRequests++;
        return route.fulfill({ status: 404, headers: { 'cache-control': 'no-store' }, body: '' });
      });
      await page.goto(baseURL + '/' + path);
      const title = classic ? '切换笔记库' : '更多';
      const trigger = page.getByRole('button', { name: classic ? '笔记库操作（打开）' : '更多', exact: true });
      await trigger.waitFor();
      updateAvailable = true;
      await trigger.click();
      const retry = page.getByRole('button', { name: `重试加载${title}`, exact: true });
      const refresh = page.getByRole('button', { name: '刷新页面', exact: true });
      if (oldBuild) {
        await refresh.waitFor({ timeout: 5000 });
        assert.equal(await retry.count(), 0);
        const requestsBeforeRefresh = failedDrawerRequests;
        assert.ok(requestsBeforeRefresh > 0);
        assert.equal(newDocument, false);
        await Promise.all([page.waitForEvent('load'), refresh.click()]);
        await page.getByRole('heading', { name: classic ? '设置' : '标签', exact: true }).waitFor();
        await trigger.click();
        await page.getByRole('dialog', { name: title, exact: true }).waitFor();
        assert.equal(new URL(page.url()).hash, path);
        assert.equal(failedDrawerRequests, requestsBeforeRefresh);
      } else {
        await retry.waitFor({ timeout: 5000 });
        assert.equal(await refresh.count(), 0);
      }
    } finally { await browser.close(); }
  });
}

for (const [engine, width] of [[chromium, 1440], [webkit, 390]]) {
  test(`default UI in ${engine.name()}: ${width === 1440 ? 'persist, reload, search, delete and restore' : 'connection guide and settings'}`, { timeout: 60_000 }, async () => {
    const browser = await engine.launch({ headless: true });
    try {
      const context = await browser.newContext({ viewport: { width, height: 900 } });
      const page = await context.newPage();
      const errors = [];
      page.on('pageerror', error => errors.push(error.message));
      page.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
      // The system picker is the only substituted boundary. Every subsequent read,
      // write, IndexedDB registration and recovery uses the browser's real OPFS.
      if (engine === chromium) await page.addInitScript(() => { window.showDirectoryPicker = () => navigator.storage.getDirectory(); });
      await page.goto(baseURL, { waitUntil: 'networkidle' });
      await page.locator('.web-app[data-interface-theme="minimal"]').waitFor();
      assert.equal(await page.locator('.lucide').count(), 0);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth), false);
      if (engine === chromium) {
        await page.getByRole('button', { name: '创建笔记库', exact: true }).click();
        await page.getByRole('button', { name: '创建笔记库', exact: true }).waitFor({state: 'hidden'});
        await newNote(page);
        await page.getByRole('button', { name: '更多属性', exact: true }).click();
        await page.getByRole('button', { name: '编辑标签', exact: true }).click();
        await page.getByRole('combobox', { name: '搜索或新建属性标签', exact: true }).press('Escape');
        assert.equal(await page.getByRole('navigation', { name: '桌面导航' }).count(), 0);
        assert.equal(await page.getByRole('button', { name: '返回笔记列表', exact: true }).count(), 1);
        await returnToNotes(page);
        assert.equal(await page.getByRole('button', { name: /^打开 新内容/ }).count(), 0);
        assert.equal(await page.evaluate(async () => {
          const root = await navigator.storage.getDirectory();
          const files = [];
          for await (const [name, entry] of root.entries()) if (entry.kind === 'file' && name.endsWith('.md')) files.push(name);
          return files.length;
        }), 0);
        await newNote(page);
        await page.getByRole('button', { name: '更多属性', exact: true }).click();
        await page.getByRole('button', { name: '编辑标签', exact: true }).click();
        await page.getByRole('combobox', { name: '搜索或新建属性标签', exact: true }).fill('tagfirstproof');
        await page.getByRole('option', { name: '新建标签 tagfirstproof', exact: true }).click();
        await page.waitForFunction(async () => {
          try { const root = await navigator.storage.getDirectory(); return (await (await root.getFileHandle('新内容.md')).getFile()).text().then(source => source.includes('tagfirstproof')); }
          catch { return false; }
        });
        await page.getByRole('combobox', { name: '搜索或新建属性标签', exact: true }).press('Escape');
        await page.getByRole('button', { name: '添加属性', exact: true }).click();
        await page.getByRole('textbox', { name: '属性名', exact: true }).fill('属性验证');
        await page.getByRole('button', { name: '文本', exact: true }).click();
        await page.getByRole('textbox', { name: '页面标题', exact: true }).fill('Migration filesystem proof');
        await page.getByRole('textbox', { name: '笔记内容', exact: true }).fill('Persisted through the default UI. migrationproof');
        await returnToNotes(page);
        await page.getByRole('button', { name: '打开 Migration filesystem proof', exact: true }).waitFor();
        const persisted = await page.evaluate(async () => {
          const root = await navigator.storage.getDirectory();
          const file = await (await root.getFileHandle('Migration filesystem proof.md')).getFile();
          return file.text();
        });
        assert.match(persisted, /migrationproof/);
        assert.match(persisted, /tagfirstproof/);
        assert.match(persisted, /属性验证/);
        await page.reload({ waitUntil: 'networkidle' });
        await page.getByRole('button', { name: '打开 Migration filesystem proof', exact: true }).waitFor();
        await page.getByRole('button', { name: '搜索', exact: true }).click();
        await page.getByRole('combobox', { name: '搜索笔记', exact: true }).fill('migrationproof');
        await page.getByRole('option', { name: 'Migration filesystem proof', exact: true }).click();
        const noteBody = page.getByRole('textbox', { name: '笔记内容', exact: true });
        await noteBody.waitFor();
        const detailURL = page.url();
        await page.reload({ waitUntil: 'networkidle' });
        assert.match(await noteBody.textContent(), /Persisted through the default UI\. migrationproof/);
        assert.equal(page.url(), detailURL);
        await page.getByRole('button', { name: '页面操作', exact: true }).click();
        await page.getByRole('menuitem', { name: '移入回收站', exact: true }).click();
        const dialog = page.getByRole('dialog', { name: '将「Migration filesystem proof」移入回收站？', exact: true });
        await dialog.getByRole('button', { name: '移入回收站', exact: true }).click();
        await page.getByRole('button', { name: '更多', exact: true }).click();
        await page.getByRole('dialog', {name: '更多', exact: true}).getByRole('button', { name: '回收站', exact: true }).click();
        await page.getByRole('button', { name: '查看已删除笔记：Migration filesystem proof', exact: true }).click();
        await page.getByRole('button', { name: '恢复笔记', exact: true }).click();
        await openNotes(page);
        await page.getByRole('button', { name: '打开 Migration filesystem proof', exact: true }).waitFor();
        await page.getByText('Persisted through the default UI. migrationproof', { exact: true }).waitFor();
      } else {
        await page.getByRole('heading', { name: '选择笔记库', exact: true }).waitFor();
        await page.getByText(/iPhone 和 iPad 可使用记忆卡 App/).waitFor();
        await page.getByRole('button', { name: '页面操作', exact: true }).click();
        await page.getByRole('menuitem', { name: '设置', exact: true }).click();
        await page.getByRole('heading', { name: '外观', exact: true }).waitFor();
      }
      assert.deepEqual(errors, []);
    } finally { await browser.close(); }
  });
}

test('property-first new note retains empty fields, zero, false and choice edits after reload', { timeout: 60_000 }, async () => {
  const browser = await chromium.launch({headless: true});
  try {
    const page = await browser.newPage();
    await page.addInitScript(() => { window.showDirectoryPicker = () => navigator.storage.getDirectory(); });
    await page.goto(baseURL, {waitUntil: 'networkidle'});
    await page.getByRole('button', {name: '创建笔记库', exact: true}).click();
    await page.getByRole('button', {name: '创建笔记库', exact: true}).waitFor({state: 'hidden'});
    await newNote(page);
    await page.getByRole('button', {name: '更多属性', exact: true}).click();
    const add = async (name, type) => {
      await page.getByRole('button', {name: '添加属性', exact: true}).click();
      await page.getByRole('textbox', {name: '属性名', exact: true}).fill(name);
      await page.getByRole('button', {name: type, exact: true}).click();
      await page.getByRole('dialog', {name: '添加属性', exact: true}).waitFor({state: 'hidden'});
    };
    await add('empty', '文本');
    const read = () => page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      return (await (await root.getFileHandle('新内容.md')).getFile()).text();
    });
    const {parse} = require('yaml');
    assert.equal(parse((await read()).split('---')[1]).empty, '');
    assert.equal((await read()).split('---')[2].trim(), '', 'Adding an empty custom property retains a bodyless note');
    await add('zero', '数字');
    await page.getByRole('button', {name: '编辑属性 zero', exact: true}).click();
    await page.getByRole('textbox', {name: '属性值', exact: true}).fill('0');
    await page.getByRole('textbox', {name: '属性值', exact: true}).press('Enter');
    await add('done', '复选框');
    await page.getByRole('checkbox', {name: '切换属性 done', exact: true}).check();
    await page.getByRole('checkbox', {name: '切换属性 done', exact: true}).uncheck();
    await add('stage', '选择');
    await page.getByRole('button', {name: '编辑属性 stage', exact: true}).click();
    await page.getByRole('combobox', {name: '搜索或创建选项', exact: true}).fill('a');
    await page.getByRole('combobox', {name: '搜索或创建选项', exact: true}).press('Enter');
    await page.getByRole('dialog', {name: '编辑属性 stage', exact: true}).waitFor({state: 'hidden'});
    await add('areas', '多选');
    await page.getByRole('button', {name: '编辑属性 areas', exact: true}).click();
    const search = page.getByRole('combobox', {name: '搜索或创建选项', exact: true});
    await search.fill('a'); await search.press('Enter');
    await page.getByRole('button', {name: '移除选项 a', exact: true}).waitFor();
    await search.fill('b'); await search.press('Enter');
    await page.getByRole('button', {name: '移除选项 b', exact: true}).waitFor();
    await page.getByRole('button', {name: '移除选项 a', exact: true}).click();
    await page.getByRole('button', {name: '移除选项 a', exact: true}).waitFor({state: 'hidden'});
    await search.press('Escape');
    await returnToNotes(page);
    const properties = parse((await read()).split('---')[1]);
    assert.equal(properties.empty, '');
    assert.equal(properties.zero, 0);
    assert.equal(properties.done, false);
    assert.equal(properties.stage, 'a');
    assert.deepEqual(properties.areas, ['b']);
    await page.reload({waitUntil: 'networkidle'});
    await page.getByRole('button', {name: '打开 新内容', exact: true}).click();
    await page.getByRole('button', {name: '更多属性', exact: true}).click();
    await page.getByRole('button', {name: '编辑属性 zero', exact: true}).filter({hasText: '0'}).waitFor();
    await page.getByRole('button', {name: '编辑属性 stage', exact: true}).filter({hasText: 'a'}).waitFor();
    await page.getByRole('button', {name: '编辑属性 areas', exact: true}).filter({hasText: 'b'}).waitFor();
    assert.equal(await page.getByRole('checkbox', {name: '切换属性 done', exact: true}).isChecked(), false);
    await topbarCreate(page).click();
    await page.getByRole('button', {name: '更多属性', exact: true}).click();
    await page.getByRole('button', {name: '编辑属性 zero', exact: true}).waitFor({timeout: 2000});
    await page.getByRole('button', {name: '编辑属性 zero', exact: true}).click();
    await page.getByRole('textbox', {name: '属性值', exact: true}).fill('0');
    await page.getByRole('textbox', {name: '属性值', exact: true}).press('Enter');
    await returnToNotes(page);
    await page.getByRole('button', {name: '打开 新内容 (2)', exact: true}).waitFor();
    const inherited = await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      return (await (await root.getFileHandle('新内容 (2).md')).getFile()).text();
    });
    assert.equal(parse(inherited.split('---')[1]).zero, 0);
    assert.equal(inherited.split('---')[2].trim(), '');
  } finally { await browser.close(); }
});

test('home and all-notes galleries start at the first readable cover and fall back to text', { timeout: 60_000 }, async () => {
  const browser = await chromium.launch();
  const gate = Promise.withResolvers();
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
    page.setDefaultTimeout(8000);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.addInitScript(() => {
      window.showDirectoryPicker = () => navigator.storage.getDirectory();
      localStorage.setItem('memocard:home-layout', 'cards');
      localStorage.setItem('memocard:note-layout', 'cards');
    });
    await page.goto(baseURL);
    await page.getByRole('button', { name: '创建笔记库', exact: true }).click();
    await page.getByRole('button', { name: '创建笔记库', exact: true }).waitFor({ state: 'hidden' });
    await page.evaluate(async () => {
      const root = await navigator.storage.getDirectory();
      async function write(directory, name, data) {
        const stream = await (await directory.getFileHandle(name, { create: true })).createWritable();
        await stream.write(data);
        await stream.close();
      }
      const assets = await root.getDirectoryHandle('assets', { create: true });
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 1;
      const ctx = canvas.getContext('2d');
      for (const [name, color] of [['property.png', '#00ff00'], ['later.png', '#ff0000'], ['body.png', '#0000ff']]) {
        ctx.fillStyle = color;
        ctx.fillRect(0, 0, 1, 1);
        await write(assets, name, await new Promise(resolve => canvas.toBlob(resolve)));
      }
      // A recognized PNG signature with no decodable image data.
      await write(assets, 'corrupt.png', new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]));
      const meta = await root.getDirectoryHandle('.memocard');
      await write(meta, 'property-layout.json', JSON.stringify({
        order: ['property:missing', 'property:corrupt', 'property:chosen', 'property:later', 'property:hidden', 'property:empty', 'property:z'],
        visibility: { 'property:hidden': 'hidden' },
      }));
      const image = (field, file) => field + ': "./assets/' + file + '" # memocard:type=image\n';
      const missing = image('missing', 'missing.png') + image('corrupt', 'corrupt.png');
      const fields = 'a: Alphabetical fallback\nz: "Chosen **literal** text"\nhidden: Hidden text\nempty: "   "\n';
      const bodyImage = 'BODY CONTENT\n\n![Missing body](./assets/missing-body.png)\n\n![Body cover](./assets/body.png)\n\n![Later image](./assets/later.png)';
      const rows = [
        ['Property cover', missing + image('later', 'later.png') + image('chosen', 'property.png') + fields, bodyImage],
        ['Body cover', fields, bodyImage],
        ['Alias duplicate', image('chosen', 'body.png'), '字'.repeat(100) + '\n\n![[body.png]]'],
        ['Property only', image('chosen', 'property.png'), '字'.repeat(100)],
        ['Hidden cover', image('hidden', 'property.png'), '字'.repeat(100)],
        ['Text fallback', missing + fields, 'BODY CONTENT\n\n![Broken body](./assets/corrupt.png)'],
        ['Body fallback', missing, 'BODY CONTENT\n\n![Broken body](./assets/corrupt.png)'],
      ];
      for (const [title, header, body] of rows) await write(root, title + '.md', '---\n' + header + '---\n' + body);
    });
    const preview = title => page.locator('.ui-note-card').filter({
      has: page.getByRole('button', { name: '打开 ' + title, exact: true }),
    }).locator('.ui-note-preview, .ui-note-cover-slot:not(:empty)');
    const color = async (card, single = false) => {
      const img = card.locator(single ? '[data-text-cover][data-image-state="loaded"] img:not([data-cover-preview])' : '[data-slot=carousel-item]:first-child [data-image-state="loaded"] img:not([data-cover-preview])');
      await card.scrollIntoViewIfNeeded();
      await img.waitFor();
      if (single) {
        assert.equal(await card.locator('img:not([data-cover-preview])').count(), 1);
        assert.equal(await card.getByRole('group', { name: '选择图片' }).count(), 0);
      } else await card.getByRole('group', { name: '选择图片' }).waitFor();
      assert.equal(await card.locator('.ui-note-preview').count(), 0);
      return img.evaluate(image => {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = 1;
        const ctx = canvas.getContext('2d');
        ctx.drawImage(image, 0, 0);
        return [...ctx.getImageData(0, 0, 1, 1).data];
      });
    };
    for (const route of ['home', 'notes']) {
      await page.goto(baseURL + '/#/' + route);
      const file = baseURL + '/' + manifest['ui/business/NoteCardPreview.tsx'].file;
      if (route === 'home') await page.route(file, async request => { await gate.promise; await request.continue(); });
      await page.reload({ waitUntil: 'domcontentloaded' });
      const coverTitles = ['Property cover', 'Body cover'];
      const assertCoverLayout = async () => {
        for (const title of coverTitles) {
          const button = page.getByRole('button', { name: '打开 ' + title, exact: true });
          await button.waitFor();
          const slot = preview(title);
          await slot.locator(':scope > *').first().waitFor();
          assert.ok(await button.locator('span').isHidden());
          assert.equal((await slot.boundingBox()).height, (await button.boundingBox()).height);
        }
      };
      if (route === 'home') {
        await assertCoverLayout();
        const surface = await preview('Property cover').locator('.ui-note-card-cover').evaluate(cover => ({
          color: getComputedStyle(cover).backgroundColor,
          card: getComputedStyle(cover.closest('.ui-note-card')).backgroundColor,
          animation: getComputedStyle(cover).animationName,
        }));
        assert.equal(surface.color, surface.card);
        assert.equal(surface.animation, 'none');
      }
      gate.resolve();
      assert.deepEqual(await color(preview('Property cover')), [0, 255, 0, 255]);
      assert.deepEqual(await color(preview('Body cover')), [0, 0, 255, 255]);
      await assertCoverLayout();
      assert.deepEqual(await color(preview('Alias duplicate'), true), [0, 0, 255, 255]);
      await page.getByRole('button', {name:'打开 Alias duplicate', exact:true}).locator('span').waitFor();
      if (route === 'home') await page.unroute(file);
      for (const [title, expected] of [['Text fallback', 'Chosen **literal** text'], ['Body fallback', 'BODY CONTENT']]) {
        const card = preview(title);
        await card.scrollIntoViewIfNeeded();
        await card.getByText(expected, { exact: true }).waitFor();
        assert.equal((await card.innerText()).trim(), expected);
        assert.equal(await card.locator('img').count(), 0);
      }
    }
    await page.getByRole('button', {name:'打开 Alias duplicate',exact:true}).click();
    await page.getByRole('button', {name:'编辑内容类型'}).getByText('手记', {exact:true}).waitFor();
    await returnToNotes(page);
    await page.getByRole('tab', {name:'图片', exact:true}).click();
    await page.getByRole('button', {name:'打开 Body cover',exact:true}).waitFor();
    await page.getByRole('button', {name:'打开 Alias duplicate',exact:true}).waitFor({state:'detached'});
    await page.getByRole('tab', {name:'手记', exact:true}).click();
    await page.getByRole('button', {name:'打开 Alias duplicate',exact:true}).waitFor();
    await page.getByRole('button', {name:'筛选笔记',exact:true}).click();
    await page.getByRole('button', {name:'有图片',exact:true}).click();
    await page.getByRole('button', {name:'完成',exact:true}).click();
    await page.getByRole('button', {name:'打开 Property only',exact:true}).waitFor();
    await page.getByRole('button', {name:'打开 Hidden cover',exact:true}).waitFor({state:'detached'});
    await page.getByRole('button', {name:'清除所有筛选'}).click();
    await page.getByRole('tab', {name:'全部类型'}).click();
    const carousel = preview('Body cover').getByRole('group', { name: '笔记图片' });
    await carousel.scrollIntoViewIfNeeded();
    const indicator = carousel.getByRole('group', {name:'选择图片'});
    const dots = indicator.getByRole('button');
    // Focus restoration or scrollIntoView must not offset Embla's translated track.
    assert.equal(await carousel.locator('[data-slot="carousel-content"]').evaluate(viewport => {
      viewport.scrollLeft = viewport.clientWidth;
      return viewport.scrollLeft;
    }), 0);
    await carousel.getByText('1 / 2', {exact:true}).waitFor();
    await indicator.waitFor();
    assert.equal(await dots.count(), 2);
    assert.equal(await dots.first().getAttribute('aria-current'), 'true');
    await page.mouse.move(0, 0);
    const firstDot = await dots.first().elementHandle();
    const idleWidth = (await dots.first().boundingBox()).width;
    await indicator.hover();
    await page.waitForFunction(({el, width}) => el.getBoundingClientRect().width >= width * 1.8,
      {el:firstDot, width:idleWidth});
    await dots.last().click();
    await carousel.getByRole('button', {name:'打开笔记 · Later image'}).waitFor();
    await page.mouse.move(0, 0);
    await page.waitForFunction(({el, width}) => el.getBoundingClientRect().width <= width + 0.5,
      {el:firstDot, width:idleWidth});
    await dots.first().press('Enter');
    await carousel.getByRole('button', {name:'打开笔记 · Body cover'}).waitFor();
    assert.ok(page.url().endsWith('/#/notes'));
    await page.mouse.move(0, 0);
    await carousel.hover();
    assert.equal(await carousel.getByRole('button', {name:/^(上一张|下一张)图片$/, includeHidden:true}).count(), 0);
    await dots.first().focus();
    await page.keyboard.press('ArrowLeft');
    await carousel.getByText('2 / 2', { exact: true }).waitFor();
    assert.ok(await dots.last().evaluate(button => button === document.activeElement));
    assert.equal(await carousel.getByRole('button', {name:/打开笔记/}).count(), 1);
    await carousel.getByRole('button', {name:'打开笔记 · Later image'}).waitFor();
    await page.keyboard.press('ArrowRight');
    await carousel.getByText('1 / 2', { exact: true }).waitFor();
    assert.ok(await dots.first().evaluate(button => button === document.activeElement));
    await carousel.getByRole('button', {name:'打开笔记 · Body cover'}).waitFor();
    const bounds = await carousel.boundingBox();
    const x = bounds.x + bounds.width * 0.8;
    const y = bounds.y + bounds.height / 2;
    await page.mouse.move(x, y);
    await page.mouse.down();
    await page.mouse.move(x - bounds.width * 0.65, y, { steps: 10 });
    await page.mouse.up();
    await carousel.getByText('2 / 2', { exact: true }).waitFor();
    assert.ok(page.url().endsWith('/#/notes'), 'Dragging a cover must keep the note list open');
    await dots.last().focus();
    await page.keyboard.press('ArrowLeft');
    await carousel.getByText('1 / 2', { exact: true }).waitFor();
    const firstSlide = carousel.getByRole('button', {name:'打开笔记 · Body cover'});
    await page.waitForFunction(slide => Math.abs(slide.getBoundingClientRect().left -
      slide.closest('[data-slot="carousel-content"]').getBoundingClientRect().left) < 1, await firstSlide.elementHandle());
    await firstSlide.hover();
    for (let step = 0; step < 8; step++) await page.mouse.wheel(bounds.width / 10, 0);
    await carousel.getByText('2 / 2', { exact: true }).waitFor();

    await page.setViewportSize({ width: 390, height: 340 });
    await carousel.scrollIntoViewIfNeeded();
    const viewport = await carousel.evaluateHandle(node => {
      for (let parent = node.parentElement; parent; parent = parent.parentElement) {
        if (/auto|scroll/.test(getComputedStyle(parent).overflowY) && parent.scrollHeight > parent.clientHeight) return parent;
      }
      return document.scrollingElement;
    });
    const oldScroll = await viewport.evaluate(el => el.scrollTop);
    const scrollDown = await viewport.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop > 10);
    await carousel.hover();
    await page.mouse.wheel(0, scrollDown ? 110 : -110);
    await page.waitForFunction(({ viewport, oldScroll }) =>
      Math.abs(viewport.scrollTop - oldScroll) > 5, { viewport, oldScroll });
    await carousel.getByText('2 / 2', { exact: true }).waitFor();
    await carousel.scrollIntoViewIfNeeded();
    const touch = await page.context().newCDPSession(page);
    await touch.send('Emulation.setTouchEmulationEnabled', { enabled: true });
    for (const [dot, position] of [[dots.first(), '1 / 2'], [dots.last(), '2 / 2']]) {
      const box = await dot.boundingBox();
      await touch.send('Input.dispatchTouchEvent', {type:'touchStart',
        touchPoints:[{x:box.x + box.width / 2, y:box.y + box.height / 2}]});
      await touch.send('Input.dispatchTouchEvent', {type:'touchEnd', touchPoints:[]});
      await carousel.getByText(position, {exact:true}).waitFor();
      assert.ok(page.url().endsWith('/#/notes'));
    }
    // Selection changes before the track finishes moving to the selected slide.
    const selectedSlide = carousel.locator('[data-slot="carousel-item"]:not([inert])');
    await page.waitForFunction(slide => Math.abs(slide.getBoundingClientRect().left -
      slide.closest('[data-slot="carousel-content"]').getBoundingClientRect().left) < 1, await selectedSlide.elementHandle());
    const touchBounds = await carousel.boundingBox();
    const finger = progress => [{ x: touchBounds.x + touchBounds.width * progress, y: touchBounds.y + touchBounds.height / 2 }];
    await touch.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: finger(0.85) });
    for (const progress of [0.7, 0.5, 0.3, 0.1]) {
      await touch.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: finger(progress) });
    }
    await touch.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await carousel.getByText('1 / 2', { exact: true }).waitFor();
    const priorTouchScroll = await viewport.evaluate(el => el.scrollTop);
    const verticalSign = priorTouchScroll > 10 ? 1 : -1;
    const verticalPoint = fraction => [{ x: touchBounds.x + touchBounds.width / 2,
      y: touchBounds.y + touchBounds.height * (0.5 + verticalSign * fraction) }];
    await touch.send('Input.dispatchTouchEvent', {type:'touchStart', touchPoints:verticalPoint(0)});
    for (const fraction of [0.07, 0.15, 0.23, 0.31]) {
      await touch.send('Input.dispatchTouchEvent', {type:'touchMove', touchPoints:verticalPoint(fraction)});
    }
    await touch.send('Input.dispatchTouchEvent', {type:'touchEnd', touchPoints:[]});
    await page.waitForFunction(({ viewport, priorTouchScroll }) =>
      Math.abs(viewport.scrollTop - priorTouchScroll) > 5, { viewport, priorTouchScroll });
    await carousel.getByText('1 / 2', {exact:true}).waitFor();
    await carousel.scrollIntoViewIfNeeded();
    const tapBounds = await carousel.boundingBox();
    await touch.send('Input.dispatchTouchEvent', {type:'touchStart',
      touchPoints:[{x:tapBounds.x + tapBounds.width / 2, y:tapBounds.y + tapBounds.height / 2}]});
    await touch.send('Input.dispatchTouchEvent', {type:'touchEnd', touchPoints:[]});
    await page.waitForURL(/#\/notes\/[^/]+$/);
    await touch.send('Emulation.setTouchEmulationEnabled', { enabled: false });
    await touch.detach();
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.goto(baseURL + '/#/notes');
    const file = baseURL + '/' + manifest['ui/business/NoteCardPreview.tsx'].file;
    await page.route(file, request => request.abort());
    await page.reload({ waitUntil: 'domcontentloaded' });
    const retry = page.locator('.ui-note-card').filter({ has: page.getByRole('button', { name: '打开 Property cover', exact: true }) }).getByRole('button', { name: '重试加载笔记卡片预览', exact: true });
    await retry.waitFor();
    await page.unroute(file);
    await retry.click({ timeout: 3000 });
    assert.deepEqual(await color(preview('Property cover')), [0, 255, 0, 255]);
    await preview('Property cover').getByRole('button', {name:'打开笔记 · 笔记封面', exact:true}).filter({has:page.locator('[data-image-state="loaded"]')}).click();
    const type = page.getByRole('button', {name:'编辑内容类型'});
    await type.getByText('图片', {exact:true}).waitFor();
    const editor = page.getByRole('textbox', {name:'笔记内容'});
    await editor.press('Home');
    await page.keyboard.insertText('UndoHistoryProbe');
    await type.click();
    await page.getByRole('option', {name:'选项 手记', exact:true}).click();
    const waitForOverride = value => page.waitForFunction(async expected => {
      const root = await navigator.storage.getDirectory();
      try {
        const handle = await root.getFileHandle('Property cover.md');
        const source = await (await handle.getFile()).text();
        return expected ? source.includes('"memocard:contentTypeOverride": "memocard:text"') : !source.includes('contentTypeOverride');
      } catch (error) {
        // An atomic save can invalidate this OPFS File between getFile() and text().
        if (error.name === 'NotReadableError' || error.name === 'NotFoundError') return false;
        throw error;
      }
    }, value);
    await waitForOverride(true);
    await editor.press('ControlOrMeta+z');
    await waitForOverride(false);
    assert.ok((await editor.innerText()).includes('UndoHistoryProbe'));
    await editor.press('ControlOrMeta+z');
    assert.ok(!(await editor.innerText()).includes('UndoHistoryProbe'));
    await editor.press('ControlOrMeta+Shift+z');
    await editor.press('ControlOrMeta+Shift+z');
    await waitForOverride(true);
    // Leaving through the editor flushes the note and its recovery draft before reload.
    await returnToNotes(page);
    await page.reload();
    assert.deepEqual(await color(preview('Property cover'), true), [0, 255, 0, 255]);
    await page.getByRole('button', {name:'打开 Property cover', exact:true}).locator('span').waitFor();
    await page.getByRole('button', {name:'打开 Property cover', exact:true}).click();
    await type.getByText('手记', {exact:true}).waitFor();
    await page.getByRole('button', {name:'属性菜单 内容类型'}).click();
    await page.getByRole('menuitem', {name:'恢复自动判断'}).click();
    await waitForOverride(false);
    await type.getByText('图片', {exact:true}).waitFor();
    await editor.press('ControlOrMeta+z');
    await waitForOverride(true);
    await editor.press('ControlOrMeta+Shift+z');
    await waitForOverride(false);
    await returnToNotes(page);
    assert.deepEqual(await color(preview('Property cover')), [0, 255, 0, 255]);
    await preview('Property cover').getByRole('button', {name:'打开笔记 · 笔记封面', exact:true}).filter({has:page.locator('[data-image-state="loaded"]')}).click();
    await returnToNotes(page);
    await page.waitForFunction(() => document.activeElement?.getAttribute('aria-label') === '打开 Property cover');
    assert.deepEqual(errors, []);
  } finally { gate.resolve(); await browser.close(); }
});
