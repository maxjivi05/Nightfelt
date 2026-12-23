import { DurableObject } from "cloudflare:workers";
import { code, digest, type Env } from "./env";

export type Report = { by: string; about: string; room: string; reason: string; chat: string };

const HOUR = 3600_000;
const DAY = 24 * HOUR;
const SIGNUPS = 20;
const REPORTS = 20;
const KEEP = 90 * DAY;

export class Directory extends DurableObject<Env> {
	private sql = this.ctx.storage.sql;

	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		this.sql.exec("CREATE TABLE IF NOT EXISTS codes (code TEXT PRIMARY KEY, id TEXT NOT NULL)");
		this.sql.exec("CREATE TABLE IF NOT EXISTS reports (n INTEGER PRIMARY KEY, at INTEGER, by_id TEXT, about TEXT, room TEXT, reason TEXT, chat TEXT)");
		this.sql.exec("CREATE INDEX IF NOT EXISTS reports_by ON reports (by_id)");
		this.sql.exec("CREATE INDEX IF NOT EXISTS reports_at ON reports (at)");
		this.sql.exec("CREATE TABLE IF NOT EXISTS signups (source TEXT NOT NULL, at INTEGER NOT NULL)");
		this.sql.exec("CREATE INDEX IF NOT EXISTS signups_source ON signups (source, at)");
		this.sql.exec("CREATE INDEX IF NOT EXISTS signups_at ON signups (at)");
	}

	private count(query: string, ...values: (string | number)[]): number {
		return this.sql.exec<{ n: number }>(query, ...values).one().n;
	}

	private async tidy() {
		const now = Date.now();
		this.sql.exec("DELETE FROM signups WHERE at <= ?", now - HOUR);
		this.sql.exec("DELETE FROM reports WHERE at <= ?", now - KEEP);
		const next = this.count("SELECT COUNT(*) AS n FROM signups") ? HOUR : this.count("SELECT COUNT(*) AS n FROM reports") ? DAY : 0;
		const set = await this.ctx.storage.getAlarm();
		if (next && (set === null || set > now + next)) await this.ctx.storage.setAlarm(now + next);
	}

	async alarm() { await this.tidy(); }

	async allow(source: string): Promise<boolean> {
		const key = await digest("signup " + source);
		const now = Date.now();
		if (this.count("SELECT COUNT(*) AS n FROM signups WHERE source = ? AND at > ?", key, now - HOUR) >= SIGNUPS) return false;
		this.sql.exec("INSERT INTO signups VALUES (?, ?)", key, now);
		await this.tidy();
		return true;
	}

	claim(id: string): string {
		for (;;) {
			const c = code(8);
			if (this.sql.exec("INSERT OR IGNORE INTO codes VALUES (?, ?)", c, id).rowsWritten > 0) return c;
		}
	}

	find(c: string): string | null {
		const rows = this.sql.exec<{ id: string }>("SELECT id FROM codes WHERE code = ?", c).toArray();
		return rows.length ? rows[0].id : null;
	}

	release(id: string, c: string) {
		this.sql.exec("DELETE FROM codes WHERE code = ? AND id = ?", c, id);
		this.sql.exec("DELETE FROM reports WHERE by_id = ?", id);
	}

	async report(r: Report): Promise<boolean> {
		const now = Date.now();
		if (this.count("SELECT COUNT(*) AS n FROM reports WHERE by_id = ? AND about = ? AND room = ?", r.by, r.about, r.room)) return false;
		if (this.count("SELECT COUNT(*) AS n FROM reports WHERE by_id = ? AND at > ?", r.by, now - DAY) >= REPORTS) return false;
		this.sql.exec("INSERT INTO reports (at, by_id, about, room, reason, chat) VALUES (?, ?, ?, ?, ?, ?)", now, r.by, r.about, r.room, r.reason, r.chat);
		await this.tidy();
		return true;
	}
}
