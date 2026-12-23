import { DurableObject } from "cloudflare:workers";
import { code, type Env } from "./env";

export type Report = { by: string; about: string; room: string; reason: string; chat: string };

export class Directory extends DurableObject<Env> {
	private sql = this.ctx.storage.sql;
	private recent = new Map<string, number[]>();

	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		this.sql.exec("CREATE TABLE IF NOT EXISTS codes (code TEXT PRIMARY KEY, id TEXT NOT NULL)");
		this.sql.exec("CREATE TABLE IF NOT EXISTS reports (n INTEGER PRIMARY KEY, at INTEGER, by_id TEXT, about TEXT, room TEXT, reason TEXT, chat TEXT)");
	}

	allow(source: string): boolean {
		const now = Date.now();
		const seen = (this.recent.get(source) ?? []).filter(t => now - t < 3600_000);
		if (seen.length >= 20) return false;
		seen.push(now);
		this.recent.set(source, seen);
		if (this.recent.size > 5000) this.recent.delete(this.recent.keys().next().value!);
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

	report(r: Report) {
		this.sql.exec("INSERT INTO reports (at, by_id, about, room, reason, chat) VALUES (?, ?, ?, ?, ?, ?)", Date.now(), r.by, r.about, r.room, r.reason, r.chat);
	}
}
