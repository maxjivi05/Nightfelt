import type { Directory } from "./directory";
import type { Person } from "./person";
import type { Room } from "./room";

export interface Env {
	ROOM: DurableObjectNamespace<Room>;
	PERSON: DurableObjectNamespace<Person>;
	DIRECTORY: DurableObjectNamespace<Directory>;
	PUSH_PROJECT?: string;
	PUSH_EMAIL?: string;
	PUSH_KEY?: string;
	PUSH_TEST?: string;
	FRIENDS_TEST?: string;
}

export const LIMITS = { nick: 18, chat: 200, friends: 200, blocks: 500, requests: 50 };

const LETTERS = "ACDEFGHJKMNPQRTUVWXY34679";

export function code(length: number): string {
	let out = "";
	while (out.length < length)
		for (const b of crypto.getRandomValues(new Uint8Array(length * 2)))
			if (b < 250 && out.length < length) out += LETTERS[b % 25];
	return out;
}

export function hex(bytes: Uint8Array): string {
	return [...bytes].map(b => b.toString(16).padStart(2, "0")).join("");
}

export async function digest(text: string): Promise<string> {
	return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text))));
}

export function same(a: string, b: string): boolean {
	let diff = a.length ^ b.length;
	for (let i = 0; i < a.length; ++i) diff |= a.charCodeAt(i) ^ b.charCodeAt(i % Math.max(1, b.length));
	return diff === 0;
}

export function json(data: unknown, status = 200): Response {
	return new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });
}

export class Bucket {
	private left: number;
	private last = Date.now();
	constructor(private size: number, private perSecond: number) {
		this.left = size;
	}
	take(): boolean {
		const now = Date.now();
		this.left = Math.min(this.size, this.left + ((now - this.last) / 1000) * this.perSecond);
		this.last = now;
		if (this.left < 1) return false;
		this.left -= 1;
		return true;
	}
}
