import { DurableObject } from "cloudflare:workers";
import core from "./core.wasm";
import { Engine, type Move } from "./engine";
import { Bucket, LIMITS, type Env } from "./env";
import type { Card } from "./person";
import { clean, tidy } from "./words";

const SEATS: Record<string, [number, number]> = { blackbird: [4, 4], spades: [4, 4], hearts: [4, 4], euchre: [4, 4], rummy: [2, 4], shanghai: [3, 5], ten_thousand: [2, 4] };
const OPTIONS = ["target", "ruleset", "min_bid", "stick_dealer", "bags", "jack_diamonds", "open_first", "moon", "rummy_bonus", "deals", "buys", "opening", "three_farkles", "reshuffle", "buy_penalty"];
const REACTIONS = 12;
const CLOCKS = [0, 15, 30, 60, 90, 120];
const CLOCK = 60;
const DEALING = 7000;
const STEP = 900;
const GONE = 20_000;
const BETWEEN = 25_000;
const EMPTY = 10 * 60_000;
const THOUGHT = 300;
const VOICE_BYTES = 1200;

type Seat = { id: string; nick: string; away: boolean; missed: number };
type Table = { code: string; kind: string; seats: number; options: Record<string, number>; limit: number; host: string; players: (Seat | null)[]; stage: "lobby" | "play" | "between" | "over"; ready: string[]; removed: string[]; seq: number; due: number };
type Tag = { id: string; nick: string; hidden: string[]; muted: string[]; voice: boolean };
type Line = { id: string; nick: string; text: string; at: number };

const base64 = (b: Uint8Array) => btoa(String.fromCharCode(...b));

