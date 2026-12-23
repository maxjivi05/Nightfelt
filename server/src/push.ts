import type { Env } from "./env";

let token = { value: "", until: 0 };

const url64 = (data: Uint8Array | string) => btoa(typeof data === "string" ? data : String.fromCharCode(...data)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");

async function access(env: Env): Promise<string> {
	const now = Math.floor(Date.now() / 1000);
	if (token.until > now + 60) return token.value;
	const pem = env.PUSH_KEY!.replace(/\\n/g, "\n").replace(/-----[A-Z ]+-----|\s/g, "");
	const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), c => c.charCodeAt(0)), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
	const claim = { iss: env.PUSH_EMAIL, scope: "https://www.googleapis.com/auth/firebase.messaging", aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600 };
	const body = `${url64('{"alg":"RS256","typ":"JWT"}')}.${url64(JSON.stringify(claim))}`;
	const signature = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(body)));
	const reply = await fetch("https://oauth2.googleapis.com/token", { method: "POST", body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${body}.${url64(signature)}` }) });
	const data = await reply.json<{ access_token: string; expires_in: number }>();
	token = { value: data.access_token, until: now + data.expires_in };
	return token.value;
}

export async function push(env: Env, device: string, title: string, body: string, data: Record<string, string>): Promise<"sent" | "gone" | "off" | "failed"> {
	if (!env.PUSH_KEY || !env.PUSH_EMAIL || !env.PUSH_PROJECT) return "off";
	try {
		const reply = await fetch(`https://fcm.googleapis.com/v1/projects/${env.PUSH_PROJECT}/messages:send`, {
			method: "POST",
			headers: { authorization: `Bearer ${await access(env)}`, "content-type": "application/json" },
			body: JSON.stringify({ message: { token: device, notification: { title, body }, data, android: { priority: "high", ttl: "600s" }, apns: { payload: { aps: { sound: "default" } } } } }),
		});
		return reply.ok ? "sent" : reply.status === 404 ? "gone" : "failed";
	} catch {
		return "failed";
	}
}
