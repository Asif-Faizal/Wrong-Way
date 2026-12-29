// Four phones play the rough race through the real page, with real touches.
//   tools/build.sh race && node tools/e2e/race.test.cjs [seconds] [folder for pictures]
// Without a number of seconds it plays to the end, about five minutes.
const { chromium, devices } = require('playwright');
const { spawn } = require('node:child_process');
const assert = require('node:assert');
const os = require('node:os');

const limit = Number(process.argv[2]) || 0;
const shots = process.argv[3];
const port = 8790;
// Not localhost: phones get a plain http address, where browsers allow less.
const ip = Object.values(os.networkInterfaces()).flat().find((a) => a.family === 'IPv4' && !a.internal)?.address || '127.0.0.1';
const url = `http://${ip}:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const program = `build/race/wrong-way-race-${{ win32: 'windows' }[process.platform] || process.platform}-${{ x64: 'amd64' }[process.arch] || process.arch}`;
const server = spawn(program, ['-port', port, '-url', url, '-log', '/dev/null'], { stdio: 'inherit' });

async function phone(browser, name, code) {
	const context = await browser.newContext({ ...devices['Pixel 7'], deviceScaleFactor: 1 });
	const page = await context.newPage();
	const p = { name, page, errors: [], room: null, track: null, last: null, moves: 0, shots: 0 };
	page.on('pageerror', (e) => p.errors.push(String(e)));
	page.on('console', (m) => { if (/SCRIPT ERROR|USER ERROR|^ERROR/.test(m.text())) p.errors.push(m.text()); });
	page.on('websocket', (ws) => ws.on('framereceived', (f) => {
		const m = JSON.parse(f.payload);
		if (m.t === 'room') p.room = m;
		if (m.t === 'track') { p.track = m; p.last = m.s; }
		if (m.t === 's') {
			p.last = m;
			for (const e of m.e || []) {
				if (e.k === 'crumble') p.set(e.x, e.y, '_');
				if (e.k === 'fall' && e.w === 'trapdoor') p.set(e.x, e.y, 'O');
				if (e.k === 'move' && e.i === p.track.you) p.moves++;
			}
		}
	}));
	p.set = (x, y, t) => { const r = p.track.rows; r[y] = r[y].slice(0, x) + t + r[y].slice(x + 1); };
	p.me = () => p.last.p[p.track.you];
	p.touch = await context.newCDPSession(page);
	p.drag = async (x, y, dx, dy) => {
		await p.touch.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
		await p.touch.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: x + dx, y: y + dy }] });
		await sleep(20);
		await p.touch.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
	};
	await page.goto(url + (code ? `/?room=${code}` : ''));
	await page.fill('#name', name);
	await page.click(code ? '#enter' : '#create');
	await page.waitForSelector('#letters:not(:empty)');
	return p;
}

// Up if it is safe, sideways if it is not, and a throw now and then.
async function play(p, until) {
	const ways = { u: [0, 1, 0, -40], l: [-1, 0, -40, 0], r: [1, 0, 40, 0], d: [0, -1, 0, 40] };
	let side = Math.random() < 0.5 ? 'l' : 'r';
	while (Date.now() < until() && p.room.state !== 'lobby') {
		await sleep(330 + Math.random() * 200);
		if (p.room.state !== 'race' || !p.last || p.me()[2] !== 0) continue;
		const [x, y, , , , , , held] = p.me();
		if (held.length && Math.random() < 0.2) {
			await p.drag(110, 780, 0, -60);
			continue;
		}
		const safe = (d) => '.CGX'.includes((p.track.rows[y + ways[d][1]] || '#########')[x + ways[d][0]] || '#');
		if (!safe(side)) side = side === 'l' ? 'r' : 'l';
		const d = Math.random() < 0.05 ? 'd' : safe('u') ? 'u' : side;
		await p.drag(200, 480, ways[d][2], ways[d][3]);
	}
}

(async () => {
	await sleep(400);
	const browser = await chromium.launch({ proxy: { server: 'http://127.0.0.1:1', bypass: ip } }); // straight to the server, whatever proxy is set
	const all = [await phone(browser, 'asif')];
	const code = all[0].room.code;
	for (const n of ['sam', 'raj', 'kim']) all.push(await phone(browser, n, code));
	await sleep(500);
	assert.equal(all[0].room.players.length, 4);
	const shot = async (p, n) => shots && p.page.screenshot({ path: `${shots}/${n}.png` });
	await shot(all[0], 'lobby');
	if (!limit) await all[0].page.click('#more'); // a bot makes sure that somebody gets out
	for (const p of all) await p.page.click('#ready');
	await all[0].page.waitForFunction(() => document.getElementById('page').hidden);
	await sleep(1500);
	await shot(all[0], 'count');
	const started = Date.now();
	const until = () => started + (limit || 700) * 1000;
	const pictures = (async () => {
		for (let i = 0; shots && Date.now() < until() && all[0].room.state !== 'lobby'; i++) {
			await sleep(i < 12 ? 2500 : 20000);
			if (all[0].room.state !== 'lobby') await shot(all[i % 4], `race-${String(i).padStart(2, '0')}`);
		}
	})();
	const back = (async () => { // a phone that reloads finds its race again
		await sleep(12000);
		const seat = all[3].track.you;
		all[3].track = null;
		await all[3].page.reload();
		for (let i = 0; i < 80 && !all[3].track; i++) await sleep(250);
		assert.equal(all[3].track?.you, seat, 'lost its place after a reload');
	})();
	await Promise.all([...all.slice(0, 3).map((p) => play(p, until)), back.then(() => play(all[3], until)), pictures]);
	for (const p of all) {
		assert.deepEqual(p.errors, [], p.name);
		assert.ok(p.moves > 10, `${p.name} moved ${p.moves} times`);
	}
	if (!limit) {
		await sleep(1800);
		await shot(all[0], 'results');
		assert.ok(all[0].room.results?.[0].seconds > 0, 'nobody finished');
		assert.equal(await all[0].page.isVisible('#won'), true);
		for (const p of all) await p.page.click('#ready');
		await sleep(1000);
		assert.equal(all[0].room.state, 'count', 'again did not start a new race');
	}
	console.log(`ok: ${all.map((p) => `${p.name} ${p.moves} moves`).join(', ')}, tick ${all[0].last.n}`);
	await browser.close();
	server.kill();
})().catch((e) => { console.error(e); server.kill(); process.exit(1); });
