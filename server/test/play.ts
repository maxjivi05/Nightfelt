import { spawn } from "node:child_process";
import { createVerify, generateKeyPairSync } from "node:crypto";
import { createServer } from "node:http";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import WebSocket from "ws";
import { Engine } from "../src/engine.ts";
import { push } from "../src/push.ts";

const PORT = 8799;
const LIVE = process.env.SERVER;
const POST = PORT + 1;
const keys = generateKeyPairSync("rsa", { modulusLength: 2048, publicKeyEncoding: { type: "spki", format: "pem" }, privateKeyEncoding: { type: "pkcs8", format: "pem" } });
const PUSH = { PUSH_PROJECT: "test-project", PUSH_EMAIL: "sender@test.invalid", PUSH_KEY: keys.privateKey.replace(/\n/g, "\\n"), PUSH_TEST: `http://127.0.0.1:${POST}`, FRIENDS_TEST: "2" };
const BASE = LIVE ?? `http://127.0.0.1:${PORT}`;
const module = new WebAssembly.Module(readFileSync(new URL("../src/core.wasm", import.meta.url)));
const store = mkdtempSync(join(tmpdir(), "nightfelt-"));
const server = LIVE ? null : spawn("node_modules/.bin/wrangler", ["dev", "--local", "--port", String(PORT), "--ip", "127.0.0.1", "--persist-to", store, "--log-level", "error", ...Object.entries(PUSH).flatMap(([k, v]) => ["--var", `${k}:${v}`])], { env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" }, stdio: ["ignore", "pipe", "pipe"] });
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
	id: string;
	on: (m: any) => void = () => {};
	constructor(path: string, who: Account, secret = who.secret) {
		this.id = who.id;
		this.ws = new WebSocket(BASE.replace("http", "ws") + path, { headers: { authorization: `Bearer ${who.id}.${secret}` } });
		this.ws.on("message", (d: Buffer, binary: boolean) => {
			if (binary) return void this.voice.push(d);
			if (d.toString() === "pong") return;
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

type Post = { path: string; auth: string; message: any };
const post = { grants: 0, badGrants: 0, expire: false, sent: [] as Post[] };
const office = createServer((request, reply) => {
	let text = "";
	request.on("data", d => (text += d));
	request.on("end", () => {
		const answer = (status: number, data: unknown) => {
			reply.writeHead(status, { "content-type": "application/json" });
			reply.end(JSON.stringify(data));
		};
		if (request.url === "/token") {
			const [head, claim, signature] = (new URLSearchParams(text).get("assertion") ?? "..").split(".");
			const said = JSON.parse(Buffer.from(claim, "base64url").toString());
			const good = createVerify("RSA-SHA256").update(`${head}.${claim}`).verify(keys.publicKey, signature, "base64url") && said.iss === PUSH.PUSH_EMAIL && said.aud === "https://oauth2.googleapis.com/token";
			if (!good) ++post.badGrants;
			return good ? answer(200, { access_token: `grant-${++post.grants}`, expires_in: 3600 }) : answer(400, { error: "invalid_grant" });
		}
		const auth = request.headers.authorization ?? "";
		if (post.expire && auth === `Bearer grant-${post.grants}`) {
			post.expire = false;
			return answer(401, { error: { code: 401, status: "UNAUTHENTICATED" } });
		}
		const { message } = JSON.parse(text);
		post.sent.push({ path: request.url ?? "", auth, message });
		const fail = (code: number, status: string, details: unknown[] = []) => answer(code, { error: { code, status, details } });
		const fcm = (errorCode: string) => [{ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode }];
		if (message.token.startsWith("gone")) return fail(404, "NOT_FOUND", fcm("UNREGISTERED"));
		if (message.token.startsWith("moved")) return fail(403, "PERMISSION_DENIED", fcm("SENDER_ID_MISMATCH"));
		if (message.token.startsWith("broken")) return fail(400, "INVALID_ARGUMENT", [{ "@type": "type.googleapis.com/google.rpc.BadRequest", fieldViolations: [{ field: "message.token" }] }, ...fcm("INVALID_ARGUMENT")]);
		if (message.token.startsWith("lost")) return fail(404, "NOT_FOUND");
		if (message.token.startsWith("busy")) return fail(503, "UNAVAILABLE", fcm("UNAVAILABLE"));
		answer(200, { name: "projects/test-project/messages/1" });
	});
});

async function alerts() {
	const env = PUSH as any, note = { title: "Ann", body: "hello", room: "ACDEF", kind: "hearts" };
	check((await push({} as any, "good", note)) === "off", "push is off without secrets");
	for (const [device, wanted] of [["good", "sent"], ["gone", "gone"], ["moved", "gone"], ["broken", "gone"], ["lost", "failed"], ["busy", "failed"]])
		check((await push(env, device, note)) === wanted, `push to a ${device} device is ${wanted}`);
	check(post.grants === 1 && !post.badGrants, "one signed grant is reused, got " + post.grants);
	post.expire = true;
	check((await push(env, "good", note)) === "sent" && post.grants === 2, "an expired grant is renewed");
	check((await push({ ...env, PUSH_TEST: "http://127.0.0.1:1" }, "good", note)) === "failed", "an unreachable service fails");

	const [ann, bob, cy, dee] = await Promise.all([account("Ann"), account("Bob"), account("Cy"), account("Dee")]);
	const a = new Line("/v1/me", ann), c = new Line("/v1/me", cy);
	let d = new Line("/v1/me", dee);
	await d.wait(m => m.t === "me", "dee connects");
	let b = new Line("/v1/me", bob);
	for (const l of [a, b, c]) await l.wait(m => m.t === "me", "profile");
	b.send({ t: "add", code: dee.code });
	await d.wait(m => m.t === "me" && m.asks.some((x: any) => x.id === bob.id), "bob asks dee");
	for (const l of [a, c]) l.send({ t: "add", code: bob.code });
	for (const who of [ann, cy]) {
		await b.wait(m => m.t === "me" && m.asks.some((x: any) => x.id === who.id), "request");
		b.send({ t: "accept", id: who.id });
	}
	for (const l of [a, c]) await l.wait(m => m.t === "me" && m.friends.some((x: any) => x.id === bob.id), "friends");
	d.send({ t: "accept", id: bob.id });
	await d.wait(m => m.t === "error" && m.on === "accept" && m.why === "full", "cannot join a full friends list");
	d.send({ t: "refuse", id: bob.id });
	d.send({ t: "add", code: bob.code });
	await b.wait(m => m.t === "me" && m.asks.some((x: any) => x.id === dee.id), "dee asks bob");
	b.send({ t: "accept", id: dee.id });
	await b.wait(m => m.t === "error" && m.on === "accept" && m.why === "full", "a full friends list cannot accept");
	check(b.last("me").friends.length === 2 && b.last("me").asks.length === 1 && !d.last("me").friends.length, "a refused accept changes nothing");
	d.send({ t: "add", code: ann.code });
	await a.wait(m => m.t === "me" && m.asks.some((x: any) => x.id === dee.id), "dee asks ann");
	a.send({ t: "accept", id: dee.id });
	await d.wait(m => m.t === "me" && m.friends.some((x: any) => x.id === ann.id), "dee and ann are friends");
	const away = async (...messages: unknown[]) => {
		if (b.closed) b = new Line("/v1/me", bob);
		await b.wait(m => m.t === "me", "bob connects");
		for (const m of messages) b.send(m);
		await sleep(150);
		b.ws.close(1000);
		await sleep(250);
	};
	const rooms: Line[] = [];
	const invite = async (from: Line, who: Account, code?: string) => {
		if (!code) {
			code = (await room(who, "hearts", 4)).code as string;
			rooms.push(new Line("/v1/rooms/" + code, who));
			await rooms.at(-1)!.wait(m => m.t === "table", "host sits");
		}
		from.clear();
		from.send({ t: "invite", id: bob.id, room: code });
		return { how: (await from.wait(m => m.t === "invited", "invite answer", 10_000)).how, code };
	};
	post.sent = [];
	await away();
	check((await invite(a, ann)).how === "away" && !post.sent.length, "no device means no push");
	await away({ t: "push", device: "good-1" }, { t: "quiet", on: true });
	check((await invite(a, ann)).how === "away" && !post.sent.length, "quiet means no push");
	await away({ t: "quiet", on: false }, { t: "push", device: "busy-1" });
	check((await invite(a, ann)).how === "away" && post.sent.length === 1, "a failed push reads as away");
	await away({ t: "push", device: "gone-1" });
	check((await invite(a, ann)).how === "away" && post.sent.length === 2, "a dead device reads as away");
	check((await invite(a, ann)).how === "away" && post.sent.length === 2, "a dead device is forgotten");
	await away({ t: "push", device: "bad device\n" });
	check((await invite(a, ann)).how === "away" && post.sent.length === 2, "a malformed device is refused");
	await away({ t: "push", device: "good-1" });
	post.sent = [];
	const first = await invite(a, ann);
	const { path, message } = post.sent[0] ?? { path: "", message: {} };
	check(first.how === "sent" && post.sent.length === 1, "a closed app gets a push, got " + first.how);
	check(path === "/v1/projects/test-project/messages:send" && message.token === "good-1", "push address");
	check(message.notification?.title === "Ann" && message.data?.room === first.code && message.data?.kind === "hearts", "push contents");
	check(message.android?.notification.tag === first.code && message.android?.collapse_key === first.code && message.android?.notification.channel_id === "invites" && message.android?.ttl === "600s", "one notification per table");
	check((await invite(a, ann, first.code)).how === "sent" && post.sent.length === 1, "repeating an invite does not push again");
	for (let i = 0; i < 2; ++i) check((await invite(a, ann)).how === "sent", "invites below the limit are pushed");
	check((await invite(a, ann)).how === "away" && post.sent.length === 3, "one friend is rate limited, got " + post.sent.length);
	check((await invite(c, cy)).how === "sent" && post.sent.length === 4, "other friends still get through");
	b = new Line("/v1/me", bob);
	const kept = await b.wait(m => m.t === "me", "bob returns");
	check(kept.invites?.length > 0 && !("push" in kept), "invites wait in the app");
	check((await invite(c, cy)).how === "shown" && post.sent.length === 4, "an open app is not pushed");
	b.send({ t: "block", id: cy.id });
	await b.wait(m => m.t === "me" && m.blocked.some((x: any) => x.id === cy.id), "bob blocks cy");
	await away();
	c.clear();
	c.send({ t: "invite", id: bob.id, room: rooms.at(-1)!.last("table").code });
	await c.wait(m => m.t === "error" && m.on === "invite" && m.why === "unknown", "a blocked friend cannot invite");
	check(post.sent.length === 4, "a blocked friend never pushes");
	const hall = rooms[0].last("table").code;
	const ask = async () => {
		a.clear();
		a.send({ t: "invite", id: dee.id, room: hall });
		return (await a.wait(m => m.t === "invited" && m.id === dee.id, "answer about dee")).how;
	};
	d.ws.pause();
	d = new Line("/v1/me", dee);
	await d.wait(m => m.t === "me", "dee reconnects over a dead socket");
	d.send({ t: "push", device: "good-2" });
	check((await ask()) === "shown", "a leftover socket does not break the invite");
	await d.wait(m => m.t === "invite", "the new socket gets the invite");
	a.clear();
	d.ws.terminate();
	await a.wait(m => m.t === "presence" && m.id === dee.id && !m.online, "a leftover socket does not keep dee online");
	d = new Line("/v1/me", dee);
	await d.wait(m => m.t === "me", "dee is back");
	d.ws.pause();
	await sleep(42_000);
	const before = post.sent.length;
	check((await ask()) === "sent" && post.sent.length === before + 1 && post.sent.at(-1)!.message.token === "good-2", "a silent socket is pushed");
	d.ws.resume();
	d.ws.send("ping");
	await sleep(200);
	check((await ask()) === "shown", "an answering socket is online");
	await away({ t: "delete" });
	for (const l of [a, c, d, ...rooms]) l.ws.close();
	console.log("push checks done");
}

async function seats() {
	const [ann, bob, cy, dee, eve] = await Promise.all(["Ann", "Bob", "Cy", "Dee", "Eve"].map(account));
	const open = async (kind: string, limit = 0) => {
		const { code } = await room(ann, kind, 4, {}, limit);
		const join = async (who: Account) => {
			const line = new Line(`/v1/rooms/${code}?pick=1`, who);
			const first = await line.wait(m => m.t === "table", who.nick + " arrives");
			if (first.stage !== "lobby") await line.wait(m => m.t === "sync", who.nick + " sees the game");
			return line;
		};
		return { code, join };
	};
	const at = (line: Line) => line.last("table").seat;
	const asks = async (line: Line, m: any) => {
		line.log = line.log.filter(x => x.t !== "denied" && x.t !== "sync");
		const me = [ann, bob, cy, dee, eve].find(p => p.id === line.id)!.id;
		const done = () => {
			const now = line.last("table");
			if (line.last("denied")) return true;
			if (m.t === "sit") return now.seat === m.seat || now.moves[me] === m.seat;
			if (m.t === "stand") return now.seat === -1;
			return m.t === "stay" && now.moves[me] === undefined;
		};
		line.send(m);
		for (const end = Date.now() + 4000; Date.now() < end && !done(); ) await sleep(5);
		check(done(), `an answer to ${JSON.stringify(m)}`);
		if (m.t !== "stay" && !line.last("denied") && line.last("table").stage !== "lobby" && line.last("table").moves[me] === undefined) await line.wait(x => x.t === "sync", "the new view");
		await sleep(60);
		return line.last("denied")?.why;
	};
	const t = await open("hearts");
	const a = await t.join(ann), b = await t.join(bob);
	check(at(a) === 0, "the host starts in the first seat");
	check(at(b) === -1 && a.last("table").watching.length === 1, "a guest stands until picking a seat");
	check(!(await asks(b, { t: "sit", seat: 2 })) && at(b) === 2 && !a.last("table").watching.length, "a guest picks the seat across");
	check((await asks(a, { t: "sit", seat: 2 })) === "taken" && at(a) === 0 && at(b) === 2, "a person keeps the seat, even from the host");
	b.send({ t: "sit", seat: 9 });
	await asks(b, { t: "sit", seat: 1 });
	check(at(b) === 1, "an empty seat is free to take in the lobby");
	await asks(b, { t: "stand" });
	check(at(b) === -1, "a player can stand up");
	await asks(a, { t: "sit", seat: 1 });
	check(at(a) === 1, "the seat they left can be taken");
	await asks(b, { t: "sit", seat: 3 });
	b.ws.terminate();
	await sleep(200);
	const b2 = await t.join(bob);
	check(at(b2) === 3, "a dropped guest gets the same seat back");
	await asks(a, { t: "stand" });
	await asks(b2, { t: "stand" });
	check((await asks(a, { t: "start" })) === "nobody", "a table with nobody seated cannot start");
	await asks(a, { t: "sit", seat: 0 });
	await asks(b2, { t: "sit", seat: 2 });
	a.send({ t: "start" });
	const start = await a.wait(m => m.t === "steps", "the game starts");

	const c = await t.join(cy);
	const view = await c.wait(m => m.t === "sync", "a late guest watches");
	check(at(c) === -1 && view.seq === start.seq, "a watcher sees the same point in the game");
	await asks(a, { t: "sit", seat: 1 });
	check(at(a) === 0 && a.last("table").moves[ann.id] === 1, "a player who has seen cards waits for the next hand");
	check((await asks(c, { t: "sit", seat: 1 })) === "taken", "a promised seat is not given away");
	await asks(a, { t: "stay" });
	check(!Object.keys(a.last("table").moves).length, "a player can change their mind");
	await asks(a, { t: "sit", seat: 3 });
	await asks(c, { t: "sit", seat: 1 });
	check(at(c) === 1 && c.last("sync"), "a fresh watcher takes over from the computer at once");
	await asks(b2, { t: "stand" });
	await asks(b2, { t: "sit", seat: 0 });
	check((await asks(b2, { t: "sit", seat: 0 })) === "taken" && at(b2) === -1, "nobody can take a seat with a person in it");
	const d = await t.join(dee);
	await asks(d, { t: "sit", seat: 2 });
	check(at(d) === 2, "someone else can take the seat of a player who stood up");
	const e = await t.join(eve);
	e.ws.close();
	const b3 = await (async () => { b2.ws.terminate(); await sleep(200); return t.join(bob); })();
	check(b3.last("table").seen === 2, "rejoining does not forget which hand was seen");
	check(b3.last("sync"), "a player who stood up goes on watching");

	const engines = new Map<Line, Engine>();
	const lines = [a, c, d];
	const drive = async (until: () => boolean, ms = 40000) => {
		for (const end = Date.now() + ms; Date.now() < end && !until(); await sleep(10))
			for (const l of lines) {
				const now = l.log.findLast(m => m.t === "steps" || m.t === "sync");
				if (!now || (l as any).sent === now.seq || at(l) < 0) continue;
				let g = engines.get(l);
				if (!g) engines.set(l, (g = new Engine(module))), g.setup("hearts", 4, {});
				check(g.load(Uint8Array.from(Buffer.from(now.state ?? now.steps.at(-1).s, "base64"))), "a seat state loads");
				if (g.turn() !== at(l)) continue;
				(l as any).sent = now.seq;
				l.send({ t: "move", seq: now.seq, ...g.think(20) });
			}
		check(until(), "the hand goes on");
	};
	b3.clear();
	await drive(() => a.last("table").stage === "between");
	check(at(a) === 0, "a waiting player finishes the hand");
	const seen = b3.log.filter(m => m.t === "steps").flatMap(m => m.steps);
	check(seen.length > 20 && seen.every((s: any) => s.e.every((x: any) => x.t !== 0 || x.c.every((k: number) => k === -1))), "a watcher follows without seeing hands");
	for (const l of lines) l.send({ t: "next" });
	await a.wait(m => m.t === "table" && m.seat === 3, "the player moves with the next hand");
	check(!Object.keys(a.last("table").moves).length && a.last("table").players[0] === null, "the old seat is free again");
	await b3.wait(m => m.t === "table" && m.stage === "play" && m.seen === -1, "a new hand forgets what was seen");
	await asks(b3, { t: "sit", seat: 0 });
	check(at(b3) === 0, "a full table again");
	const e2 = await t.join(eve);
	check(at(e2) === -1 && e2.last("sync") && a.last("table").watching.length === 1, "a full table can be watched");
	for (const s of [0, 1, 2, 3]) check((await asks(e2, { t: "sit", seat: s })) === "taken", "no seat for a watcher at a full table");
	e2.send({ t: "chat", text: "hello table" });
	await a.wait(m => m.t === "chat" && m.seat === -1 && m.text === "hello table", "a watcher can chat");
	e2.send({ t: "react", r: 1 });
	e2.send({ t: "move", seq: a.last("steps").seq, type: "play", cards: [1] });
	await sleep(150);
	check(!a.last("react") && !e2.closed, "a watcher cannot play");
	a.send({ t: "remove", id: eve.id });
	await sleep(150);
	check(e2.closed === 4003 && !a.last("table").watching.length, "the host can remove a watcher");

	const solo = await open("euchre");
	const s = await solo.join(ann), w = await solo.join(bob);
	s.send({ t: "start" });
	await w.wait(m => m.t === "steps", "a guest without a seat watches the start");
	await asks(s, { t: "stand" });
	const paused = w.last("table");
	await sleep(400);
	check(w.last("table").players.every((p: any) => !p) && paused.stage === "play" && !w.closed, "an empty table waits");
	await asks(w, { t: "sit", seat: 2 });
	check(at(w) === 2 && w.last("sync"), "the game goes on when someone sits down");
	await asks(s, { t: "sit", seat: 1 });
	check(at(s) === -1 && s.last("table").moves[ann.id] === 1, "standing up is no way to see a second hand");
	s.send({ t: "leave" });
	await sleep(200);
	check(w.last("table").host === bob.id && !Object.keys(w.last("table").moves).length, "leaving gives up the promise and the host role");

	const dice = await open("ten_thousand");
	const x = await dice.join(ann);
	x.send({ t: "start" });
	await x.wait(m => m.t === "steps", "dice start");
	await asks(x, { t: "sit", seat: 2 });
	check(at(x) === 2 && x.last("sync"), "dice have no secrets, so moving is instant");
	for (const l of [a, b3, c, d, w, x]) l.ws.close();
	console.log("seat checks done");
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
	if (!LIVE) await new Promise<void>(r => office.listen(POST, "127.0.0.1", r));
	for (let i = 0; ; ++i) {
		try { if ((await fetch(BASE + "/v1/health")).ok) break; } catch {}
		if (i > 120) throw new Error("server did not start\n" + noise);
		await sleep(250);
	}
	const people = await Promise.all(["Ann", "Bob", "Cy", "Dee"].map(account));
	if (!only) await social();
	if (!LIVE && (!only || only === "push")) await alerts();
	if (!only || only === "seats") await seats();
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
	office.close();
	await sleep(500);
	rmSync(store, { recursive: true });
}
if (/error/i.test(noise)) console.log(noise.slice(0, 2500));
console.log(failures ? `FAILED (${failures})` : "PASSED");
process.exit(failures ? 1 : 0);
