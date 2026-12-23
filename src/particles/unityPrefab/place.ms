import { vec3, Vec3 } from "../../math/math3d";
import { Range } from "../asset";
import { ParticleColor, rgbaColor } from "../curve";
import { PrefabError, PrefabErrorKind } from "./error";
import { PrefabFile, YamlKind, YamlNode } from "./yaml";

// A node of the file and the path an error in it names. A stripped document has no node, so every
// field of it is missing.
export struct Place {
	file: PrefabFile;
	node: int32 | null;
	path: string;
}

export function errorAt(
	this at: Place, key: string, kind: PrefabErrorKind, detail: string,
): PrefabError {
	return { kind, path: `${at.path}.${key}`, detail };
}

export function unsupported(this at: Place, key: string, detail: string): PrefabError {
	return at.errorAt(key, PrefabErrorKind.Unsupported, detail);
}

function childOf(this at: Place, key: string): Result<int32, PrefabError> {
	if (at.node != null) {
		const node: Borrow<YamlNode> = at.file.nodes[at.node];
		for (let i = 0; node.kind == YamlKind.Map && i < (node.keys.length as int32); i++) {
			if (node.keys[i] == key) { return Result.ok(node.kids[i]); }
		}
	}
	return Result.err(at.errorAt(key, PrefabErrorKind.MissingField, ""));
}

export function field(this at: Place, key: string): Result<Place, PrefabError> {
	const node: int32 = try at.childOf(key);
	return Result.ok({ file: at.file, node, path: `${at.path}.${key}` });
}

export function text(this at: Place, key: string): Result<string, PrefabError> {
	const child: int32 = try at.childOf(key);
	const node: Borrow<YamlNode> = at.file.nodes[child];
	if (node.kind != YamlKind.Scalar) {
		return Result.err(at.errorAt(key, PrefabErrorKind.Syntax, "expected a scalar"));
	}
	return Result.ok(node.text);
}

function parsed(this at: Place, key: string): Result<float64, PrefabError> {
	const written: string = try at.text(key);
	const value: float64 = Number(written);
	if (written.length == 0 || Number.isNaN(value)) {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(value);
}

export function number(this at: Place, key: string): Result<float32, PrefabError> {
	const value: float64 = try at.parsed(key);
	return Result.ok(value as float32);
}

function whole(
	this at: Place, key: string, low: float64, high: float64,
): Result<float64, PrefabError> {
	const value: float64 = try at.parsed(key);
	if (value != Math.floor(value) || value < low || value > high) {
		const written: string = try at.text(key);
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(value);
}

export function integer(this at: Place, key: string): Result<int32, PrefabError> {
	const value: float64 = try at.whole(key, -2147483648.0, 2147483647.0);
	return Result.ok(value as int32);
}

export function natural(this at: Place, key: string): Result<uint32, PrefabError> {
	const value: float64 = try at.whole(key, 0.0, 4294967295.0);
	return Result.ok(value as uint32);
}

export function flag(this at: Place, key: string): Result<boolean, PrefabError> {
	const written: string = try at.text(key);
	if (written != "0" && written != "1") {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(written == "1");
}

// An enum Unity writes as an integer in [0, count).
export function oneOf(this at: Place, key: string, count: int32): Result<int32, PrefabError> {
	const value: int32 = try at.integer(key);
	if (value < 0 || value >= count) {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadEnum, value.toString()));
	}
	return Result.ok(value);
}

export function vector(this at: Place, key: string): Result<Vec3, PrefabError> {
	const v: Place = try at.field(key);
	return Result.ok(vec3(try v.number("x"), try v.number("y"), try v.number("z")));
}

// A Vector2, its ends in x and y.
export function range(this at: Place, key: string): Result<Range, PrefabError> {
	const v: Place = try at.field(key);
	return Result.ok({ min: try v.number("x"), max: try v.number("y") });
}

export function color(this at: Place, key: string): Result<ParticleColor, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok(rgbaColor(
		try c.number("r"), try c.number("g"), try c.number("b"), try c.number("a"),
	));
}

export function items(this at: Place, key: string): Result<Vec<Place>, PrefabError> {
	const child: int32 = try at.childOf(key);
	if (at.file.nodes[child].kind != YamlKind.Sequence) {
		return Result.err(at.errorAt(key, PrefabErrorKind.Syntax, "expected a sequence"));
	}
	const kids: Vec<int32> = at.file.nodes[child].kids;
	let found: Vec<Place> = [];
	for (let i = 0; i < (kids.length as int32); i++) {
		found.push({ file: at.file, node: kids[i], path: `${at.path}.${key}[${i}]` });
	}
	return Result.ok(found);
}

// The fileID of a `{fileID: ...}` reference; "0" is the null reference.
export function reference(this at: Place, key: string): Result<string, PrefabError> {
	const v: Place = try at.field(key);
	return v.text("fileID");
}

export function layerMask(this at: Place, key: string): Result<uint32, PrefabError> {
	const mask: Place = try at.field(key);
	return mask.natural("m_Bits");
}
