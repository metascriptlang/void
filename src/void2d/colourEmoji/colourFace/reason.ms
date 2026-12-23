import { COLOUR_BAD_TABLE } from "./face";

let lastReason: string = "";

export function colourFaceReason(): string {
	return lastReason;
}

export function clearReason(): void {
	lastReason = "";
}

export function fail(text: string): int32 {
	lastReason = text;
	return COLOUR_BAD_TABLE;
}

export function printable(code: int32): string {
	return String.fromCharCode(code >= 32 && code < 127 ? code : 63);
}

// C's %g for the two values a size message prints: whole numbers print without a point.
export function gText(v: float64): string {
	return v == Math.floor(v) && Math.abs(v) < 1e15 ? `${v as int64}` : `${v}`;
}

export function fixed1(v: float32): string {
	const tenths = Math.floor((v as float64) * 10 + 0.5) as int64;
	return `${tenths / 10}.${tenths % 10}`;
}
