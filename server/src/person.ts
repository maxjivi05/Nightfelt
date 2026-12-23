import { DurableObject } from "cloudflare:workers";
import { Bucket, digest, LIMITS, same, type Env } from "./env";
import { push } from "./push";
import { clean, rude, tidy } from "./words";

export type Card = { id: string; nick: string; code: string };
type Friend = Card & { since: number };
type Me = { id: string; proof: string; nick: string; code: string; push: string; quiet: boolean };
type Invite = { from: Card; room: string; kind: string; at: number };
type Alert = { from: string; room: string; at: number };

const INVITE_LIFE = 10 * 60_000;
const ALERTS = { friend: 3, all: 10 };
const SILENCE = 40_000;

export class Person extends DurableObject<Env> {
	private kv = this.ctx.storage.kv;
	private bucket = new Bucket(20, 2);
	private seen = new Map<string, boolean>();

	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
	}

	private get me(): Me | undefined { return this.kv.get<Me>("me"); }
	private get friends(): Friend[] { return this.kv.get<Friend[]>("friends") ?? []; }
	private get asks(): Card[] { return this.kv.get<Card[]>("asks") ?? []; }
	private get sent(): string[] { return this.kv.get<string[]>("sent") ?? []; }
	private get blocked(): Card[] { return this.kv.get<Card[]>("blocked") ?? []; }
	private get invites(): Invite[] { return (this.kv.get<Invite[]>("invites") ?? []).filter(i => Date.now() - i.at < INVITE_LIFE); }

	private get alerts(): Alert[] { return (this.kv.get<Alert[]>("alerts") ?? []).filter(a => Date.now() - a.at < INVITE_LIFE); }

	private card(me: Me): Card { return { id: me.id, nick: me.nick, code: me.code }; }
	private other(id: string) { return this.env.PERSON.get(this.env.PERSON.idFromName(id)); }
	private directory() { return this.env.DIRECTORY.get(this.env.DIRECTORY.idFromName("main")); }
	private sockets(): WebSocket[] { return this.ctx.getWebSockets().filter(ws => ws.readyState === WebSocket.OPEN); }
	private full(): boolean { return this.friends.length >= Number(this.env.FRIENDS_TEST ?? LIMITS.friends); }

	online(): boolean {
		return this.sockets().some(ws => Date.now() - Math.max(Number(ws.deserializeAttachment() ?? 0), this.ctx.getWebSocketAutoResponseTimestamp(ws)?.getTime() ?? 0) < SILENCE);
	}

	async create(id: string, secret: string, nick: string): Promise<Card> {
		const wanted = tidy(nick, LIMITS.nick);
		const me: Me = { id, proof: await digest(secret), nick: wanted && !rude(wanted) ? wanted : "Player", code: await this.directory().claim(id), push: "", quiet: false };
		this.kv.put("me", me);
		return this.card(me);
	}

	async verify(secret: string): Promise<{ card: Card; hidden: string[] } | null> {
		const me = this.me;
		if (!me || !same(await digest(secret), me.proof)) return null;
		return { card: this.card(me), hidden: this.blocked.map(b => b.id) };
	}

	blocks(id: string): boolean { return this.blocked.some(b => b.id === id); }

	async fetch(): Promise<Response> {
		const pair = new WebSocketPair();
		this.shut(4001, "elsewhere");
		this.seen.clear();
		this.ctx.acceptWebSocket(pair[1]);
		pair[1].serializeAttachment(Date.now());
		pair[1].send(JSON.stringify(await this.everything()));
		this.ctx.waitUntil(this.tellFriends(true));
		return new Response(null, { status: 101, webSocket: pair[0] });
	}

	private async everything() {
		const me = this.me!;
		await Promise.allSettled(this.friends.filter(f => !this.seen.has(f.id)).map(async f => this.seen.set(f.id, await this.other(f.id).online())));
		const friends = this.friends.map(f => ({ id: f.id, nick: f.nick, code: f.code, online: this.seen.get(f.id) ?? false }));
		return { t: "me", me: this.card(me), quiet: me.quiet, friends, asks: this.asks, blocked: this.blocked, invites: this.invites };
	}

	private async refresh() {
		if (this.sockets().length) this.send(await this.everything());
	}

	private send(data: unknown) {
		const text = JSON.stringify(data);
		for (const ws of this.sockets()) {
			try { ws.send(text); } catch {}
		}
	}

	private shut(code: number, why: string) {
		for (const ws of this.sockets()) {
			try { ws.close(code, why); } catch {}
		}
	}

	private async tellFriends(online: boolean) {
		const me = this.me;
		if (me) await Promise.allSettled(this.friends.map(f => this.other(f.id).presence(this.card(me), online)));
	}

	presence(who: Card, online: boolean) {
		const list = this.friends;
		const f = list.find(x => x.id === who.id);
		if (!f) return;
		this.seen.set(who.id, online);
		if (f.nick !== who.nick) {
			f.nick = who.nick;
			this.kv.put("friends", list);
		}
		this.send({ t: "presence", id: who.id, nick: who.nick, online });
	}

	async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
		if (typeof raw !== "string" || raw.length > 4096 || !this.me) return;
		if (!this.bucket.take()) return ws.send('{"t":"error","why":"slow"}');
		let m: any;
		try { m = JSON.parse(raw); } catch { return; }
		if (typeof m !== "object" || !m) return;
		const why = await this.act(m);
		if (why === "gone" || why === "kept") return;
		if (why) ws.send(JSON.stringify({ t: "error", why, on: m.t }));
		else await this.refresh();
	}

	async webSocketClose(ws: WebSocket) {
		try { ws.close(); } catch {}
		if (this.sockets().every(w => w === ws)) await this.tellFriends(false);
	}

	private async act(m: any): Promise<string | void> {
		const me = this.me!;
		const id = typeof m.id === "string" ? m.id : "";
		switch (m.t) {
			case "nick": {
				const nick = tidy(m.nick, LIMITS.nick);
				if (!nick) return "empty";
				if (rude(nick)) return "rude";
				this.kv.put("me", { ...me, nick });
				await this.tellFriends(true);
				return;
			}
			case "quiet":
				this.kv.put("me", { ...me, quiet: m.on === true });
				return;
			case "push": {
				const device = typeof m.device === "string" && /^[\w:.-]{1,1024}$/.test(m.device) ? m.device : "";
				if (device !== me.push) this.kv.put("me", { ...me, push: device });
				return "kept";
			}
			case "add": {
				const wanted = typeof m.code === "string" ? m.code.toUpperCase().replace(/[^A-Z0-9]/g, "") : "";
				const target = id || (await this.directory().find(wanted));
				if (!target) return "unknown";
				if (target === me.id) return "self";
				if (this.friends.some(f => f.id === target)) return "already";
				if (this.blocks(target)) return "blocked";
				if (this.full()) return "full";
				if (this.asks.some(a => a.id === target)) return this.act({ t: "accept", id: target });
				if (await this.other(target).ask(this.card(me))) this.kv.put("sent", [...this.sent.filter(s => s !== target), target].slice(-LIMITS.requests));
				return;
			}
			case "accept": {
				const ask = this.asks.find(a => a.id === id);
				if (!ask) return "unknown";
				if (this.full()) return "full";
				const answer = await this.other(id).accepted(this.card(me));
				if (answer === "full") return "full";
				this.kv.put("asks", this.asks.filter(a => a.id !== id));
				if (answer !== "yes") return "unknown";
				this.kv.put("friends", [...this.friends.filter(f => f.id !== id), { ...ask, since: Date.now() }]);
				return;
			}
			case "refuse":
				this.kv.put("asks", this.asks.filter(a => a.id !== id));
				return;
			case "remove":
				this.kv.put("friends", this.friends.filter(f => f.id !== id));
				await this.other(id).removed(me.id);
				return;
			case "block": {
				if (id === me.id) return "self";
				if (this.blocked.length >= LIMITS.blocks) return "full";
				const card = await this.other(id).public();
				if (!card) return "unknown";
				this.kv.put("blocked", [...this.blocked.filter(b => b.id !== id), card]);
				this.kv.put("friends", this.friends.filter(f => f.id !== id));
				this.kv.put("asks", this.asks.filter(a => a.id !== id));
				this.kv.put("invites", this.invites.filter(i => i.from.id !== id));
				await this.other(id).removed(me.id);
				return;
			}
			case "unblock":
				this.kv.put("blocked", this.blocked.filter(b => b.id !== id));
				return;
			case "invite": {
				if (!this.friends.some(f => f.id === id)) return "unknown";
				const room = typeof m.room === "string" ? m.room.toUpperCase().slice(0, 8) : "";
				const kind = await this.env.ROOM.get(this.env.ROOM.idFromName(room)).holds(me.id);
				if (!kind) return "room";
				const how = await this.other(id).invited({ from: this.card(me), room, kind, at: Date.now() });
				this.send({ t: "invited", id, how });
				return "kept";
			}
			case "dismiss":
				this.kv.put("invites", this.invites.filter(i => i.room !== m.room));
				return "kept";
			case "delete":
				await this.erase();
				return "gone";
			default:
				return "unknown";
		}
	}

	public(): Card | null { return this.me ? this.card(this.me) : null; }

	async ask(from: Card): Promise<boolean> {
		if (!this.me || this.blocks(from.id) || this.friends.some(f => f.id === from.id)) return false;
		this.kv.put("asks", [...this.asks.filter(a => a.id !== from.id), from].slice(-LIMITS.requests));
		await this.refresh();
		return true;
	}

	async accepted(by: Card): Promise<"yes" | "full" | "unknown"> {
		if (!this.me || this.blocks(by.id) || !this.sent.includes(by.id)) return "unknown";
		if (this.full()) return "full";
		this.kv.put("sent", this.sent.filter(s => s !== by.id));
		this.kv.put("friends", [...this.friends.filter(f => f.id !== by.id), { ...by, since: Date.now() }]);
		await this.refresh();
		return "yes";
	}

	async removed(id: string) {
		if (!this.me) return;
		this.kv.put("friends", this.friends.filter(f => f.id !== id));
		this.kv.put("sent", this.sent.filter(s => s !== id));
		await this.refresh();
	}

	async invited(i: Invite): Promise<"shown" | "sent" | "away"> {
		const me = this.me;
		if (!me || this.blocks(i.from.id) || !this.friends.some(f => f.id === i.from.id)) return "away";
		const again = this.invites.some(x => x.from.id === i.from.id && x.room === i.room && Date.now() - x.at < 30_000);
		if (again) return this.online() ? "shown" : this.alerts.some(a => a.from === i.from.id && a.room === i.room) ? "sent" : "away";
		this.kv.put("invites", [...this.invites.filter(x => x.room !== i.room), i].slice(-20));
		this.send({ t: "invite", invite: i });
		if (this.online()) return "shown";
		return (await this.alert(me, i)) ? "sent" : "away";
	}

	private async alert(me: Me, i: Invite): Promise<boolean> {
		const recent = this.alerts;
		if (!me.push || me.quiet || recent.length >= ALERTS.all || recent.filter(a => a.from === i.from.id).length >= ALERTS.friend) return false;
		const mine = { from: i.from.id, room: i.room, at: Date.now() };
		this.kv.put("alerts", [...recent, mine]);
		const how = await push(this.env, me.push, { title: clean(i.from.nick), body: "invited you to a game", room: i.room, kind: i.kind });
		if (how === "sent") return true;
		const now = this.me;
		if (!now) return false;
		this.kv.put("alerts", this.alerts.filter(a => a.from !== mine.from || a.at !== mine.at));
		if (how === "gone" && now.push === me.push) this.kv.put("me", { ...now, push: "" });
		return false;
	}

	private async erase() {
		const me = this.me!;
		await Promise.allSettled(this.friends.map(f => this.other(f.id).removed(me.id)));
		await this.directory().release(me.id, me.code);
		this.shut(4002, "deleted");
		await this.ctx.storage.deleteAll();
	}
}
