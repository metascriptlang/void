// 32-bit FNV-1a, as the C recorded its digests: over little-endian ints or over lines of text.

const FNV_OFFSET: uint32 = 2166136261;
const FNV_PRIME: uint32 = 16777619;

export class Digest {
	h: uint32 = FNV_OFFSET;
}

export function mix(d: Digest, byte: int32): void {
	d.h = (d.h ^ ((byte & 255) as uint32)) * FNV_PRIME;
}

export function mixInt(d: Digest, value: int32): void {
	for (let i: int32 = 0; i < 4; i++) { mix(d, (value >> (8 * i)) & 255); }
}

// The digest of `lines`, each ended by a newline.
export function linesDigest(lines: string[]): string {
	let d = new Digest();
	for (const line of lines) {
		const text = line + "\n";
		for (let i: int32 = 0; i < text.byteLength(); i++) { mix(d, text.byteAt(i)); }
	}
	return `${d.h}`;
}
