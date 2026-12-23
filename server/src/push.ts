import type { Env } from "./env";

export type Pushed = "sent" | "gone" | "off" | "failed";
type Note = { title: string; body: string; room: string; kind: string };
type Refusal = { error?: { details?: { errorCode?: string; fieldViolations?: { field?: string }[] }[] } };

const PATIENCE = 8000;
const GRANT = "https://oauth2.googleapis.com/token";
const SEND = "https://fcm.googleapis.com";

let token = { value: "", until: 0 };

const url64 = (data: Uint8Array | string) => btoa(typeof data === "string" ? data : String.fromCharCode(...data)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");

async function access(env: Env): Promise<string> {
	const now = Math.floor(Date.now() / 1000);
	if (token.until > now + 60) return token.value;
	const pem = env.PUSH_KEY!.replace(/\\n/g, "\n").replace(/-----[A-Z ]+-----|[\s"]/g, "");
	const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), c => c.charCodeAt(0)), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
	const claim = { iss: env.PUSH_EMAIL!.trim(), scope: "https://www.googleapis.com/auth/firebase.messaging", aud: GRANT, iat: now, exp: now + 3600 };
	const body = `${url64('{"alg":"RS256","typ":"JWT"}')}.${url64(JSON.stringify(claim))}`;
	const signature = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(body)));
	const reply = await fetch(env.PUSH_TEST ? `${env.PUSH_TEST}/token` : GRANT, {
		method: "POST",
		body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${body}.${url64(signature)}` }),
		signal: AbortSignal.timeout(PATIENCE),
	});
	if (!reply.ok) throw new Error("grant");
	const data = (await reply.json()) as { access_token?: string; expires_in?: number };
	if (!data.access_token) throw new Error("grant");
	token = { value: data.access_token, until: now + (data.expires_in ?? 0) };
	return token.value;
}

async function lost(reply: Response): Promise<boolean> {
	const details = ((await reply.json()) as Refusal).error?.details ?? [];
	return details.some(d => d.errorCode === "UNREGISTERED" || d.errorCode === "SENDER_ID_MISMATCH" || d.fieldViolations?.some(v => v.field === "message.token"));
}

export async function push(env: Env, device: string, note: Note): Promise<Pushed> {
	if (!env.PUSH_KEY || !env.PUSH_EMAIL || !env.PUSH_PROJECT) return "off";
	const { title, body, room, kind } = note;
	const message = {
		token: device,
		notification: { title, body },
		data: { room, kind },
		android: { priority: "HIGH", ttl: "600s", collapse_key: room, notification: { channel_id: "invites", tag: room, notification_priority: "PRIORITY_HIGH", default_sound: true } },
		apns: { headers: { "apns-collapse-id": room, "apns-expiration": String(Math.floor(Date.now() / 1000) + 600) }, payload: { aps: { sound: "default", "thread-id": room } } },
	};
	const send = async () => fetch(`${env.PUSH_TEST ?? SEND}/v1/projects/${env.PUSH_PROJECT!.trim()}/messages:send`, {
		method: "POST",
		headers: { authorization: `Bearer ${await access(env)}`, "content-type": "application/json" },
		body: JSON.stringify({ message }),
		signal: AbortSignal.timeout(PATIENCE),
	});
	try {
		let reply = await send();
		if (reply.status === 401) {
			token = { value: "", until: 0 };
			reply = await send();
		}
		if (reply.ok) return "sent";
		return (await lost(reply)) ? "gone" : "failed";
	} catch {
		return "failed";
	}
}
