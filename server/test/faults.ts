import { spawn } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import WebSocket from "ws";
import { Engine } from "../src/engine.ts";

const PORT = 8796;
const BASE = `http://127.0.0.1:${PORT}`;
const module = new WebAssembly.Module(readFileSync(new URL("../src/core.wasm", import.meta.url)));
const store = mkdtempSync(join(tmpdir(), "nightfelt-faults-"));
const server = spawn("node_modules/.bin/wrangler", ["dev", "--local", "--port", String(PORT), "--ip", "127.0.0.1", "--persist-to", store, "--log-level", "error"], { env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" }, stdio: ["ignore", "pipe", "pipe"] });
let noise = "";
server.stdout.on("data", d => (noise += d));
server.stderr.on("data", d => (noise += d));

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
	closed = 0;
	who: Account;
	constructor(path: string, who: Account) {
		this.who = who;
		this.ws = new WebSocket(BASE.replace("http", "ws") + path, { headers: { authorization: `Bearer ${who.id}.${who.secret}` } });
		this.ws.on("message", (d: Buffer, binary: boolean) => { if (!binary) this.log.push(JSON.parse(d.toString())); });
		this.ws.on("close", c => (this.closed = c));
		this.ws.on("error", () => (this.closed ||= -1));
	}
	send(m: unknown) { this.ws.send(JSON.stringify(m)); }
	async wait(test: (m: any) => boolean, what: string, ms = 5000): Promise<any> {
		for (const end = Date.now() + ms; Date.now() < end; await sleep(5)) {
			const m = this.log.find(test);
			if (m) return m;
		}
		check(false, "no reply: " + what);
		return {};
	}
	last(t: string) { return this.log.findLast(m => m.t === t); }
	all(t: string) { return this.log.filter(m => m.t === t); }
	player() { return this.last("table").players.find((p: any) => p?.id === this.who.id); }
	clear() { this.log = []; }
}

let sources = 0;
const signup = (nick: string, source: string) => fetch(BASE + "/v1/account", { method: "POST", headers: { "cf-connecting-ip": source }, body: JSON.stringify({ nick }) });
const account = async (nick: string): Promise<Account> => (await signup(nick, "test" + (sources++ >> 3))).json() as any;
const room = async (who: Account, kind: string, seats: number, options = {}, limit?: number): Promise<string> => ((await (await fetch(BASE + "/v1/rooms", { method: "POST", headers: { authorization: `Bearer ${who.id}.${who.secret}` }, body: JSON.stringify({ kind, seats, options, limit }) })).json()) as any).code;
const sit = async (code: string, who: Account) => {
	const line = new Line("/v1/rooms/" + code, who);
	await line.wait(m => m.t === "table" || m.t === "error", "seat for " + who.nick);
	return line;
};
const table = async (names: string[], kind: string, seats: number, options = {}, limit?: number) => {
	const people = await Promise.all(names.map(account));
	const code = await room(people[0], kind, seats, options, limit);
	const lines: Line[] = [];
	for (const p of people) lines.push(await sit(code, p));
	return { code, people, lines };
};
const start = async (lines: Line[]) => {
	lines[0].send({ t: "start" });
	for (const l of lines) await l.wait(m => m.t === "table" && m.stage === "play", "start");
};
const newest = (l: Line) => l.log.findLast(m => m.t === "steps" || m.t === "sync");
const turn = (l: Line) => {
	const t = l.last("table");
	const engine = new Engine(module);
	engine.setup(t.kind, t.seats, t.options);
	const m = newest(l);
	check(engine.load(Uint8Array.from(Buffer.from(m.t === "sync" ? m.state : m.steps.at(-1).s, "base64"))), "state loads");
	return { engine, seat: engine.turn(), seq: m.seq };
};
const play = (l: Line) => {
	const { engine, seat, seq } = turn(l);
	if (seat !== l.last("table").seat) return false;
	l.send({ t: "move", seq, ...engine.think(40) });
	return true;
};

const tests: Record<string, () => Promise<void>> = {
	async seats() {
		for (let round = 0; round < 4; ++round) {
			const { code, lines: [ann] } = await table(["Ann"], "hearts", 4);
			const bob = await account("Bob");
			const many = [...Array(24)].map(() => new Line("/v1/rooms/" + code, bob));
			await sleep(700);
			check(ann.last("table").players.filter((p: any) => p?.id === bob.id).length === 1, "one seat for one account");
			for (const l of many) l.ws.terminate();
			ann.send({ t: "leave" });
		}
	},
	async host() {
		const ann = await account("Ann");
		const code = await room(ann, "euchre", 4);
		const first = await sit(code, ann);
		first.ws.terminate();
		await sleep(300);
		const bob = await sit(code, await account("Bob"));
		check(bob.last("table").host === bob.who.id, "a guest at a deserted lobby becomes host");
		const back = await sit(code, ann);
		check(back.last("table").host === bob.who.id, "the old host does not take it back");
		await start([bob, back]);
		check(bob.last("table").stage === "play", "the new host can start");

		const over = await table(["Cy", "Dee"], "ten_thousand", 2, { target: 500, opening: 0 }, 15);
		await start(over.lines);
		over.lines[0].ws.terminate();
		const [, dee] = over.lines;
		for (const end = Date.now() + 90_000; Date.now() < end && dee.last("table").stage !== "over"; await sleep(120)) play(dee);
		check(dee.last("table").stage === "over" && dee.last("table").host === dee.who.id, "a present player is host when the match ends");
		dee.send({ t: "start" });
		await sleep(500);
		check(dee.last("table").stage === "play", "the match can be played again");
	},
	async clock() {
		const { code, people, lines: [ann, bob] } = await table(["Ann", "Bob"], "hearts", 4, {}, 15);
		await start([ann, bob]);
		const began = Date.now();
		let guest = bob;
		let due = ann.last("table").due;
		for (let i = 0; i < 3; ++i) {
			await sleep(3000);
			guest.ws.terminate();
			await sleep(200);
			guest = await sit(code, people[1]);
			const now = ann.last("table").due;
			check(now < due - 2500, `joins leave the clock running, ${due} then ${now}`);
			due = now;
		}
		await ann.wait(m => m.t === "steps" && m.seq > 1, "the turn still lapses", 16_000);
		check(Date.now() - began < 24_500, "the turn lapsed on time");
		await sleep(100);
		check(ann.last("table").due > 14_000, "the next turn has a full limit, got " + ann.last("table").due);

		const own = await table(["Cy", "Dee"], "hearts", 4, {}, 60);
		await start(own.lines);
		await sleep(3000);
		own.lines[0].ws.terminate();
		const [, dee] = own.lines;
		const gone = await dee.wait(m => m.t === "table" && m.players.some((p: any) => p?.id === own.people[0].id && !p.here), "drop seen");
		check(gone.due > 19_000 && gone.due <= 20_000, "a dropped player gets the short limit, got " + gone.due);
		await sleep(2000);
		const again = await sit(own.code, own.people[0]);
		check(again.last("table").due > 57_000 && again.last("table").due < 63_000, "and the rest of the old one when back, got " + again.last("table").due);
		check(play(again), "their turn");
		await dee.wait(m => m.t === "steps" && m.seq > 1, "move after returning");
		check(turn(dee).seat !== 0, "the turn moved on");
	},
	async leaver() {
		const { code, people, lines: [ann, bob] } = await table(["Ann", "Bob"], "hearts", 4, {}, 15);
		await start([ann, bob]);
		ann.ws.terminate();
		await sleep(300);
		bob.send({ t: "leave" });
		await sleep(27_000);
		const back = await sit(code, people[0]);
		check(back.last("table")?.stage === "play" && back.last("sync"), "the table waits for a dropped player");
		check(back.last("table")?.due > 14_000, "a returning player alone has a full limit");
	},
	async pause() {
		const { lines: [ann] } = await table(["Ann"], "hearts", 4, {}, 15);
		await start([ann]);
		await ann.wait(m => m.t === "table" && m.players[0].away, "two missed turns mark away", 60_000);
		await sleep(300);
		const paused = ann.last("table"), seq = newest(ann).seq;
		check(paused.stage === "play" && paused.due === 0, "a pause has no countdown, got " + paused.due);
		check(turn(ann).seat === 0, "the pause keeps the player's turn");
		await sleep(28_000);
		check(newest(ann).seq === seq && ann.last("table").stage === "play", "nothing is played during a pause");
		ann.clear();
		ann.send({ t: "back" });
		await ann.wait(m => m.t === "sync", "the turn is offered again");
		check(!ann.player().away && ann.last("table").due > 14_000 && ann.last("sync").seq === seq, "back resumes with a full limit");
		check(ann.log.findIndex(m => m.t === "table") < ann.log.findIndex(m => m.t === "sync"), "the table comes before the turn");
		check(play(ann), "the turn is theirs");
		await ann.wait(m => m.t === "steps" && m.seq > seq, "play goes on");
	},
	async pausedPair() {
		const { code, people, lines: [ann, bob] } = await table(["Ann", "Bob"], "hearts", 4, {}, 15);
		await start([ann, bob]);
		await ann.wait(m => m.t === "table" && m.players[0].away && m.players[1].away, "both are away", 110_000);
		await sleep(200);
		const seq = newest(ann).seq;
		check(ann.last("table").due === 0, "both away is a pause");
		const holder = turn(ann).seat;
		const other = holder === 0 ? bob : ann;
		other.send({ t: "back" });
		await sleep(700);
		check(newest(other).seq > seq && turn(other).seat === (holder ^ 1), "the bot covers the one still away");
		check(other.last("table").due > 14_000, "the returning player has a full limit");
		(holder === 0 ? ann : bob).ws.terminate();
		await sleep(200);
		const rejoin = await sit(code, people[holder]);
		check(!rejoin.player().away, "a reconnect ends being away");
	},
	async alone() {
		const { lines: [ann] } = await table(["Ann"], "euchre", 4, { target: 5 }, 15);
		await start([ann]);
		for (const end = Date.now() + 40_000; Date.now() < end && ann.last("table").stage !== "over"; await sleep(80)) {
			const t = ann.last("table");
			if (t.stage === "between" && !t.ready.includes(ann.who.id)) ann.send({ t: "next" });
			else if (t.stage === "play") play(ann);
		}
		check(ann.last("table").stage === "over", "one active player finishes a match");
		check(!ann.all("table").some(m => m.players[0].away), "and is never marked away");
	},
	async blocks() {
		const ann = await account("Ann"), bob = await account("Bob");
		const me = new Line("/v1/me", ann);
		await me.wait(m => m.t === "me", "profile");
		const code = await room(ann, "hearts", 4);
		const line = await sit(code, ann), guest = await sit(code, bob);
		for (let i = 0; i < 20; ++i) line.send({ t: "hide", id: i.toString(16).padStart(32, "0") });
		line.send({ t: "hide", id: bob.id });
		line.send({ t: "hide", id: "x".repeat(1500) });
		await sleep(300);
		guest.send({ t: "chat", text: "one" });
		await guest.wait(m => m.t === "chat", "own chat");
		await sleep(100);
		check(!line.last("chat"), "a hidden player is not heard");
		await sleep(3500);
		line.send({ t: "hide", id: bob.id, on: false });
		await sleep(100);
		guest.send({ t: "chat", text: "two" });
		check((await line.wait(m => m.t === "chat", "chat after showing again")).text === "two", "showing again works");
		let n = 0;
		for (; n < 500; ) {
			const batch = await Promise.all([...Array(Math.min(10, 500 - n))].map(() => account("x")));
			for (const p of batch) me.send({ t: "block", id: p.id });
			n += batch.length;
			await sleep(5100);
		}
		await sleep(500);
		const size = me.last("me").blocked.length;
		check(size >= 490, "many blocks, got " + size);
		const again = await sit(await room(ann, "hearts", 4), ann);
		check(again.last("table")?.seat === 0 && !again.closed, "a long block list can still sit down");
	},
	async reports() {
		const { lines: [ann, bob, cy] } = await table(["Ann", "Bob", "Cy"], "hearts", 4);
		for (let i = 0; i < 12; ++i) ann.send({ t: "report", id: i % 2 ? bob.who.id : cy.who.id, reason: "rude" });
		await sleep(600);
		check(ann.all("reported").length === 12 && !ann.closed, "every report is answered");
	},
	async signups() {
		const codes = await Promise.all([...Array(25)].map(() => signup("Eve", "flood").then(r => r.status)));
		check(codes.filter(c => c === 200).length === 20 && codes.filter(c => c === 429).length === 5, "20 sign-ups an hour, got " + codes.filter(c => c === 200).length);
		check((await signup("Eve", "elsewhere")).status === 200, "other addresses are unaffected");
	},
};

const stored = (query: string): any[] =>
	readdirSync(store, { recursive: true, encoding: "utf8" }).filter(f => f.endsWith(".sqlite")).flatMap(f => {
		const db = new DatabaseSync(join(store, f));
		try {
			return db.prepare("SELECT 1 FROM sqlite_master WHERE name = 'signups'").all().length ? db.prepare(query).all() : [];
		} finally {
			db.close();
		}
	});

const only = process.argv.slice(2);
try {
	for (let i = 0; ; ++i) {
		try { if ((await fetch(BASE + "/v1/health")).ok) break; } catch {}
		if (i > 120) throw new Error("server did not start\n" + noise);
		await sleep(250);
	}
	await Promise.all(Object.entries(tests).filter(([name]) => (only.length ? only.includes(name) : true)).map(async ([name, run]) => {
		await run();
		console.log(name, "done");
	}));
} catch (e) {
	++failures;
	console.log("FAILED", e);
} finally {
	server.kill("SIGTERM");
	await sleep(500);
	if (!only.length || only.includes("reports")) {
		const kept = stored("SELECT COUNT(*) AS n FROM reports GROUP BY by_id, about, room");
		check(kept.length === 2 && kept.every(r => r.n === 1), "one report is kept per person and table, got " + JSON.stringify(kept));
	}
	if (!only.length || only.includes("signups")) check(stored("SELECT source FROM signups").length >= 21, "sign-ups survive a restart");
	rmSync(store, { recursive: true });
}
if (/uncaught|error/i.test(noise)) {
	++failures;
	console.log(noise.slice(0, 2500));
}
console.log(failures ? `FAILED (${failures})` : "PASSED");
process.exit(failures ? 1 : 0);
