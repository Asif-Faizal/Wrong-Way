// Dresses him up in the browser build and takes him into a level.
// tools/build.sh web && node tools/e2e/skins.test.cjs [folder for pictures]
const { chromium, devices } = require('playwright');
const http = require('http'), fs = require('fs'), path = require('path'), assert = require('assert');

const root = path.join(__dirname, '../../build/preview');
const shots = process.argv[2];
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png' };
const server = http.createServer((q, r) => {
	const file = path.join(root, path.normalize(decodeURIComponent(q.url.split('?')[0])).replace(/\/$/, '/index.html'));
	if (!file.startsWith(root) || !fs.existsSync(file)) return r.writeHead(404).end();
	r.writeHead(200, { 'content-type': mime[path.extname(file)] || 'application/octet-stream' });
	fs.createReadStream(file).pipe(r);
});
const looks = [
	{ top: 'plain tee', bottom: 'jeans', hat: 'traffic cone', shoes: 'clown shoes', skin: 'honey', trail: 'gold glitter', 'in hand': 'balloon', pet: 'duck' },
	{ top: 'suit, for court', bottom: 'forgot the trousers', hat: 'crown, self-awarded', shoes: 'bunny slippers', skin: 'cocoa', trail: 'warm light', 'in hand': 'coffee, cold', pet: 'cat, judging' },
	{ top: 'cape, no powers', bottom: 'tutu', hat: 'viking helmet', shoes: 'rain boots', skin: 'not from here', trail: 'stardust', 'in hand': 'baguette', pet: 'ghost of last attempt' },
];

(async () => {
	await new Promise((ok) => server.listen(0, ok));
	const browser = await chromium.launch({ args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
	const page = await (await browser.newContext({ ...devices['Pixel 7'] })).newPage();
	const errors = [];
	page.on('pageerror', (e) => errors.push(String(e)));
	page.on('console', (m) => { if (m.type() === 'error' || /SCRIPT ERROR|USER ERROR/.test(m.text())) errors.push(m.text()); });
	// Someone who has cleared a few levels, so the app opens at home.
	const best = Object.fromEntries(Array.from({ length: 7 }, (_, i) => [`w01_l0${i + 1}`, { moves: 9, par: 9, seconds: 3 }]));
	await page.addInitScript((progress) => {
		if (window.parent !== window) return;
		localStorage.setItem('flutter.progress', JSON.stringify(progress));
		window.log = [];
		addEventListener('message', (e) => { if (typeof e.data === 'string') window.log.push(JSON.parse(e.data)); });
	}, JSON.stringify({ version: 1, best }));
	const seen = (type, n = 1) => page.waitForFunction(([t, k]) => window.log.filter((m) => m.type === t).length >= k, [type, n], { timeout: 40000 });
	const shot = async (name) => shots && page.screenshot({ path: path.join(shots, `${name}.png`) });
	const press = (name, exact = true) => page.getByRole('button', { name, exact }).first().click({ timeout: 20000 });
	const { width: W, height: H } = page.viewportSize();
	const cdp = await page.context().newCDPSession(page);
	const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
	const swipe = async (dx, dy) => {
		await touch('touchStart', W / 2, H * 0.6);
		for (let i = 1; i <= 3; i++) await touch('touchMove', W / 2 + dx * i * 15, H * 0.6 + dy * i * 15);
		await touch('touchEnd');
	};

	await page.goto(`http://localhost:${server.address().port}/`);
	await seen('runtime_ready');
	for (const [i, look] of looks.entries()) {
		await press('dress up');
		for (const [slot, item] of Object.entries(look)) {
			await press(slot);
			await page.waitForTimeout(150);
			const tile = page.getByRole('button', { name: item, exact: true }).first();
			for (let k = 0; k < 12 && !(await tile.isVisible()); k++) {
				await page.mouse.move(W / 2, H * 0.7);
				await page.mouse.wheel(0, 150);
				await page.waitForTimeout(120);
			}
			await tile.click();
			await page.waitForTimeout(100);
			if (i === 0 || slot === 'pet') await shot(`dress-${i}-${slot}`);
		}
		await page.waitForTimeout(300);
		await shot(`dress-${i}`);
		await press('back');
		await page.waitForTimeout(500);
		await shot(`home-${i}`);
		const n = await page.evaluate(() => window.log.filter((m) => m.type === 'level_started').length);
		await press(/^continue/, false);
		await seen('level_started', n + 1);
		await page.waitForTimeout(700);
		await shot(`level-${i}`);
		await swipe(0, -1);
		await page.waitForTimeout(150);
		await shot(`level-${i}-moving`);
		await swipe(0, -1);
		await page.waitForTimeout(150);
		await shot(`level-${i}-moving-2`);
		await touch('touchStart', W - 35, 36);
		await touch('touchEnd');
		await seen('pause_state_changed', i + 1);
		await page.waitForTimeout(400);
		const k = Math.min(W / 390, H / 844);
		await touch('touchStart', W / 2, H - 134 * k);
		await touch('touchEnd');
		await page.waitForTimeout(800);
		await press('back');
		await page.waitForTimeout(400);
	}
	assert.deepEqual(errors, []);
	console.log('ok');
	await browser.close();
	server.close();
})().catch((e) => { console.error(e); process.exit(1); });
