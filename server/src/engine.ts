export const MOVES = ["none", "bid", "pass", "blind_nil", "order", "name_suit", "discard", "give", "play", "draw_stock", "draw_discard", "meld", "lay_off", "buy", "decline", "keep", "roll", "bank"];

export type Move = { type: string; a: number; cards: number[] };
export type Summary = { phase: string; turn: number; hand: number; over: 0 | 1 | 2; scores: number[]; winners: number[]; team: number[] };

type Core = {
	memory: WebAssembly.Memory;
	_initialize?: () => void;
	[name: string]: any;
};

export class Engine {
	private core: Core;
	private text = new TextDecoder();

	constructor(module: WebAssembly.Module) {
		let memory: WebAssembly.Memory;
		const stub = (name: string) => (...args: number[]) => {
			if (name === "clock_time_get") {
				new DataView(memory.buffer).setBigUint64(args[2], BigInt(Date.now()) * 1000000n, true);
				return 0;
			}
			if (name === "random_get") {
				crypto.getRandomValues(new Uint8Array(memory.buffer, args[0], args[1]));
				return 0;
			}
			if (name === "environ_sizes_get") {
				const view = new DataView(memory.buffer);
				view.setUint32(args[0], 0, true);
				view.setUint32(args[1], 0, true);
				return 0;
			}
			if (name === "proc_exit") throw new Error("engine stopped");
			return 0;
		};
		const imports: Record<string, Record<string, any>> = {};
		for (const i of WebAssembly.Module.imports(module)) (imports[i.module] ??= {})[i.name] = stub(i.name);
		this.core = new WebAssembly.Instance(module, imports).exports as unknown as Core;
		memory = this.core.memory;
		this.core._initialize?.();
	}

	private write(data: Uint8Array) {
		const at = this.core.nf_inbox();
		new Uint8Array(this.core.memory.buffer).set(data, at);
	}

	private seed(call: (low: number, high: number) => any) {
		const r = crypto.getRandomValues(new Uint32Array(2));
		return call(r[0], r[1]);
	}

	private read(size: number, at: number) {
		return new Uint8Array(this.core.memory.buffer, at, size).slice();
	}

	private json(size: number) {
		return JSON.parse(this.text.decode(this.read(size, this.core.nf_text())));
	}

	setup(kind: string, seats: number, options: Record<string, number>): boolean {
		const encode = new TextEncoder();
		const k = encode.encode(kind);
		const o = encode.encode(Object.entries(options).map(([a, b]) => `${a}=${b | 0}`).join(";"));
		const all = new Uint8Array(k.length + o.length);
		all.set(k);
		all.set(o, k.length);
		this.write(all);
		return this.core.nf_setup(k.length, o.length, seats) === seats;
	}

	start() { this.seed((l, h) => this.core.nf_start(l, h)); }
	nextHand() { this.seed((l, h) => this.core.nf_reseed(l, h)); this.core.nf_next_hand(); }
	turn(): number { return this.core.nf_turn(); }

	play(move: Move): boolean {
		const type = MOVES.indexOf(move.type);
		const cards = move.cards;
		if (type < 1 || cards.length > 16 || !Number.isInteger(move.a) || cards.some(c => !Number.isInteger(c) || c < 0 || c > 255)) return false;
		this.seed((l, h) => this.core.nf_reseed(l, h));
		this.write(Uint8Array.from(cards));
		return this.core.nf_play(type, move.a, cards.length) === 1;
	}

	save(): Uint8Array { return this.read(this.core.nf_save(), this.core.nf_bytes()); }
	load(data: Uint8Array): boolean { this.write(data); return this.core.nf_load(data.length) === 1; }

	seatState(seat: number): Uint8Array {
		const size = this.seed((l, h) => this.core.nf_seat_state(seat, l, h));
		return this.read(size, this.core.nf_bytes());
	}

	seatEvents(seat: number): unknown[] { return this.json(this.core.nf_seat_events(seat)); }
	clearEvents() { this.core.nf_clear_events(); }
	summary(): Summary { return this.json(this.core.nf_summary()); }

	think(iterations: number): Move {
		const packed = this.seed((l, h) => this.core.nf_think(iterations, l, h));
		const cards = [...this.read((packed >> 16) & 255, this.core.nf_inbox())];
		return { type: MOVES[packed & 255], a: (packed >> 8) & 255, cards };
	}
}
