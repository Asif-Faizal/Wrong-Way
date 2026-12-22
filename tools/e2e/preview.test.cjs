// Plays the browser build end to end: real Flutter app, real Godot runtime.
// tools/build.sh web && node tools/e2e/preview.test.cjs [shots-folder]
const { chromium, devices } = require('playwright');
const http = require('http'), fs = require('fs'), path = require('path'), assert = require('assert');

const root = path.join(__dirname, '../../build/preview');
const shots = process.argv[2];
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
const server = http.createServer((q, r) => {
	if (q.url === '/poke.html') return r.writeHead(200, { 'content-type': 'text/html' }).end('<script>parent.postMessage({ poke: 1 }, "*")</script>');
	const file = path.join(root, path.normalize(decodeURIComponent(q.url.split('?')[0])).replace(/\/$/, '/index.html'));
	if (!file.startsWith(root) || !fs.existsSync(file)) return r.writeHead(404).end();
	r.writeHead(200, { 'content-type': mime[path.extname(file)] || 'application/octet-stream' });
	fs.createReadStream(file).pipe(r);
});

(async () => {
	await new Promise((ok) => server.listen(0, ok));
	const browser = await chromium.launch({ args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
	const context = await browser.newContext({ ...devices['Pixel 7'] });
	const page = await context.newPage();
	const errors = [];
	page.on('pageerror', (e) => errors.push(String(e)));
	page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
	await page.addInitScript(() => {
		if (window.parent !== window) return;
		window.log = [];
		addEventListener('message', (e) => { if (typeof e.data === 'string') window.log.push(JSON.parse(e.data)); });
	});
	const seen = (type, n = 1) => page.waitForFunction(
		([t, k]) => window.log.filter((m) => m.type === t).length >= k, [type, n], { timeout: 30000 });
	const last = (type) => page.evaluate((t) => window.log.filter((m) => m.type === t).at(-1)?.payload, type);
	const count = (type) => page.evaluate((t) => window.log.filter((m) => m.type === t).length, type);
	const shot = async (name) => { if (shots) await page.screenshot({ path: path.join(shots, name + '.png') }); };
	const cdp = await context.newCDPSession(page);
	const { width: W, height: H } = page.viewportSize();
	const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
	const tap = async (x, y) => { await touch('touchStart', x, y); await page.waitForTimeout(40); await touch('touchEnd'); };
	const swipe = async (dirs) => {
		for (const d of dirs) {
			const [dx, dy] = { u: [0, -1], d: [0, 1], l: [-1, 0], r: [1, 0] }[d];
			await touch('touchStart', W / 2, H * 0.6);
			for (let i = 1; i <= 4; i++) await touch('touchMove', W / 2 + dx * i * 15, H * 0.6 + dy * i * 15);
			await touch('touchEnd');
			await page.waitForTimeout(230);
		}
	};
	const game = () => page.frames().find((f) => f.url().includes('/game/'));
	const press = (name) => page.getByRole('button', { name }).first().click();

	await page.goto(`http://localhost:${server.address().port}/`);
	await page.getByRole('button', { name: /^play/ }).waitFor({ timeout: 20000 }).catch(async (e) => {
		await shot('0-stuck');
		console.error(errors, await page.evaluate(() => document.querySelector('flutter-view')?.innerHTML.slice(0, 3000)));
		throw e;
	});
	await shot('1-home');
	// A page on another origin posts messages at the app, as a host page does.
	await page.evaluate((src) => new Promise((ok) => {
		addEventListener('message', (e) => e.data?.poke && ok());
		document.body.append(Object.assign(document.createElement('iframe'), { src, hidden: true }));
	}), `http://127.0.0.1:${server.address().port}/poke.html`);
	await press('mechanic lab');
	await press(/reverse controls/);
	await page.waitForTimeout(400);
	await shot('2-lab');
	await press('next');
	await press(/^launch reverse controls/);
	await seen('level_started');
	assert.equal((await last('level_loaded')).level_id, 'w01_l07');
	await page.waitForTimeout(500);

	await swipe('uuul');
	await seen('level_failed');
	assert.equal((await last('level_failed')).reason, 'fell');
	await page.waitForTimeout(1000);
	await shot('3-fell');
	await tap(W / 2, H / 2);
	await seen('level_restarted');
	await page.waitForTimeout(400);

	await swipe('uu');
	await game().evaluate(() => window.dispatchEvent(new Event('blur')));
	await game().evaluate(() => document.getElementById('canvas').blur());
	await seen('pause_state_changed');
	assert.equal((await last('pause_state_changed')).paused, true);
	await page.waitForTimeout(300);
	await shot('4-paused');
	await swipe('u');
	await tap(W / 2, H * 0.695);
	await seen('pause_state_changed', 2);
	await swipe('uruuu');
	await seen('level_completed');
	const done = await last('level_completed');
	assert.deepEqual([done.moves, done.par, done.retries, done.line_id], [7, 7, 1, 'clear_at_par_after_fail']);
	assert.equal(await count('level_completed'), 1);
	await page.waitForTimeout(1200);
	await shot('5-cleared');
	await tap(W / 2, H * 0.77); // rate this one
	await seen('navigation_requested');
	assert.equal((await last('navigation_requested')).target, 'feedback');
	await page.getByRole('button', { name: 'fun 4' }).click();
	await page.getByRole('button', { name: 'replay yes' }).click();
	await page.waitForTimeout(300);
	await shot('6-feedback');
	await press('save · done');
	await page.getByRole('button', { name: /saved feedback/ }).click();
	await page.waitForTimeout(500);
	await shot('7-log');
	const saved = await page.evaluate(() => JSON.stringify(Object.values(localStorage)));
	assert.ok(saved.includes('reverse_controls') && saved.includes('w01_l07'), 'feedback and best result are saved');
	assert.deepEqual(errors, []);
	console.log('ok: lab, fall, retry, background pause, clear at par, feedback saved, foreign messages ignored, no page errors');
	await browser.close();
	server.close();
})().catch((e) => { console.error(e); process.exit(1); });
