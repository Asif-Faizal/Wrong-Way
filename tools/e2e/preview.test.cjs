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
	// Cards sit at the bottom; buttons are counted from the last one up.
	const k = Math.min(W / 390, H / 844);
	const cardButton = (fromLast) => tap(W / 2, H - (134 + 62 * fromLast) * k);
	// The lab list is longer than the screen, and only builds what is near it.
	const scroll = async (by) => {
		await page.mouse.move(W / 2, H / 2);
		await page.mouse.wheel(0, by);
		await page.waitForTimeout(500);
	};
	const press = (name) => page.getByRole('button', { name }).first().click();

	await page.goto(`http://localhost:${server.address().port}/`);
	const tapAnywhere = page.getByRole('button', { name: 'tap anywhere to start' });
	await page.waitForTimeout(1500);
	await shot('0-splash');
	await page.waitForFunction(() => document.querySelector('iframe[title="Wrong Way level"]'), null, { timeout: 20000 });
	assert.equal(await page.evaluate(() => document.querySelector('iframe').style.visibility), 'hidden', 'the runtime starts out of sight');
	await seen('runtime_ready');
	await tapAnywhere.waitFor({ timeout: 20000 }).catch(async (e) => {
		await shot('0-stuck');
		console.error(errors, await page.evaluate(() => document.querySelector('flutter-view')?.innerHTML.slice(0, 3000)));
		throw e;
	});
	await page.waitForTimeout(600);
	await shot('1-title');

	// First launch: straight into 1-01, then next, then out to the map.
	await tapAnywhere.click();
	await seen('level_started');
	await page.waitForTimeout(500);
	await shot('1a-first-level');
	await swipe('uuuu');
	await seen('level_completed');
	assert.equal((await last('level_completed')).level_id, 'w01_l01');
	await page.waitForTimeout(1200);
	await shot('1b-cleared');
	await cardButton(3); // next, retry, rate this one, world map
	await seen('level_started', 2);
	assert.equal((await last('level_loaded')).level_id, 'w01_l02');
	await page.waitForTimeout(400);
	await tap(W - 35 * k, 36 * k); // pause
	await seen('pause_state_changed');
	await page.waitForTimeout(300);
	await cardButton(0);
	await page.getByText('1 of 20 cleared').waitFor();
	await page.waitForTimeout(400);
	await shot('1c-map');
	await press('back');
	await page.getByRole('button', { name: /^continue/ }).waitFor();
	await page.waitForTimeout(400);
	await shot('1d-menu');
	await page.evaluate(() => { window.log = []; });

	// A page on another origin posts messages at the app, as a host page does.
	await page.evaluate((src) => new Promise((ok) => {
		addEventListener('message', (e) => e.data?.poke && ok());
		document.body.append(Object.assign(document.createElement('iframe'), { src, hidden: true }));
	}), `http://127.0.0.1:${server.address().port}/poke.html`);
	await press('mechanic lab');
	await press(/reverse controls/);
	await page.waitForTimeout(400);
	await shot('2-lab');
	await scroll(9000);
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
	await cardButton(2); // resume, restart, leave
	await seen('pause_state_changed', 2);
	await swipe('uruuu');
	await seen('level_completed');
	const done = await last('level_completed');
	assert.deepEqual([done.moves, done.par, done.retries, done.line_id], [7, 7, 1, 'clear_at_par_after_fail']);
	assert.equal(await count('level_completed'), 1);
	await page.waitForTimeout(1200);
	await shot('5-cleared');
	await cardButton(1); // rate this one
	await seen('navigation_requested');
	assert.equal((await last('navigation_requested')).target, 'feedback');
	await page.getByRole('button', { name: 'fun 4' }).click();
	await page.getByRole('button', { name: 'replay yes' }).click();
	await page.waitForTimeout(300);
	await shot('6-feedback');
	await press('save · done');
	await scroll(9000);
	await page.getByRole('button', { name: /saved feedback/ }).click();
	await page.waitForTimeout(500);
	await shot('7-log');
	await press('back');
	await scroll(9000);
	await page.getByRole('switch', { name: 'unlock every level' }).click();
	await scroll(-9000);
	await press('back');
	await press(/^world 01/);
	await page.waitForTimeout(400);
	await shot('8-map-unlocked');
	await page.getByRole('button', { name: /^1-16/ }).click();
	await seen('level_started', 2);
	await page.waitForFunction(() => window.log.some((m) => m.payload?.event === 'turned'), null, { timeout: 60000 });
	await page.waitForTimeout(150);
	await shot('9-turning');

	// On to the new worlds: cracked floor, then the shadow.
	const leave = async () => {
		const paused = await count('pause_state_changed');
		await tap(W - 35 * k, 36 * k);
		await seen('pause_state_changed', paused + 1);
		await page.waitForTimeout(300);
		await cardButton(0);
		await page.waitForTimeout(500);
	};
	const open = async (world, level, id) => {
		await page.getByRole('button', { name: world }).click();
		await page.waitForTimeout(400);
		const started = await count('level_started');
		await page.getByRole('button', { name: level }).click();
		await seen('level_started', started + 1);
		assert.equal((await last('level_loaded')).level_id, id);
		await page.waitForTimeout(400);
	};
	const fails = async (reason) => {
		await page.waitForFunction((r) => window.log.some((m) => m.type === 'level_failed' && m.payload.reason === r), reason, { timeout: 30000 });
		await page.waitForTimeout(900);
	};
	await leave();
	await open(/^world 02/, /^2-01/, 'w02_l01');
	await page.evaluate(() => { window.log = window.log.filter((m) => m.type !== 'level_failed'); });
	await swipe('uuurl'); // onto the sign, then back over the floor that is gone
	await fails('fell');
	await shot('10-cracked');

	// Three fails bring help: a nudge for free, then part of the route.
	for (let i = 1; i < 3; i++) {
		await tap(W / 2, H / 4);
		await page.waitForTimeout(500);
		const failed = await count('level_failed');
		await swipe('uuurl');
		await seen('level_failed', failed + 1);
		await page.waitForTimeout(1000);
	}
	await shot('10a-help-offered');
	await cardButton(0);
	await page.waitForTimeout(300);
	await cardButton(4); // nudge, some, all, skip, never mind
	await page.waitForTimeout(300);
	await shot('10b-nudge');
	assert.equal(await count('help_requested'), 0, 'a nudge is free');
	const again = await count('level_restarted');
	await cardButton(3); // some of the way, now that the nudge is gone
	await seen('help_requested');
	assert.equal((await last('help_requested')).id, 'some');
	await seen('level_restarted', again + 1);
	await page.waitForTimeout(500);
	await shot('10c-marks');
	const cleared = await count('level_completed');
	await swipe('uuulluu');
	await seen('level_completed', cleared + 1);
	assert.deepEqual([(await last('level_completed')).level_id, (await last('level_completed')).moves, (await last('level_completed')).helped], ['w02_l01', 7, true]);
	await page.waitForTimeout(1200);
	await shot('10d-cleared-with-help');
	await cardButton(0);
	await page.waitForTimeout(500);
	await shot('11-world-02');
	await page.getByRole('button', { name: /^world 03/ }).click();
	await page.waitForTimeout(400);
	await open(/^world 04/, /^4-01/, 'w04_l01');
	await swipe('uuullrr'); // into the dead end and back into yourself
	await fails('caught');
	await shot('12-caught');

	// And the later ones: ice, then the twin.
	await tap(W / 2, H / 2); // retry, since a failed level has no pause button
	await page.waitForTimeout(400);
	await leave();
	for (const w of ['05', '06']) {
		await page.getByRole('button', { name: new RegExp('^world ' + w) }).click();
		await page.waitForTimeout(400);
	}
	const slid = await count('level_completed');
	await open(/^world 07/, /^7-01/, 'w07_l01');
	await swipe('urrdldllu');
	await seen('level_completed', slid + 1);
	assert.equal((await last('level_completed')).moves, 9);
	await page.waitForTimeout(1200);
	await cardButton(0);
	await page.waitForTimeout(500);
	await page.getByRole('button', { name: /^world 08/ }).click();
	await page.waitForTimeout(400);
	await open(/^world 09/, /^9-01/, 'w09_l01');
	await swipe('uu'); // the twin walks into a gap
	await fails('lost');
	await shot('13-lost');
	const saved = await page.evaluate(() => JSON.stringify(Object.values(localStorage)));
	assert.ok(saved.includes('reverse_controls') && saved.includes('w01_l07'), 'feedback and best result are saved');
	assert.deepEqual(errors, []);
	console.log('ok: first launch, next, map, menu, unlock, turning maze, lab, new worlds, ice, twin, help, fall, retry, background pause, clear at par, feedback saved, foreign messages ignored, no page errors');
	await browser.close();
	server.close();
})().catch((e) => { console.error(e); process.exit(1); });
