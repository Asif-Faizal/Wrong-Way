// The whole service from the outside: phones open the browser version, make
// accounts, meet in a room, become friends and race, with real touches.
//   tools/build.sh server && node tools/e2e/friends.test.cjs [folder for pictures] [full]
// About a minute. "full" plays the race to its end, about six minutes.
// Uses TEST_DATABASE_URL if set, otherwise the program's own database.
const { chromium, devices } = require('playwright');
const { spawn } = require('node:child_process');
const assert = require('node:assert');
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');

const shots = process.argv[2] && process.argv[2] !== 'full' ? process.argv[2] : null;
const full = process.argv.includes('full');
const port = 8790;
// Not localhost: phones get a plain http address, where browsers allow less.
const ip = Object.values(os.networkInterfaces()).flat().find((a) => a.family === 'IPv4' && !a.internal)?.address || '127.0.0.1';
// LIVE=https://... tests a server that is already running somewhere.
const live = process.env.LIVE;
const url = live || `http://${ip}:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const upTo = async (seconds, what, ok) => {
	for (let i = 0; i < seconds * 10; i++) {
		if (await ok()) return;
		await sleep(100);
	}
	throw new Error(`waited ${seconds} s for ${what}`);
};

const name = `wrong-way-server-${{ win32: 'windows' }[process.platform] || process.platform}-${{ x64: 'amd64' }[process.arch] || process.arch}`;
const db = process.env.TEST_DATABASE_URL;
const server = live ? { kill() {} } : spawn(path.join('build/server', name, 'wrong-way-server'), [], {
	stdio: ['ignore', 'ignore', 'inherit'],
	env: { ...process.env, PORT: port, PUBLIC_URL: url, DATA_DIR: fs.mkdtempSync(path.join(os.tmpdir(), 'wrong-way-')), ...(db ? { DATABASE_URL: db, SECRET: 'x'.repeat(40) } : {}) },
});

// Each phone gets its own name, so runs on one database do not mix.
const tag = Date.now().toString(36).slice(-4);

async function phone(browser, who, link, look) {
	const context = await browser.newContext({ ...devices['Pixel 7'], deviceScaleFactor: 1 });
	const page = await context.newPage();
	if (look) await page.addInitScript((l) => localStorage.setItem('flutter.look', l), JSON.stringify(JSON.stringify({ version: 1, worn: look })));
	const p = { who, name: `${who} ${tag}`, page, errors: [], room: null, track: null, last: null, moves: 0 };
	page.on('pageerror', (e) => p.errors.push(String(e)));
	page.on('console', (m) => { if (/SCRIPT ERROR|USER ERROR|^ERROR/.test(m.text())) p.errors.push(m.text()); });
	page.on('websocket', (ws) => ws.on('framereceived', (f) => {
		const m = JSON.parse(f.payload.toString());
		if (m.t === 'room') p.room = m;
		if (m.t === 'track') { p.track = m; p.last = m.s; }
		if (m.t === 'count') p.count = m.n;
		if (m.t === 'note') p.note = m.say;
		if (m.t !== 's' || !p.track) return; // a late one, after the page was loaded again
		p.last = m;
		for (const e of m.e || []) {
			if (e.k === 'crumble') p.set(e.x, e.y, '_');
			if (e.k === 'fall' && e.w === 'trapdoor') p.set(e.x, e.y, 'O');
			if (e.k === 'fold') p.track.rows = p.track.rows.map((r) => (e.x < 4 ? r.slice(0, 4).replaceAll('D', 'S') + r.slice(4) : r.slice(0, 4) + r.slice(4).replaceAll('D', 'S')));
			if (e.k === 'move' && e.i === p.track.you) p.moves++;
		}
	}));
	p.set = (x, y, t) => { const r = p.track.rows; r[y] = r[y].slice(0, x) + t + r[y].slice(x + 1); };
	p.me = () => p.last.p[p.track.you];
	const cdp = await context.newCDPSession(page);
	const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
	p.drag = async (x, y, dx, dy) => {
		await touch('touchStart', x, y);
		await touch('touchMove', x + dx, y + dy);
		await sleep(20);
		await touch('touchEnd');
	};
	p.tap = async (x, y) => { await touch('touchStart', x, y); await sleep(60); await touch('touchEnd'); };
	p.press = (label) => page.getByRole('button', { name: label }).first().click({ timeout: 20000 });
	// Flutter puts a text into the page or into a label, whichever it likes.
	p.sees = async (what) => { await page.getByText(what).or(page.getByLabel(what)).first().waitFor({ state: 'attached', timeout: 20000 }); return true; };
	p.shot = async (n) => shots && page.screenshot({ path: path.join(shots, `${n}.png`) });
	p.signUp = async () => {
		const field = page.getByRole('textbox', { name: 'your name' });
		await field.click({ timeout: 40000 });
		await page.keyboard.type(p.name);
	};
	await page.goto(link);
	return p;
}

const ways = { u: [0, 1, 0, -40], l: [-1, 0, -40, 0], r: [1, 0, 40, 0], d: [0, -1, 0, 40] };

// The shortest way through the lobby to the door that is a door.
async function toDoor(p) {
	await upTo(25, `${p.who} at the door`, async () => {
		const [x0, y0] = p.me();
		const at = (x, y) => (p.track.rows[y] || '')[x] || '#';
		if (at(x0, y0) === 'D') return true;
		const taken = p.last.p.filter((q, i) => i !== p.track.you && q[2] !== 3).map((q) => `${q[0]},${q[1]}`);
		const seen = new Set([`${x0},${y0}`]);
		const queue = [[x0, y0, null]];
		while (queue.length) {
			const [x, y, first] = queue.shift();
			if (at(x, y) === 'D') {
				await p.drag(200, 480, ways[first][2], ways[first][3]);
				await sleep(150);
				return false;
			}
			for (const [d, [dx, dy]] of Object.entries(ways)) {
				const k = `${x + dx},${y + dy}`;
				if (seen.has(k) || taken.includes(k) || !'.D'.includes(at(x + dx, y + dy))) continue;
				seen.add(k);
				queue.push([x + dx, y + dy, first || d]);
			}
		}
		return false;
	});
}

// Up if it is safe, sideways if it is not, and a throw now and then.
async function play(p, over) {
	let side = Math.random() < 0.5 ? 'l' : 'r';
	while (!over()) {
		await sleep(330 + Math.random() * 200);
		if (p.room.state !== 'race' || p.track.lobby || !p.last || p.me()[2] !== 0) continue;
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

// Where the small buttons over the powers are, and what is on a card. The game
// is a picture, so this repeats the layout of race_hud.gd and race_panel.gd.
const [W, H] = [412, 839], k = Math.min(W / 390, H / 844);
const bar = (p, i, of) => p.tap((W * (i + 0.5)) / of, H - 155 * k);
async function card(p, rows, lines, buttons, want) {
	const full = [];
	let bars = 0;
	for (const b of buttons) {
		full.push(Math.floor(bars));
		bars += b.half ? 0.5 : 1;
	}
	const h = 64 + rows * 40 + lines * 24 + Math.ceil(bars) * 58 + (rows ? 12 : 0) + (lines ? 12 : 0) + 8;
	let y = Math.max(8, (H / k - h) * 0.55) + 60;
	if (typeof want === 'number') return p.tap(W / 2, (y + want * 40 + 20) * k);
	y += rows * 40 + (rows ? 12 : 0) + lines * 24 + (lines ? 12 : 0);
	const i = buttons.findIndex((b) => b.id === want);
	const right = buttons[i].half && buttons.slice(0, i).filter((b) => b.half).length % 2;
	await p.tap(W / 2 + (buttons[i].half ? (right ? 90 : -90) : 0), (y + full[i] * 58 + 25) * k);
}
const all = (...ids) => ids.map((id) => ({ id: id.replace('/', ''), half: id.startsWith('/') }));
const host = all('polite', 'normal', 'rude', '/more', '/fewer', 'close');
const key = async (p, name) => { await p.page.keyboard.press(name); await sleep(400); };

(async () => {
	await upTo(60, 'the server', () => fetch(url + '/healthz').then((r) => r.ok, () => false));
	// Straight to the server, whatever proxy is set.
	const browser = await chromium.launch({ ...(live ? {} : { proxy: { server: 'http://127.0.0.1:1', bypass: ip } }), args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
	const asif = await phone(browser, 'asif', `${url}/play/?room=BBBBB`); // an invite to a room that is gone
	await asif.signUp();
	await asif.shot('01-name');
	await asif.press('join BBBBB');
	await asif.press('create a room');
	await upTo(40, 'the lobby', () => asif.room && asif.track);
	await sleep(1500);
	await asif.shot('02-lobby');
	const code = asif.room.code;

	const sam = await phone(browser, 'sam', `${url}/r/${code}`, { hat: 'cone', top: 'tee', bottom: 'jeans', shoes: 'clown', hold: 'balloon', trail: 'stardust', pet: 'duck' });
	await sam.shot('03-invite');
	await sam.page.getByRole('link', { name: 'play in the browser' }).click();
	await sam.signUp();
	await sam.press(`join ${code}`);
	await upTo(40, 'sam in the lobby', () => sam.track && asif.room.players.length === 2);
	await sleep(1500);
	assert.equal(asif.room.players[1].look.hat, 'cone', 'asif cannot see what sam wears');
	await asif.shot('03a-sam-is-here');

	// The host makes it rude and adds a bot. Sam cannot.
	await bar(asif, 2, 4);
	await sleep(400);
	await asif.shot('04-host');
	await card(asif, 0, 1, host, 'rude');
	await upTo(5, 'rude', () => sam.room.mischief === 'rude');
	await card(asif, 0, 1, host, 'more');
	await upTo(5, 'a bot', () => sam.room.players.length === 3);
	await key(asif, 'Escape');

	// Sam says something and asks to be friends, from the list of players.
	await bar(sam, 0, 3);
	await sleep(400);
	await sam.shot('05-say');
	await card(sam, 0, 0, all('/a', '/b', '/c', '/d', '/e', '/f', '/g', '/h', 'close'), 'c');
	await sleep(500);
	await asif.shot('06-said');
	await bar(sam, 1, 3);
	await sleep(400);
	await sam.shot('07-players');
	await card(sam, 3, 0, all('close'), 0);
	await sleep(400);
	await sam.shot('08-player');
	await key(sam, 'Enter');
	await sleep(700);
	await sam.shot('09-asked');
	await asif.tap(348, 35);
	await sleep(400);
	await asif.shot('10-who-else');
	await key(asif, 'Escape');

	// Two doors look the same. Whoever is wrong finds out.
	await toDoor(asif);
	await toDoor(sam);
	await asif.shot('11-ready');
	await upTo(40, 'the race', () => asif.room.state === 'race' && !asif.track.lobby && !sam.track.lobby);
	await sleep(500);
	await asif.shot('12-start');
	assert.deepEqual(asif.track.rows, sam.track.rows, 'not the same track');

	const started = Date.now();
	let stop = false;
	const over = () => stop || asif.room.state === 'lobby' || Date.now() - started > (full ? 11 * 60 : 22) * 1000;
	const pictures = (async () => {
		for (let i = 0; !over(); i++) {
			await asif.shot(`race-${String(i).padStart(2, '0')}`);
			await sleep(i < 10 ? 2200 : 20000);
		}
	})();
	const back = (async () => { // a phone that reloads finds its place again
		await sleep(7000);
		const seat = sam.track.you;
		sam.track = null;
		await sam.page.reload();
		await upTo(30, 'sam back in the race', () => sam.track && !sam.track.lobby);
		assert.equal(sam.track.you, seat, 'lost its place after a reload');
		await play(sam, over);
	})();
	await Promise.all([play(asif, over), back, pictures]);
	console.log(`asif ${asif.moves} moves, sam ${sam.moves}, tick ${asif.last.n}`);
	assert.ok(asif.moves > 15 && sam.moves > 5);

	if (full) {
		await sleep(2000);
		await asif.shot('20-results');
		await sam.shot('21-results-sam');
		assert.ok(asif.room.results.lines[0].seconds > 0, 'nobody finished');
		assert.equal(asif.room.races, 1);
		await key(asif, 'Enter'); // again
		await sleep(1000);
		await asif.shot('22-lobby-after');
	}

	// Leaving, and the request is waiting outside.
	await key(asif, 'Escape');
	await asif.shot('23-leave');
	await card(asif, 0, full ? 0 : 1, all('close', 'leave'), 'leave');
	await asif.sees(`${sam.name} wants to be friends.`);
	await asif.shot('24-request');
	await asif.press(`yes, ${sam.name}`);
	await asif.sees(/in a room/);
	await asif.shot('25-friends');
	await asif.press(/^you: /);
	await sleep(1500);
	await asif.shot('26-you');
	if (full) assert.ok(await asif.sees(/of 3/), 'the race is not in the history');
	await asif.press('delete my account');
	await asif.press('delete it for good?');
	await asif.sees('who are you?');
	for (const p of [asif, sam]) assert.deepEqual(p.errors, [], p.who);
	console.log('ok');
	await browser.close();
})().then(() => process.exitCode ??= 0, (e) => { console.error(e); process.exitCode = 1; }).finally(() => { server.kill(); setTimeout(() => { server.kill(); process.exit(); }, 300); }); // twice: do not wait for the race