export class Room extends DurableObject<Env> {
	private kv = this.ctx.storage.kv;
	private engine: Engine | null = null;
	private rates = new Map<string, { move: Bucket; chat: Bucket; voice: Bucket }>();

	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
	}

	private get table(): Table | undefined { return this.kv.get<Table>("table"); }
	private set table(t: Table) { this.kv.put("table", t); }

	open(code: string, host: Card, kind: string, seats: number, wanted: Record<string, unknown>, clock: unknown): boolean {
		if (this.table) return false;
		const range = SEATS[kind];
		if (!range || !Number.isInteger(seats) || seats < range[0] || seats > range[1]) return false;
		const options: Record<string, number> = {};
		for (const k of OPTIONS) if (Number.isInteger(wanted?.[k])) options[k] = Math.max(-100000, Math.min(100000, wanted[k] as number));
		if (kind === "spades") options.blind_nil = 0;
		if (!new Engine(core).setup(kind, seats, options)) return false;
		this.table = { code, kind, seats, options, limit: CLOCKS.includes(clock as number) ? (clock as number) : CLOCK, host: host.id, players: Array(seats).fill(null), stage: "lobby", ready: [], removed: [], seq: 0, due: 0 };
		this.ctx.storage.setAlarm(Date.now() + EMPTY);
		return true;
	}

	holds(id: string): string | null {
		const t = this.table;
		return t && t.players.some(p => p?.id === id) ? t.kind : null;
	}

	async fetch(request: Request): Promise<Response> {
		const who: { card: Card; hidden: string[] } = JSON.parse(decodeURIComponent(request.headers.get("x-who")!));
		let t = this.table;
		const pair = new WebSocketPair();
		const refuse = (why: string) => {
			pair[1].accept();
			pair[1].send(JSON.stringify({ t: "error", why }));
			pair[1].close(4000, why);
			return new Response(null, { status: 101, webSocket: pair[0] });
		};
		if (!t) return refuse("missing");
		if (t.removed.includes(who.card.id)) return refuse("removed");
		let seat = t.players.findIndex(p => p?.id === who.card.id);
		if (seat < 0) {
			if (t.host !== who.card.id && (await this.env.PERSON.get(this.env.PERSON.idFromName(t.host)).blocks(who.card.id))) return refuse("missing");
			t = this.table;
			if (!t) return refuse("missing");
			seat = this.free(t);
			if (seat < 0) return refuse(t.stage === "lobby" ? "full" : "started");
		}
		for (const old of this.sockets(who.card.id)) old.close(4001, "elsewhere");
		t.players[seat] = { id: who.card.id, nick: who.card.nick, away: false, missed: 0 };
		this.table = t;
		this.ctx.acceptWebSocket(pair[1], [who.card.id]);
		const tag: Tag = { id: who.card.id, nick: who.card.nick, hidden: who.hidden, muted: [], voice: false };
		pair[1].serializeAttachment(tag);
		if (t.stage !== "lobby") this.schedule(t);
		this.announce();
		if (t.stage !== "lobby") pair[1].send(JSON.stringify({ t: "sync", seq: t.seq, state: base64(this.live(t).seatState(seat)) }));
		return new Response(null, { status: 101, webSocket: pair[0] });
	}

	private everyoneReady(t: Table): boolean {
		return t.players.every(p => !p || p.away || !this.here(p.id) || t.ready.includes(p.id));
	}

	private free(t: Table): number {
		return t.stage === "lobby" ? t.players.findIndex(p => !p) : -1;
	}

	private tag(ws: WebSocket): Tag { return ws.deserializeAttachment() as Tag; }
	private sockets(id?: string): WebSocket[] { return this.ctx.getWebSockets(id).filter(w => w.readyState === WebSocket.READY_STATE_OPEN); }
	private here(id: string): boolean { return this.sockets(id).length > 0; }

	private send(ws: WebSocket, data: unknown) {
		try { ws.send(JSON.stringify(data)); } catch {}
	}

	private announce() {
		const t = this.table!;
		const players = t.players.map(p => p && { id: p.id, nick: p.nick, away: p.away, here: this.here(p.id), voice: this.sockets(p.id).some(w => this.tag(w).voice) });
		const lobby = { t: "table", code: t.code, kind: t.kind, seats: t.seats, options: t.options, limit: t.limit, host: t.host, stage: t.stage, ready: t.ready, players, due: t.due ? Math.max(0, t.due - Date.now()) : 0 };
		for (const ws of this.sockets()) this.send(ws, { ...lobby, seat: t.players.findIndex(p => p?.id === this.tag(ws).id) });
	}

	private live(t: Table): Engine {
		if (this.engine) return this.engine;
		const e = new Engine(core);
		e.setup(t.kind, t.seats, t.options);
		const saved = this.kv.get<Uint8Array>("game");
		if (!saved || !e.load(saved)) throw new Error("table lost its game");
		return (this.engine = e);
	}

	private bot(t: Table, seat: number): boolean {
		const p = t.players[seat];
		return !p || p.away;
	}

	private advance(t: Table, first: (e: Engine) => boolean): boolean {
		const e = this.live(t);
		const out: { e: unknown[]; s: string }[][] = t.players.map(() => []);
		const record = () => {
			t.players.forEach((p, seat) => {
				if (p) out[seat].push({ e: e.seatEvents(seat), s: base64(e.seatState(seat)) });
			});
			e.clearEvents();
			++t.seq;
		};
		const hand = e.summary().hand;
		const before = t.seq;
		const fresh = t.stage !== "play" || before === 0;
		if (!first(e)) return false;
		record();
		for (let guard = 0; guard < 400; ++guard) {
			const turn = e.turn();
			if (turn < 0 || !this.bot(t, turn)) break;
			if (!e.play(e.think(THOUGHT))) throw new Error("bot move refused");
			record();
		}
		const over = e.summary().over;
		t.stage = over === 2 ? "over" : over === 1 ? "between" : "play";
		t.ready = [];
		this.kv.put("game", e.save());
		const dealt = t.kind !== "ten_thousand" && (fresh || e.summary().hand !== hand);
		this.schedule(t, (dealt ? DEALING : 0) + (t.seq - before - 1) * STEP);
		for (const ws of this.sockets()) {
			const seat = t.players.findIndex(p => p?.id === this.tag(ws).id);
			if (seat >= 0) this.send(ws, { t: "steps", seq: t.seq, steps: out[seat], due: t.due ? t.due - Date.now() : 0 });
		}
		if (over) this.announce();
		return true;
	}

	private schedule(t: Table, shown = 0) {
		const now = Date.now();
		const anyone = this.sockets().length > 0;
		let wait = EMPTY;
		t.due = 0;
		if (anyone && t.stage === "play") {
			const turn = this.live(t).turn();
			const p = t.players[turn];
			const present = p && this.here(p.id);
			if (!present || t.limit) {
				wait = (present ? t.limit * 1000 : GONE) + shown;
				t.due = now + wait;
			}
		} else if (anyone && t.stage === "between" && t.limit) {
			wait = BETWEEN;
			t.due = now + wait;
		}
		this.table = t;
		this.ctx.storage.setAlarm(now + wait);
	}

	async alarm() {
		const t = this.table;
		if (!t) return;
		if (this.sockets().length === 0) return this.ctx.storage.deleteAll();
		if (t.stage === "lobby" || t.stage === "over") return void this.ctx.storage.setAlarm(Date.now() + EMPTY);
		if (!t.due) return void this.ctx.storage.setAlarm(Date.now() + EMPTY);
		if (t.stage === "between") return void this.next(t);
		const turn = this.live(t).turn();
		const p = t.players[turn];
		if (p) {
			p.missed += 1;
			if (p.missed > 1 || !this.here(p.id)) p.away = true;
		}
		this.advance(t, e => e.play(e.think(THOUGHT)));
		this.announce();
	}

	private next(t: Table) {
		this.advance(t, e => {
			e.nextHand();
			return true;
		});
		this.announce();
	}

	async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
		const t = this.table;
		const tag = this.tag(ws);
		if (!t || !tag) return;
		const seat = t.players.findIndex(p => p?.id === tag.id);
		if (seat < 0) return;
		let rate = this.rates.get(tag.id);
		if (!rate) this.rates.set(tag.id, (rate = { move: new Bucket(30, 5), chat: new Bucket(6, 0.7), voice: new Bucket(40, 20) }));
		if (raw instanceof ArrayBuffer) {
			if (tag.voice && raw.byteLength > 0 && raw.byteLength <= VOICE_BYTES && rate.voice.take()) this.relay(seat, tag, new Uint8Array(raw));
			return;
		}
		if (raw.length > 2048) return;
		let m: any;
		try { m = JSON.parse(raw); } catch { return; }
		if (typeof m !== "object" || !m) return;
		if (m.t === "chat" || m.t === "react") {
			if (!rate.chat.take()) return this.send(ws, { t: "error", why: "slow", on: String(m.t).slice(0, 12), seq: Number(m.seq ?? -1) });
		} else if (!rate.move.take()) return this.send(ws, { t: "error", why: "slow", on: String(m.t).slice(0, 12), seq: Number(m.seq ?? -1) });
		const me = t.players[seat]!;
		switch (m.t) {
			case "move": {
				if (t.stage !== "play") return;
				const move: Move = { type: String(m.type), a: Number(m.a ?? 0), cards: Array.isArray(m.cards) ? m.cards : [] };
				const mine = m.seq === t.seq && this.live(t).turn() === seat;
				me.away = false;
				me.missed = 0;
				if (!mine || !this.advance(t, e => e.play(move))) this.send(ws, { t: "sync", seq: t.seq, state: base64(this.live(t).seatState(seat)) });
				return;
			}
			case "back":
				if (!me.away) return;
				me.away = false;
				me.missed = 0;
				this.table = t;
				return this.announce();
			case "sit": {
				if (t.stage !== "lobby" || !Number.isInteger(m.seat) || m.seat < 0 || m.seat >= t.seats) return;
				const swap = t.players[m.seat];
				if (swap && t.host !== tag.id) return;
				t.players[m.seat] = me;
				t.players[seat] = swap;
				this.table = t;
				return this.announce();
			}
			case "start": {
				if (t.host !== tag.id || (t.stage !== "lobby" && t.stage !== "over")) return;
				const e = (this.engine = new Engine(core));
				e.setup(t.kind, t.seats, t.options);
				t.stage = "play";
				t.players.forEach(p => { if (p) p.away = !this.here(p.id); });
				this.advance(t, x => {
					x.start();
					return true;
				});
				return this.announce();
			}
			case "next": {
				if (t.stage !== "between" || t.ready.includes(tag.id)) return;
				t.ready.push(tag.id);
				if (this.everyoneReady(t)) return this.next(t);
				this.table = t;
				return this.announce();
			}
			case "chat": {
				const text = clean(tidy(m.text, LIMITS.chat));
				if (!text) return;
				const line: Line = { id: tag.id, nick: tag.nick, text, at: Date.now() };
				this.kv.put("chat", [...(this.kv.get<Line[]>("chat") ?? []), line].slice(-40));
				return this.spread(tag.id, { t: "chat", id: tag.id, seat, text }, true);
			}
			case "react":
				if (!Number.isInteger(m.r) || m.r < 0 || m.r >= REACTIONS) return;
				return this.spread(tag.id, { t: "react", id: tag.id, seat, r: m.r }, true);
			case "voice":
				if (tag.voice === (m.on === true)) return;
				ws.serializeAttachment({ ...tag, voice: m.on === true });
				return this.announce();
			case "hide":
			case "mute": {
				if (typeof m.id !== "string") return;
				const key = m.t === "hide" ? "hidden" : "muted";
				const rest = tag[key].filter(x => x !== m.id);
				ws.serializeAttachment({ ...tag, [key]: m.on === false ? rest : [...rest, m.id].slice(-60) });
				return;
			}
			case "remove": {
				const at = t.players.findIndex(p => p?.id === m.id);
				if (t.host !== tag.id || at < 0 || m.id === tag.id) return;
				t.removed.push(m.id);
				return this.leave(t, at, 4003, "removed");
			}
			case "leave":
				return this.leave(t, seat, 1000, "left");
			case "report": {
				const about = t.players.find(p => p?.id === m.id) ?? (this.kv.get<Line[]>("chat") ?? []).find(l => l.id === m.id);
				if (!about) return;
				const chat = JSON.stringify((this.kv.get<Line[]>("chat") ?? []).slice(-25));
				await this.env.DIRECTORY.get(this.env.DIRECTORY.idFromName("main")).report({ by: tag.id, about: about.id, room: t.code, reason: tidy(m.reason, 200), chat });
				return this.send(ws, { t: "reported" });
			}
		}
	}

	private spread(from: string, data: unknown, self: boolean) {
		for (const ws of this.sockets()) {
			const to = this.tag(ws);
			if (to.id === from ? self : !to.hidden.includes(from)) this.send(ws, data);
		}
	}

	private relay(seat: number, from: Tag, sound: Uint8Array) {
		const packet = new Uint8Array(sound.length + 1);
		packet[0] = seat;
		packet.set(sound, 1);
		for (const ws of this.sockets()) {
			const to = this.tag(ws);
			if (to.id !== from.id && to.voice && !to.hidden.includes(from.id) && !to.muted.includes(from.id))
				try { ws.send(packet); } catch {}
		}
	}

	private leave(t: Table, seat: number, code: number, why: string) {
		const id = t.players[seat]!.id;
		t.players[seat] = null;
		if (t.host === id) {
			const heir = t.players.find(p => p && this.here(p.id)) ?? t.players.find(p => p);
			if (heir) t.host = heir.id;
		}
		this.table = t;
		for (const ws of this.sockets(id)) ws.close(code, why);
		if (!t.players.some(p => p)) return void this.ctx.storage.deleteAll().then(() => this.ctx.storage.deleteAlarm());
		if (t.stage === "play" && this.live(t).turn() === seat) this.advance(t, e => e.play(e.think(THOUGHT)));
		else if (t.stage === "between" && this.everyoneReady(t)) this.next(t);
		this.announce();
	}

	async webSocketClose(ws: WebSocket) {
		ws.close();
		const t = this.table;
		const tag = this.tag(ws);
		if (!t || !tag || this.here(tag.id)) return;
		const seat = t.players.findIndex(p => p?.id === tag.id);
		if (seat < 0) return;
		if (t.stage === "lobby") {
			t.players[seat] = null;
			if (t.host === tag.id) t.host = t.players.find(p => p && this.here(p.id))?.id ?? t.host;
			this.table = t;
		}
		if (t.stage === "between" && t.players.some(p => p && this.here(p.id)) && this.everyoneReady(t)) return this.next(t);
		this.schedule(t);
		this.announce();
	}
}
