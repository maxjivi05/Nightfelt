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
const NOBODY = -1;
const HIDDEN = 600;
const MUTED = 60;
const WATCHERS = 12;
const ACCOUNT = /^[0-9a-f]{32}$/;

type Seat = { id: string; nick: string; away: boolean; missed: number };
type Table = { code: string; kind: string; seats: number; options: Record<string, number>; limit: number; host: string; players: (Seat | null)[]; stage: "lobby" | "play" | "between" | "over"; ready: string[]; removed: string[]; seq: number; due: number; until?: number; gone?: number; last?: Record<string, number>; moves?: Record<string, number>; seen?: Record<string, number> };
type Tag = { id: string; nick: string; muted: string[]; voice: boolean };
type Line = { id: string; nick: string; text: string; at: number };

const base64 = (b: Uint8Array) => btoa(String.fromCharCode(...b));

export class Room extends DurableObject<Env> {
	private kv = this.ctx.storage.kv;
	private engine: Engine | null = null;
	private rates = new Map<string, { move: Bucket; chat: Bucket; voice: Bucket }>();
	private hidden = new Map<string, Set<string>>();
	private reported = new Set<string>();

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
		this.table = { code, kind, seats, options, limit: CLOCKS.includes(clock as number) ? (clock as number) : CLOCK, host: host.id, players: Array(seats).fill(null), stage: "lobby", ready: [], removed: [], seq: 0, due: 0, last: { [host.id]: 0 }, moves: {}, seen: {} };
		this.ctx.storage.setAlarm(Date.now() + EMPTY);
		return true;
	}

	holds(id: string): string | null {
		const t = this.table;
		return t && (t.players.some(p => p?.id === id) || this.here(id)) ? t.kind : null;
	}

	async fetch(request: Request): Promise<Response> {
		const who: { card: Card; hidden: string[] } = JSON.parse(decodeURIComponent(request.headers.get("x-who")!));
		const picks = new URL(request.url).searchParams.has("pick");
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
		const sitting = () => t!.players.findIndex(p => p?.id === who.card.id);
		let seat = sitting();
		if (seat < 0) {
			if (t.host !== who.card.id && (await this.env.PERSON.get(this.env.PERSON.idFromName(t.host)).blocks(who.card.id))) return refuse("missing");
			t = this.table;
			if (!t) return refuse("missing");
			if (t.removed.includes(who.card.id)) return refuse("removed");
			seat = sitting();
			if (seat < 0) seat = picks ? this.kept(t, who.card.id) : this.free(t);
			if (seat < 0 && !picks) return refuse(t.stage === "lobby" ? "full" : "started");
			if (seat < 0 && !this.here(who.card.id) && this.watchers(t).length >= WATCHERS) return refuse("full");
		}
		for (const old of this.sockets(who.card.id)) old.close(4001, "elsewhere");
		if (seat >= 0) {
			if (!this.active(t)) t.until = undefined;
			t.players[seat] = { id: who.card.id, nick: who.card.nick, away: false, missed: 0 };
		}
		this.ctx.acceptWebSocket(pair[1], [who.card.id]);
		const tag: Tag = { id: who.card.id, nick: who.card.nick, muted: [], voice: false };
		pair[1].serializeAttachment(tag);
		this.hide(who.card.id, who.hidden);
		this.crown(t);
		this.settle(t);
		this.announce();
		if (t.stage !== "lobby") this.sync(pair[1], t, seat);
		if (this.stalled(t)) {
			this.resume(t);
			this.announce();
		}
		return new Response(null, { status: 101, webSocket: pair[0] });
	}

	private everyoneReady(t: Table): boolean {
		return t.players.some(p => p && !p.away && this.here(p.id)) && t.players.every(p => !p || p.away || !this.here(p.id) || t.ready.includes(p.id));
	}

	private active(t: Table): boolean {
		return t.players.some(p => p && !p.away);
	}

	private crown(t: Table) {
		if ((t.stage !== "lobby" && t.stage !== "over") || this.here(t.host)) return;
		t.host = this.heir(t) ?? t.host;
	}

	private heir(t: Table): string | undefined {
		return (t.players.find(p => p && this.here(p.id)) ?? this.watchers(t)[0])?.id;
	}

	private watchers(t: Table): { id: string; nick: string }[] {
		const out = new Map<string, string>();
		for (const ws of this.sockets()) {
			const { id, nick } = this.tag(ws);
			if (!t.players.some(p => p?.id === id)) out.set(id, nick);
		}
		return [...out].map(([id, nick]) => ({ id, nick }));
	}

	private kept(t: Table, id: string): number {
		const seat = t.stage === "lobby" ? t.last?.[id] ?? -1 : -1;
		return seat >= 0 && !t.players[seat] ? seat : -1;
	}

	private locked(t: Table, id: string, seat: number): boolean {
		if (t.stage !== "play" || t.kind === "ten_thousand") return false;
		const from = t.players.findIndex(p => p?.id === id);
		const known = from >= 0 ? from : t.seen?.[id] ?? seat;
		return known !== seat;
	}

	private vacate(t: Table, seat: number) {
		const id = t.players[seat]!.id;
		if (t.stage === "play") (t.seen ??= {})[id] ??= seat;
		t.players[seat] = null;
		t.ready = t.ready.filter(x => x !== id);
	}

	private place(t: Table, who: { id: string; nick: string }, seat: number) {
		const from = t.players.findIndex(p => p?.id === who.id);
		const ready = t.ready.includes(who.id);
		const away = t.players[from]?.away ?? false;
		if (from >= 0) this.vacate(t, from);
		if (ready) t.ready.push(who.id);
		if (!this.active(t)) t.until = undefined;
		t.players[seat] = { id: who.id, nick: who.nick, away, missed: 0 };
		delete t.moves?.[who.id];
		delete t.last?.[who.id];
	}

	private shift(t: Table) {
		const waiting = Object.entries(t.moves ?? {});
		t.moves = {};
		let moved = false;
		for (const [id, seat] of waiting) {
			const nick = t.players.find(p => p?.id === id)?.nick ?? this.watchers(t).find(w => w.id === id)?.nick;
			if (nick === undefined || t.players[seat]) continue;
			this.place(t, { id, nick }, seat);
			moved = true;
		}
		t.seen = {};
		if (!moved) return;
		this.table = t;
		this.announce();
	}

	private seated(t: Table, ids: string[]) {
		this.crown(t);
		this.settle(t);
		this.announce();
		if (t.stage !== "lobby") for (const id of ids) for (const ws of this.sockets(id)) this.sync(ws, t, t.players.findIndex(p => p?.id === id));
		if (t.stage === "between" && this.everyoneReady(t)) return this.next(t);
		if (!this.stalled(t)) return;
		this.resume(t);
		this.announce();
	}

	private sync(ws: WebSocket, t: Table, seat: number) {
		this.send(ws, { t: "sync", seq: t.seq, state: base64(this.live(t).seatState(seat)) });
	}

	private hide(id: string, list: string[]) {
		const kept = list.slice(-HIDDEN);
		const before = this.hides(id).size;
		this.hidden.set(id, new Set(kept));
		if (kept.length || before) this.kv.put("hidden:" + id, kept);
	}

	private hides(id: string): Set<string> {
		let set = this.hidden.get(id);
		if (!set) this.hidden.set(id, (set = new Set(this.kv.get<string[]>("hidden:" + id) ?? [])));
		return set;
	}

	private async wipe() {
		this.engine = null;
		this.hidden.clear();
		this.reported.clear();
		await this.ctx.storage.deleteAll();
		await this.ctx.storage.deleteAlarm();
	}

	private forget(id: string) {
		this.hidden.delete(id);
		this.kv.delete("hidden:" + id);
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
		const watching = this.watchers(t);
		const moves = t.moves ?? {};
		const lobby = { t: "table", code: t.code, kind: t.kind, seats: t.seats, options: t.options, limit: t.limit, host: t.host, stage: t.stage, ready: t.ready, players, watching, moves, due: t.due ? Math.max(0, t.due - Date.now()) : 0 };
		for (const ws of this.sockets()) this.send(ws, { ...lobby, seat: t.players.findIndex(p => p?.id === this.tag(ws).id), seen: t.seen?.[this.tag(ws).id] ?? NOBODY });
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
		const open: { e: unknown[]; s: string }[] = [];
		const watched = this.watchers(t).length > 0;
		const record = () => {
			t.players.forEach((p, seat) => {
				if (p) out[seat].push({ e: e.seatEvents(seat), s: base64(e.seatState(seat)) });
			});
			if (watched) open.push({ e: e.seatEvents(NOBODY), s: base64(e.seatState(NOBODY)) });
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
		this.crown(t);
		t.ready = [];
		this.kv.put("game", e.save());
		const dealt = t.kind !== "ten_thousand" && (fresh || e.summary().hand !== hand);
		this.schedule(t, (dealt ? DEALING : 0) + (t.seq - before - 1) * STEP);
		for (const ws of this.sockets()) {
			const seat = t.players.findIndex(p => p?.id === this.tag(ws).id);
			this.send(ws, { t: "steps", seq: t.seq, steps: seat >= 0 ? out[seat] : open, due: t.due ? t.due - Date.now() : 0 });
		}
		if (over) this.announce();
		return true;
	}

	private schedule(t: Table, shown = 0) {
		const now = Date.now();
		t.gone = 0;
		t.until = 0;
		if (t.limit && t.stage === "play") t.until = now + shown + t.limit * 1000;
		else if (t.limit && t.stage === "between") t.until = now + BETWEEN;
		this.settle(t, now + shown);
	}

	private settle(t: Table, now = Date.now()) {
		const anyone = this.sockets().length > 0;
		t.due = 0;
		if (!anyone) {
			t.until = NOBODY;
		} else if (t.until === undefined || t.until === NOBODY) {
			return this.schedule(t);
		} else if (this.active(t) && t.stage === "between") {
			t.due = t.until;
		} else if (this.active(t) && t.stage === "play") {
			const p = t.players[this.live(t).turn()];
			if (p && this.here(p.id)) {
				t.gone = 0;
				t.due = t.until;
			} else {
				t.gone ||= now;
				t.due = Math.min(t.until || Infinity, t.gone + GONE);
			}
		}
		this.table = t;
		this.ctx.storage.setAlarm(t.due || Date.now() + EMPTY);
	}

	private stalled(t: Table): boolean {
		return t.stage === "play" && this.active(t) && this.bot(t, this.live(t).turn());
	}

	private resume(t: Table) {
		if (this.stalled(t)) this.advance(t, e => e.play(e.think(THOUGHT)));
		else this.settle(t);
	}

	private back(t: Table, me: Seat) {
		const paused = !this.active(t);
		me.away = false;
		me.missed = 0;
		if (paused) t.until = undefined;
	}

	async alarm() {
		const t = this.table;
		if (!t) return;
		if (this.sockets().length === 0) return t.until === NOBODY ? this.wipe() : this.settle(t);
		if (!t.due) return this.settle(t);
		if (t.stage === "between") return this.next(t);
		const p = t.players[this.live(t).turn()];
		if (p) {
			p.missed += 1;
			if (p.missed > 1 || !this.here(p.id)) p.away = true;
		}
		if (this.active(t)) this.advance(t, e => e.play(e.think(THOUGHT)));
		else this.settle(t);
		this.announce();
	}

	private next(t: Table) {
		this.shift(t);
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
		let rate = this.rates.get(tag.id);
		if (!rate) this.rates.set(tag.id, (rate = { move: new Bucket(30, 5), chat: new Bucket(6, 0.7), voice: new Bucket(40, 20) }));
		if (raw instanceof ArrayBuffer) {
			if (seat >= 0 && tag.voice && raw.byteLength > 0 && raw.byteLength <= VOICE_BYTES && rate.voice.take()) this.relay(seat, tag, new Uint8Array(raw));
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
		if (seat < 0 && ["move", "back", "next", "react", "voice"].includes(m.t)) return;
		switch (m.t) {
			case "move": {
				if (t.stage !== "play") return;
				const move: Move = { type: String(m.type), a: Number(m.a ?? 0), cards: Array.isArray(m.cards) ? m.cards : [] };
				const mine = m.seq === t.seq && this.live(t).turn() === seat;
				const away = me.away;
				this.back(t, me);
				if (mine && this.advance(t, e => e.play(move))) return away ? this.announce() : undefined;
				if (away) {
					this.resume(t);
					this.announce();
				}
				return this.sync(ws, t, seat);
			}
			case "back":
				if (!me.away) return;
				this.back(t, me);
				if (this.stalled(t)) {
					this.resume(t);
					return this.announce();
				}
				this.settle(t);
				this.announce();
				if (t.stage === "play") this.sync(ws, t, seat);
				return;
			case "sit": {
				if (!Number.isInteger(m.seat) || m.seat < 0 || m.seat >= t.seats || m.seat === seat) return;
				const promised = Object.entries(t.moves ?? {}).some(([id, to]) => to === m.seat && id !== tag.id);
				if (t.players[m.seat] || promised) return this.send(ws, { t: "denied", why: "taken" });
				if (this.locked(t, tag.id, m.seat)) {
					(t.moves ??= {})[tag.id] = m.seat;
					this.table = t;
					return this.announce();
				}
				this.place(t, tag, m.seat);
				return this.seated(t, [tag.id]);
			}
			case "stay":
				if (t.moves?.[tag.id] === undefined) return;
				delete t.moves[tag.id];
				this.table = t;
				return this.announce();
			case "stand": {
				if (seat < 0) return;
				if (this.watchers(t).length >= WATCHERS) return this.send(ws, { t: "denied", why: "full" });
				this.vacate(t, seat);
				delete t.moves?.[tag.id];
				ws.serializeAttachment({ ...tag, voice: false });
				return this.seated(t, [tag.id]);
			}
			case "start": {
				if (t.host !== tag.id || (t.stage !== "lobby" && t.stage !== "over")) return;
				if (!t.players.some(p => p && this.here(p.id))) return this.send(ws, { t: "denied", why: "nobody" });
				this.shift(t);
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
				this.back(t, me);
				if (this.everyoneReady(t)) return this.next(t);
				this.settle(t);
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
				if (typeof m.id !== "string" || !ACCOUNT.test(m.id)) return;
				const rest = (m.t === "hide" ? [...this.hides(tag.id)] : tag.muted).filter(x => x !== m.id);
				if (m.on !== false) rest.push(m.id);
				if (m.t === "hide") this.hide(tag.id, rest);
				else ws.serializeAttachment({ ...tag, muted: rest.slice(-MUTED) });
				return;
			}
			case "remove": {
				if (t.host !== tag.id || m.id === tag.id || !(t.players.some(p => p?.id === m.id) || this.watchers(t).some(w => w.id === m.id))) return;
				t.removed.push(m.id);
				return this.leave(t, m.id, 4003, "removed");
			}
			case "leave":
				return this.leave(t, tag.id, 1000, "left");
			case "report": {
				const about = t.players.find(p => p?.id === m.id) ?? this.watchers(t).find(w => w.id === m.id) ?? (this.kv.get<Line[]>("chat") ?? []).find(l => l.id === m.id);
				if (!about) return;
				const once = `${tag.id} ${about.id}`;
				if (this.reported.has(once)) return this.send(ws, { t: "reported" });
				this.reported.add(once);
				const chat = JSON.stringify((this.kv.get<Line[]>("chat") ?? []).slice(-25));
				await this.env.DIRECTORY.get(this.env.DIRECTORY.idFromName("main")).report({ by: tag.id, about: about.id, room: t.code, reason: tidy(m.reason, 200), chat });
				return this.send(ws, { t: "reported" });
			}
		}
	}

	private spread(from: string, data: unknown, self: boolean) {
		for (const ws of this.sockets()) {
			const to = this.tag(ws);
			if (to.id === from ? self : !this.hides(to.id).has(from)) this.send(ws, data);
		}
	}

	private relay(seat: number, from: Tag, sound: Uint8Array) {
		const packet = new Uint8Array(sound.length + 1);
		packet[0] = seat;
		packet.set(sound, 1);
		for (const ws of this.sockets()) {
			const to = this.tag(ws);
			if (to.id !== from.id && to.voice && !this.hides(to.id).has(from.id) && !to.muted.includes(from.id))
				try { ws.send(packet); } catch {}
		}
	}

	private leave(t: Table, id: string, code: number, why: string) {
		const seat = t.players.findIndex(p => p?.id === id);
		if (seat >= 0) this.vacate(t, seat);
		delete t.moves?.[id];
		delete t.last?.[id];
		this.forget(id);
		for (const ws of this.sockets(id)) ws.close(code, why);
		if (t.host === id) t.host = this.heir(t) ?? t.players.find(p => p)?.id ?? t.host;
		this.crown(t);
		if (!t.players.some(p => p) && this.sockets().length === 0) return void this.wipe();
		if (t.stage === "between" && this.everyoneReady(t)) return this.next(t);
		this.resume(t);
		this.announce();
	}

	async webSocketClose(ws: WebSocket) {
		ws.close();
		const t = this.table;
		const tag = this.tag(ws);
		if (!t || !tag || this.here(tag.id)) return;
		const seat = t.players.findIndex(p => p?.id === tag.id);
		if (seat < 0) {
			delete t.moves?.[tag.id];
			this.forget(tag.id);
		} else if (t.stage === "lobby") {
			(t.last ??= {})[tag.id] = seat;
			t.players[seat] = null;
			this.forget(tag.id);
		}
		this.crown(t);
		if (t.stage === "between" && this.everyoneReady(t)) return this.next(t);
		this.settle(t);
		this.announce();
	}
}
