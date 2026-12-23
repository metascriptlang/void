// Rows of words, each kept once.
export class VertexRows {
	words: Vec<uint32> = [];
	private width: int32;
	private slots: Vec<int32>;
	private taken: int32 = 0;

	constructor(width: int32) {
		this.width = width;
		this.slots = new Array(1024);
	}

	count(): int32 { return this.taken; }

	// Where the row that `row` equals is, appended when it is new.
	indexOf(row: Readonly<Span<uint32>>): int32 {
		if (this.taken * 2 >= (this.slots.length as int32)) { this.grow(); }
		const at = this.slotOf(row);
		if (this.slots[at] > 0) { return this.slots[at] - 1; }
		for (const word of row) { this.words.push(word); }
		this.taken++;
		this.slots[at] = this.taken;
		return this.taken - 1;
	}

	private slotOf(row: Readonly<Span<uint32>>): int32 {
		let hash: uint32 = 2166136261;
		for (const word of row) {
			hash = (hash ^ word) * 16777619;
			hash ^= hash >> 15;
		}
		const mask = (this.slots.length as uint32) - 1;
		let at = (hash & mask) as int32;
		while (this.slots[at] > 0 && !this.holds(this.slots[at] - 1, row)) {
			at = (((at as uint32) + 1) & mask) as int32;
		}
		return at;
	}

	private holds(index: int32, row: Readonly<Span<uint32>>): boolean {
		for (let i = 0; i < this.width; i++) {
			if (this.words[index * this.width + i] != row[i]) { return false; }
		}
		return true;
	}

	private grow(): void {
		this.slots = new Array((this.slots.length as int32) * 2);
		for (let index = 0; index < this.taken; index++) {
			const from = index * this.width;
			const row: Vec<uint32> = [...this.words[from..from + this.width]];
			this.slots[this.slotOf(row)] = index + 1;
		}
	}
}
