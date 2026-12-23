import { code, hex, json, type Env } from "./env";

export { Directory } from "./directory";
export { Person } from "./person";
export { Room } from "./room";

async function known(request: Request, env: Env) {
	const [id, secret] = (request.headers.get("authorization") ?? "").replace(/^Bearer /, "").split(".");
	if (!/^[0-9a-f]{32}$/.test(id ?? "") || !/^[0-9a-f]{64}$/.test(secret ?? "")) return null;
	const person = env.PERSON.get(env.PERSON.idFromName(id));
	const who = await person.verify(secret);
	return who && { person, who };
}

async function body(request: Request): Promise<any> {
	if (Number(request.headers.get("content-length") ?? 0) > 4096) return {};
	try {
		const data = JSON.parse((await request.text()).slice(0, 4096));
		return typeof data === "object" && data ? data : {};
	} catch {
		return {};
	}
}

export default {
	async fetch(request: Request, env: Env): Promise<Response> {
		const path = new URL(request.url).pathname;
		if (path === "/v1/health") return json({ ok: true, version: 1 });
		if (path === "/v1/account" && request.method === "POST") {
			const source = request.headers.get("cf-connecting-ip") ?? "local";
			if (!(await env.DIRECTORY.get(env.DIRECTORY.idFromName("main")).allow(source))) return json({ error: "slow" }, 429);
			const id = hex(crypto.getRandomValues(new Uint8Array(16)));
			const secret = hex(crypto.getRandomValues(new Uint8Array(32)));
			const card = await env.PERSON.get(env.PERSON.idFromName(id)).create(id, secret, (await body(request)).nick);
			return json({ ...card, secret });
		}
		const user = await known(request, env);
		if (!user) return json({ error: "account" }, 401);
		const live = request.headers.get("upgrade")?.toLowerCase() === "websocket";
		if (path === "/v1/me" && live) return user.person.fetch(request);
		if (path === "/v1/rooms" && request.method === "POST") {
			const wanted = await body(request);
			for (let i = 0; i < 3; ++i) {
				const c = code(5);
				const room = env.ROOM.get(env.ROOM.idFromName(c));
				if (await room.open(c, user.who.card, String(wanted.kind), Number(wanted.seats), wanted.options ?? {}, wanted.limit)) return json({ code: c });
			}
			return json({ error: "options" }, 400);
		}
		const room = path.match(/^\/v1\/rooms\/([A-Z0-9]{5})$/);
		if (room && live) {
			const headers = new Headers(request.headers);
			headers.delete("authorization");
			headers.set("x-who", encodeURIComponent(JSON.stringify(user.who)));
			return env.ROOM.get(env.ROOM.idFromName(room[1])).fetch(new Request(request.url, { headers }));
		}
		return json({ error: "path" }, 404);
	},
} satisfies ExportedHandler<Env>;
