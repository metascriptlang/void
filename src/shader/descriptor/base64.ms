const BASE64_DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function base64Of(bytes: int32[]): string {
	let out: string[] = [];
	for (let i = 0; i < bytes.length; i += 3) {
		const left = bytes.length - i;
		const b1 = left > 1 ? bytes[i + 1] : 0;
		const b2 = left > 2 ? bytes[i + 2] : 0;
		const chunk = bytes[i] * 65536 + b1 * 256 + b2;
		out.push(BASE64_DIGITS.charAt((chunk / 262144) % 64));
		out.push(BASE64_DIGITS.charAt((chunk / 4096) % 64));
		out.push(left > 1 ? BASE64_DIGITS.charAt((chunk / 64) % 64) : "=");
		out.push(left > 2 ? BASE64_DIGITS.charAt(chunk % 64) : "=");
	}
	return out.join("");
}

export function wordsBase64(words: uint32[]): string {
	let bytes: int32[] = [];
	for (const w of words) {
		bytes.push((w & 255) as int32);
		bytes.push(((w >> 8) & 255) as int32);
		bytes.push(((w >> 16) & 255) as int32);
		bytes.push(((w >> 24) & 255) as int32);
	}
	return base64Of(bytes);
}

export function bytesBase64(blob: Readonly<Span<uint8>>): string {
	let bytes: int32[] = [];
	for (let i = 0; i < blob.length; i++) { bytes.push(blob[i] as int32); }
	return base64Of(bytes);
}
