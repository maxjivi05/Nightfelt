import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import WebSocket from "ws";
import { Engine } from "../src/engine.ts";

const PORT = 8799;
const LIVE = process.env.SERVER;
const BASE = LIVE ?? `http://127.0.0.1:${PORT}`;
const module = new WebAssembly.Module(readFileSync(new URL("../src/core.wasm", import.meta.url)));
const store = mkdtempSync(join(tmpdir(), "nightfelt-"));
const server = LIVE ? null : spawn("node_modules/.bin/wrangler", ["dev", "--local", "--port", String(PORT), "--ip", "127.0.0.1", "--persist-to", store, "--log-level", "error"], { env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" }, stdio: ["ignore", "pipe", "pipe"] });
let noise = "";
server?.stdout.on("data", d => (noise += d));
server?.stderr.on("data", d => (noise += d));

let failures = 0;
const check = (ok: unknown, what: string) => {
	if (!ok) {
		++failures;
		console.log("FAILED", what);
	}
};
const sleep = (ms: number) => new Promise(r => setTimeout(r, ms));

type Account = { id: string; nick: string; code: string; secret: string };

class Line {
	ws: WebSocket;
	log: any[] = [];
	voice: Buffer[] = [];
	closed = 0;
	on: (m: any) => void = () => {};
	constructor(path: string, who: Account, secret = who.secret) {
		this.ws = new WebSocket(BASE.replace("http", "ws") + path, { headers: { authorization: `Bearer ${who.id}.${secret}` } });
		this.ws.on("message", (d: Buffer, binary: boolean) => {
			if (binary) return void this.voice.push(d);
			const m = JSON.parse(d.toString());
			this.log.push(m);
			this.on(m);
		});
		this.ws.on("close", c => (this.closed = c));
		this.ws.on("error", () => (this.closed ||= -1));
	}
	send(m: unknown) { this.ws.send(JSON.stringify(m)); }
	async wait(test: (m: any) => boolean, what: string, ms = 4000): Promise<any> {
		for (const end = Date.now() + ms; Date.now() < end; await sleep(5)) {
			const m = this.log.find(test);
			if (m) return m;
		}
		check(false, "no reply: " + what);
		return {};
	}
	last(t: string) { return this.log.findLast(m => m.t === t); }
	clear() { this.log = []; this.voice = []; }
}

const account = async (nick: string): Promise<Account> => (await fetch(BASE + "/v1/account", { method: "POST", body: JSON.stringify({ nick }) })).json() as any;
const room = async (who: Account, kind: string, seats: number, options = {}, limit?: number) => (await fetch(BASE + "/v1/rooms", { method: "POST", headers: { authorization: `Bearer ${who.id}.${who.secret}` }, body: JSON.stringify({ kind, seats, options, limit }) })).json() as any;

async function match(kind: string, seats: number, options: Record<string, number>, people: Account[]) {
	const made = await room(people[0], kind, seats, options);
	check(/^[A-Z0-9]{5}$/.test(made.code ?? ""), kind + " room code");
	if (only && only !== kind) return;
	const lines: Line[] = [];
	let slowed = 0;
	let moves = 0, steps = 0, hands = 0, bytes = 0, done = 0;
	for (const [i, who] of people.entries()) {
		const line = new Line("/v1/rooms/" + made.code, who);
		lines.push(line);
		await line.wait(m => m.t === "table" && m.seat >= 0, kind + " seat " + i);
		const engine = new Engine(module);
		const rules = kind === "spades" ? { ...options, blind_nil: 0 } : options;
		engine.setup(kind, seats, rules);
		let seq = -1, seat = -1, sent = -2;
		const act = () => {
			if (engine.turn() !== seat || sent === seq) return;
			sent = seq;
			line.send({ t: "move", seq, ...engine.think(60) });
			++moves;
		};
		line.on = m => {
			if (m.t === "table") {
				seat = m.seat;
				if (m.stage === "between" && !m.ready.includes(who.id)) line.send({ t: "next" });
				if (m.stage === "over") ++done;
			} else if (m.t === "steps" || m.t === "sync") {
				seq = m.seq;
				const states = m.t === "sync" ? [m.state] : m.steps.map((s: any) => s.s);
				steps += states.length;
				bytes += JSON.stringify(m).length;
				for (const s of states) check(engine.load(Uint8Array.from(Buffer.from(s, "base64"))), kind + " state loads");
				if (m.t === "sync") check(false, kind + " move was refused");
				for (const s of m.steps ?? [])
					for (const e of s.e) {
						if (e.t === 0 && i === 0) ++hands;
						if (e.t === 1 && e.p !== seat) check(e.c.every((c: number) => c === -1), kind + " deal shows another hand");
						if (e.t === 1 && e.p === seat) check(e.c.every((c: number) => c >= 0), kind + " own deal is hidden");
					}
				act();
			} else if (m.t === "error" && m.why === "slow") {
				++slowed;
				if (m.on === "next") setTimeout(() => line.send({ t: "next" }), 400);
				if (m.on === "move" && m.seq === seq)
					setTimeout(() => {
						sent = -2;
						act();
					}, 400);
			}
		};
		line.on(line.last("table"));
	}
	lines[0].send({ t: "start" });
	for (const end = Date.now() + 60_000; Date.now() < end && !done; ) await sleep(20);
	check(done > 0, kind + " match finished");
	if (!done) for (const l of lines) console.log("closed", l.closed, l.log.slice(-3).map(m => JSON.stringify(m).slice(0, 260)));
	const errors = lines.flatMap(l => l.log.filter(m => m.t === "error" && m.why !== "slow"));
	check(errors.length === 0, kind + " errors " + JSON.stringify(errors[0]));
	console.log(`${kind.padEnd(13)} people=${people.length} seats=${seats} hands=${hands} human moves=${moves} updates=${steps} slowed=${slowed} bytes per update=${Math.round(bytes / Math.max(1, steps))}`);
	for (const l of lines) l.send({ t: "leave" });
	await sleep(50);
}

const only = process.argv[2];

async function social() {
	const [ann, bob, cy] = await Promise.all([account("Ann"), account("Bob"), account("  F.u.c.k  ")]);
	check(cy.nick === "Player", "rude nickname replaced, got " + cy.nick);
	check(!("proof" in ann), "account leaks its proof");
	const wrong = new Line("/v1/me", ann, "0".repeat(64));
	await sleep(300);
	check(wrong.closed && !wrong.log.length, "wrong secret refused");
	const a = new Line("/v1/me", ann), b = new Line("/v1/me", bob), c = new Line("/v1/me", cy);
	for (const l of [a, b, c]) await l.wait(m => m.t === "me", "profile");
	a.send({ t: "add", code: bob.code.toLowerCase() });
	await b.wait(m => m.t === "me" && m.asks.some((x: any) => x.id === ann.id), "friend request");
	c.send({ t: "accept", id: ann.id });
	await c.wait(m => m.t === "error" && m.on === "accept", "cannot accept what was never asked");
	b.send({ t: "accept", id: ann.id });
	await a.wait(m => m.t === "me" && m.friends.some((x: any) => x.id === bob.id && x.online), "friend online");
	const made = await room(ann, "hearts", 4);
	a.send({ t: "invite", id: bob.id, room: made.code });
	await a.wait(m => m.t === "error" && m.on === "invite", "cannot invite before sitting down");
	const ra = new Line("/v1/rooms/" + made.code, ann);
	await ra.wait(m => m.t === "table", "host sits");
	a.send({ t: "invite", id: bob.id, room: made.code });
	const inv = await b.wait(m => m.t === "invite", "invite arrives");
	check(inv.invite?.room === made.code && inv.invite?.from.nick === "Ann" && inv.invite?.kind === "hearts", "invite contents");
	a.send({ t: "invite", id: cy.id, room: made.code });
	await a.wait(m => m.t === "error" && m.on === "invite" && m.why === "unknown", "cannot invite a stranger");
	const rb = new Line("/v1/rooms/" + made.code, bob), rc = new Line("/v1/rooms/" + made.code, cy);
	await rb.wait(m => m.t === "table", "bob sits");
	await rc.wait(m => m.t === "table", "cy sits");
	rc.send({ t: "chat", text: "hello  there‮" });
	check((await ra.wait(m => m.t === "chat", "chat")).text === "hello there", "chat tidied");
	rc.send({ t: "chat", text: "you shit" });
	const masked = await ra.wait(m => m.t === "chat" && m.text.startsWith("you"), "filtered chat");
	check(!masked.text?.includes("shit"), "word filter, got " + masked.text);
	rb.send({ t: "react", r: 3 });
	await ra.wait(m => m.t === "react" && m.r === 3, "reaction");
	rb.send({ t: "react", r: 99 });
	for (const l of [ra, rb, rc]) l.send({ t: "voice", on: true });
	await sleep(150);
	ra.clear(); rb.clear();
	rc.ws.send(Buffer.from([1, 2, 3]));
	await sleep(150);
	check(ra.voice.length === 1 && rb.voice.length === 1 && ra.voice[0][0] === rc.last("table").seat, "voice reaches the table");
	check(rc.voice.length === 0, "voice does not echo");
	ra.send({ t: "mute", id: cy.id });
	await sleep(100);
	rc.ws.send(Buffer.from([4]));
	rc.ws.send(Buffer.alloc(5000));
	await sleep(150);
	check(ra.voice.length === 1 && rb.voice.length === 2, "mute and size limit on voice");
	a.send({ t: "block", id: cy.id });
	ra.send({ t: "hide", id: cy.id });
	ra.send({ t: "mute", id: cy.id, on: false });
	await a.wait(m => m.t === "me" && m.blocked.some((x: any) => x.id === cy.id), "blocked list");
	await sleep(100);
	ra.clear(); rb.clear();
	rc.send({ t: "chat", text: "still here" });
	rc.send({ t: "react", r: 1 });
	rc.ws.send(Buffer.from([9]));
	await rb.wait(m => m.t === "chat", "others still see chat");
	await sleep(100);
	check(!ra.log.some(m => m.t === "chat" || m.t === "react") && !ra.voice.length, "blocked chat, reactions and voice stay away");
	c.clear();
	c.send({ t: "add", code: ann.code });
	await sleep(200);
	check(!a.last("me").asks.length, "blocked person cannot ask again");
	ra.send({ t: "report", id: cy.id, reason: "rude" });
	await ra.wait(m => m.t === "reported", "report");
	rb.send({ t: "start" });
	rb.send({ t: "remove", id: cy.id });
	await sleep(150);
	check(ra.last("table")?.stage !== "play" && !rc.closed, "guests cannot start or remove");
	for (let i = 0; i < 30; ++i) rb.send({ t: "chat", text: "spam" + i });
	await sleep(300);
	check(ra.log.filter(m => m.t === "chat").length < 10, "chat flood limited");
	ra.send({ t: "remove", id: cy.id });
	await sleep(150);
	check(rc.closed === 4003, "host removes a player");
	const again = new Line("/v1/rooms/" + made.code, cy);
	await again.wait(m => m.t === "error" && m.why === "removed", "removed player stays out");
	ra.clear();
	ra.send({ t: "start" });
	const first = await ra.wait(m => m.t === "steps", "game starts");
	rb.ws.terminate();
	await ra.wait(m => m.t === "table" && m.players.some((p: any) => p?.id === bob.id && !p.here), "drop noticed");
	const back = new Line("/v1/rooms/" + made.code, bob);
	const sync = await back.wait(m => m.t === "sync", "rejoin mid-game");
	check(sync.seq === first.seq, "rejoin at the same point");
	back.send({ t: "move", seq: sync.seq, type: "play", a: 0, cards: [300, -1, "x"] });
	back.send({ t: "move", seq: 0, type: "bank" });
	back.ws.send("{not json");
	back.ws.send(JSON.stringify([1]));
	await sleep(200);
	check(!back.closed, "bad messages survive");
	const late = new Line("/v1/rooms/" + made.code, await account("Dee"));
	await late.wait(m => m.t === "error" && m.why === "started", "late arrival refused");
	const bad = await room(ann, "poker", 4);
	const worse = await room(ann, "spades", 9);
	check(bad.error && worse.error, "bad rooms refused");
	c.send({ t: "nick", nick: "Cyrus" });
	await c.wait(m => m.t === "me" && m.me.nick === "Cyrus", "rename");
	b.clear(); a.clear();
	b.send({ t: "delete" });
	await a.wait(m => m.t === "me" && !m.friends.some((x: any) => x.id === bob.id), "deleted account leaves friends");
	const ghost = new Line("/v1/me", bob);
	await sleep(300);
	check(ghost.closed && !ghost.log.length, "deleted account cannot return");
	const seek = new Line("/v1/me", ann);
	await seek.wait(m => m.t === "me", "ann again");
	seek.send({ t: "add", code: bob.code });
	await seek.wait(m => m.t === "error" && m.why === "unknown", "deleted code is gone");
	console.log("social checks done");
}

async function clock() {
	const [ann, bob] = await Promise.all([account("Ann"), account("Bob")]);
	const sit = async (limit: number | undefined, kind = "euchre") => {
		const made = await room(ann, kind, 4, {}, limit);
		const a = new Line("/v1/rooms/" + made.code, ann), b = new Line("/v1/rooms/" + made.code, bob);
		await a.wait(m => m.t === "table", "clock seat a");
		await b.wait(m => m.t === "table", "clock seat b");
		return { a, b, code: made.code };
	};
	const odd = await sit(7), plain = await sit(undefined);
	check(odd.a.last("table").limit === 60 && plain.a.last("table").limit === 60, "unknown limits fall back to 60");
	const quick = await sit(15), free = await sit(0);
	check(quick.a.last("table").limit === 15 && free.a.last("table").limit === 0, "limit is shown to the table");
	quick.a.send({ t: "start" });
	free.a.send({ t: "start" });
	const q = await quick.a.wait(m => m.t === "steps", "quick start");
	const f = await free.a.wait(m => m.t === "steps", "free start");
	check(q.due > 21000 && q.due < 27000, "first turn has the limit and deal time, got " + q.due);
	check(f.due === 0, "no countdown when the timer is off");
	const began = Date.now();
	await sleep(q.due - 1500);
	check(quick.a.last("steps").seq === q.seq, "nobody is hurried early");
	const next = await quick.a.wait(m => m.t === "steps" && m.seq > q.seq, "missed turn is played", 5000);
	check(!quick.a.last("table").players.some((p: any) => p?.away), "one missed turn does not mark away");
	check(next.due > 14900 && next.due < 20000, "next turn gets the limit, got " + next.due);
	for (const end = Date.now() + 75000; Date.now() < end && !quick.a.last("table").players.some((p: any) => p?.away); ) await sleep(100);
	check(quick.a.last("table").players.some((p: any) => p?.away), "two missed turns in a row mark away");
	check(free.a.last("steps").seq === f.seq && Date.now() - began > 30000, "timer off waits for the player");
	const seat = new Engine(module);
	seat.setup("euchre", 4, {});
	seat.load(Uint8Array.from(Buffer.from(f.steps.at(-1).s, "base64")));
	const waiting = free.a.last("table").players[seat.turn()];
	const [gone, stays] = waiting.id === ann.id ? [free.a, free.b] : [free.b, free.a];
	stays.clear();
	gone.ws.terminate();
	const dropped = await stays.wait(m => m.t === "table" && m.players.some((p: any) => p && !p.here), "drop seen");
	check(dropped.due > 15000 && dropped.due <= 20000, "a dropped player still has a limit, got " + dropped.due);
	await stays.wait(m => m.t === "steps", "a bot covers the dropped player", 23000);
	console.log("clock checks done");
}

try {
	for (let i = 0; ; ++i) {
		try { if ((await fetch(BASE + "/v1/health")).ok) break; } catch {}
		if (i > 120) throw new Error("server did not start\n" + noise);
		await sleep(250);
	}
	const people = await Promise.all(["Ann", "Bob", "Cy", "Dee"].map(account));
	if (!only) await social();
	if (!only || only === "clock") await clock();
	await match("blackbird", 4, { target: 200 }, people.slice(0, 2));
	await match("spades", 4, { target: 200 }, people);
	await match("hearts", 4, { target: 50 }, people.slice(0, 3));
	await match("euchre", 4, { target: 5 }, people.slice(0, 2));
	await match("rummy", 3, { target: 100 }, people.slice(0, 2));
	await match("shanghai", 4, { deals: 2 }, people.slice(0, 3));
	await match("ten_thousand", 3, { target: 5000 }, people.slice(0, 2));
} catch (e) {
	++failures;
	console.log("FAILED", e);
} finally {
	server?.kill("SIGTERM");
	await sleep(500);
	rmSync(store, { recursive: true });
}
if (/error/i.test(noise)) console.log(noise.slice(0, 2500));
console.log(failures ? `FAILED (${failures})` : "PASSED");
process.exit(failures ? 1 : 0);
