// The text a run's pipeline keys are kept in between runs, one line a key, and its reader.

import { IndexType } from "../doorGpu/pipelineDescriptor";
import { stop } from "../stop";
import { PipelineKey } from "./key";

const KEYS_MAGIC: string = "pipelines-4";
const INT32_MAX: int64 = 2147483647;
const UINT32_MAX: int64 = 4294967295;
export const INDEX_TYPE_MAX: int64 = 2;

struct KeyField {
	name: string;
	limit: int64;
}

const KEY_FIELDS: Vec<KeyField> = [
	{ name: "program", limit: INT32_MAX },
	{ name: "layout", limit: INT32_MAX },
	{ name: "indexType", limit: INDEX_TYPE_MAX },
	{ name: "state", limit: UINT32_MAX },
	{ name: "targets", limit: UINT32_MAX },
	{ name: "stencilOps", limit: UINT32_MAX },
	{ name: "stencilMasks", limit: UINT32_MAX },
	{ name: "depthBias", limit: UINT32_MAX },
	{ name: "depthSlope", limit: UINT32_MAX },
	{ name: "depthClamp", limit: 1 },
	{ name: "wireframe", limit: 1 },
];

// The text keeps the depth bias and slope as their 32 bits, as Heaps' signature keeps them
// (h3d/impl/PipelineCache.hx setDepthBias), so a key read back is the key written.
function slopeBits(slope: float32): uint32 {
	const bytes = Buffer.alloc(4);
	bytes.writeFloatLE(slope, 0);
	return bytes.readUInt32LE(0) as uint32;
}

function slopeOfBits(bits: uint32): float32 {
	const bytes = Buffer.alloc(4);
	bytes.writeUInt32LE(bits, 0);
	return bytes.readFloatLE(0) as float32;
}

// `program=3 layout=1 indexType=2 state=… targets=… stencilOps=… stencilMasks=… depthBias=…
// depthSlope=… depthClamp=0|1 wireframe=0|1`, every field a decimal number: the program and layout
// are door registry ids, so the text belongs to the build whose registrations made it.
export function keyText(key: PipelineKey): string {
	return `program=${key.program} layout=${key.layout} indexType=${key.indexType as int32} ` +
		`state=${key.state} targets=${key.targets} stencilOps=${key.stencilOps} ` +
		`stencilMasks=${key.stencilMasks} depthBias=${key.depthBias as uint32} ` +
		`depthSlope=${slopeBits(key.depthSlope)} depthClamp=${key.depthClamp ? 1 : 0} ` +
		`wireframe=${key.wireframe ? 1 : 0}`;
}

// A decimal number of at most `limit`, null for anything else: empty, a sign, a prefix, a trailing
// letter or too large.
function readNumber(text: string, limit: int64): int64 | null {
	if (text.length == 0) { return null; }
	let value: int64 = 0;
	for (let i = 0; i < text.length; i++) {
		const digit: int32 = (text.charCodeAt(i) as int32) - 48;
		if (digit < 0 || digit > 9) { return null; }
		value = value * 10 + digit;
		if (value > limit) { return null; }
	}
	return value;
}

export function parseKey(text: string): Result<PipelineKey, string> {
	const parts: string[] = text.split(" ");
	if (parts.length != KEY_FIELDS.length) {
		return Result.err(`pipeline key text "${text}" has ${parts.length} fields, a key has ` +
			`${KEY_FIELDS.length}`);
	}
	const values: int64[] = [];
	for (let i = 0; i < (KEY_FIELDS.length as int32); i++) {
		const field = KEY_FIELDS[i];
		const prefix = `${field.name}=`;
		if (!parts[i].startsWith(prefix)) {
			return Result.err(`pipeline key text "${text}": field ${i + 1} is "${parts[i]}", ` +
				`expected ${prefix}<number>`);
		}
		const digits = parts[i].slice(prefix.length, parts[i].length);
		const value = readNumber(digits, field.limit);
		if (value === null) {
			return Result.err(`pipeline key text "${text}": ${field.name} holds "${digits}", ` +
				`not a number from 0 to ${field.limit}`);
		}
		values.push(value);
	}
	const slope: float32 = slopeOfBits(values[8] as uint32);
	if (!Number.isFinite(slope)) {
		return Result.err(`pipeline key text "${text}": depthSlope ${values[8]} is not a ` +
			"finite number");
	}
	return Result.ok({
		program: values[0] as int32,
		layout: values[1] as int32,
		indexType: (values[2] as int32) as IndexType,
		state: values[3] as uint32,
		targets: values[4] as uint32,
		stencilOps: values[5] as uint32,
		stencilMasks: values[6] as uint32,
		depthBias: (values[7] >= 0x80000000 ? values[7] - 0x100000000 : values[7]) as int32,
		depthSlope: slope,
		depthClamp: values[9] == 1,
		wireframe: values[10] == 1,
	});
}

export function keyFromText(text: string): PipelineKey {
	const parsed: Result<PipelineKey, string> = parseKey(text);
	if (!parsed.ok) { stop(parsed.error); }
	return parsed.value;
}

// A magic line, then one key per line; a file of it is what a run keeps for the next one.
export function keysText(keys: Readonly<Span<PipelineKey>>): string {
	let text: string = KEYS_MAGIC + "\n";
	for (const key of keys) { text += keyText(key) + "\n"; }
	return text;
}

export function parseKeys(text: string): Result<PipelineKey[], string> {
	const lines: string[] = text.split("\n");
	if (lines[0] != KEYS_MAGIC) {
		return Result.err(`pipeline keys text starts with "${lines[0]}", expected "${KEYS_MAGIC}"`);
	}
	if (lines.length < 2 || lines[lines.length - 1] != "") {
		return Result.err("pipeline keys text does not end with a newline");
	}
	const keys: PipelineKey[] = [];
	for (let i = 1; i < (lines.length as int32) - 1; i++) {
		const parsed: Result<PipelineKey, string> = parseKey(lines[i]);
		if (!parsed.ok) { return Result.err(`line ${i + 1}: ${parsed.error}`); }
		keys.push(parsed.value);
	}
	return Result.ok(keys);
}

export function keysFromText(text: string): PipelineKey[] {
	const parsed: Result<PipelineKey[], string> = parseKeys(text);
	if (!parsed.ok) { stop(parsed.error); }
	return parsed.value;
}
