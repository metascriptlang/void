// Draco's prediction scheme transforms (dracoAttributes.ms): how a prediction and its correction
// make a value again. compression/attributes/prediction_schemes/ and normal_compression_utils.h of
// google/draco d6c1acf.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoReader, low32 } from "../dracoEntropy";

export const BROKEN = "an attribute is broken";

@inline export function magnitude(value: int64): int64 { return value < 0 ? -value : value; }
function size(value: int32): int32 { return value < 0 ? -value : value; }
function size(value: float32): float32 { return value < 0.0 ? -value : value; }

// PredictionSchemeWrapDecodingTransform: a value stays within the attribute's range by wrapping.
export class Wrap {
	private least: int32;
	private most: int32;
	private span: int64;

	constructor(reader: DracoReader) {
		this.least = low32(reader.word() as int64);
		this.most = low32(reader.word() as int64);
		this.span = (this.most as int64) - this.least + 1;
		if (this.span < 1 || this.span > 2147483647) { reader.fail(BROKEN); }
	}

	// The value a prediction and its correction give; an encoder makes none outside the range.
	corrected(reader: DracoReader, predicted: int32, correction: int32): int32 {
		let value: int64 =
			Math.min(this.most, Math.max(this.least, predicted)) as int64 + correction;
		if (value > this.most) {
			value -= this.span;
		} else if (value < this.least) {
			value += this.span;
		}
		if (value > this.most || value < this.least) {
			reader.fail(BROKEN);
			return this.least;
		}
		return value as int32;
	}
}

// OctahedronToolBox: a direction as a point of a square folded from an octahedron.
export class Octahedron {
	center: int32 = 0;
	private highest: int32 = 0;

	// False unless `bits` is from 2 to 30.
	sized(bits: int32): boolean {
		if (bits < 2 || bits > 30) { return false; }
		this.highest = (1 << bits) - 2;
		this.center = this.highest / 2;
		return true;
	}

	// CanonicalizeIntegerVector and IntegerVectorToQuantizedOctahedralCoords, of `normal` or its
	// opposite.
	fold(normal: int64[], flipped: boolean): int32[] {
		const center = this.center;
		const sum = magnitude(normal[0]) + magnitude(normal[1]) + magnitude(normal[2]);
		let x: int32 = center;
		let y: int32 = 0;
		let z: int32 = 0;
		if (sum != 0) {
			x = (normal[0] * center / sum) as int32;
			y = (normal[1] * center / sum) as int32;
			z = center - size(x) - size(y);
			if (normal[2] < 0) { z = -z; }
		}
		if (flipped) { x = -x; y = -y; z = -z; }
		if (x >= 0) { return this.canonical(y + center, z + center); }
		return this.canonical(
			y < 0 ? size(z) : this.highest - size(z), z < 0 ? size(y) : this.highest - size(y));
	}

	// CanonicalizeOctahedralCoords: one of the points on the square's edge that mean the same.
	private canonical(s: int32, t: int32): int32[] {
		const high = this.highest;
		const center = this.center;
		if ((s == 0 && t == 0) || (s == 0 && t == high) || (s == high && t == 0)) {
			return [high, high];
		}
		if (s == 0 && t > center) { return [s, 2 * center - t]; }
		if (s == high && t < center) { return [s, 2 * center - t]; }
		if (t == high && s < center) { return [2 * center - s, t]; }
		if (t == 0 && s > center) { return [2 * center - s, t]; }
		return [s, t];
	}

	// PredictionSchemeNormalOctahedronCanonicalizedDecodingTransform::ComputeOriginalValue into
	// `values` at `at`, which holds the correction.
	correct(reader: DracoReader, predicted: readonly int32[], values: int32[], at: int32): void {
		const center = this.center;
		const correctionS = values[at];
		const correctionT = values[at + 1];
		if (correctionS < 0 || correctionS > this.highest + 1 ||
			correctionT < 0 || correctionT > this.highest + 1) {
			reader.fail(BROKEN);
			return;
		}
		let point: int32[] = [predicted[0] - center, predicted[1] - center];
		const inside = size(point[0]) + size(point[1]) <= center;
		if (!inside) { point = this.inverted(point); }
		const turns = turnsToBottomLeft(point);
		point = turned(point, turns);
		point = [this.wrapped(point[0] + correctionS), this.wrapped(point[1] + correctionT)];
		point = turned(point, (4 - turns) % 4);
		if (!inside) { point = this.inverted(point); }
		values[at] = point[0] + center;
		values[at + 1] = point[1] + center;
	}

	private wrapped(value: int32): int32 {
		const whole = this.highest + 1;
		if (value > this.center) { return value - whole; }
		return value < -this.center ? value + whole : value;
	}

	// InvertDiamond.
	private inverted(point: int32[]): int32[] {
		const s = point[0];
		const t = point[1];
		let signS: int32 = s > 0 ? 1 : -1;
		let signT: int32 = t > 0 ? 1 : -1;
		if (s >= 0 && t >= 0) {
			signS = 1;
			signT = 1;
		} else if (s <= 0 && t <= 0) {
			signS = -1;
			signT = -1;
		}
		const cornerS = signS * this.center;
		const cornerT = signT * this.center;
		const fromS = 2 * s - cornerS;
		const fromT = 2 * t - cornerT;
		return signS == signT
			? [(cornerS - fromT) / 2, (cornerT - fromS) / 2]
			: [(cornerS + fromT) / 2, (cornerT + fromS) / 2];
	}

	// QuantizedOctahedralCoordsToUnitVector.
	direction(s: int32, t: int32): float32[] {
		const scale: float32 = (2.0 as float32) / (this.highest as float32);
		let y: float32 = (s as float32) * scale - 1.0;
		let z: float32 = (t as float32) * scale - 1.0;
		const x: float32 = (1.0 as float32) - size(y) - size(z);
		const fold: float32 = x < 0.0 ? -x : 0.0;
		y += y < 0.0 ? fold : -fold;
		z += z < 0.0 ? fold : -fold;
		const squared: float32 = x * x + y * y + z * z;
		if ((squared as float64) < 1e-6) { return [0.0, 0.0, 0.0]; }
		const inverse: float32 = (1.0 as float32) / (Math.sqrt(squared as float64) as float32);
		return [x * inverse, y * inverse, z * inverse];
	}
}

export function bitsOf(value: int32): int32 {
	let bits: int32 = 0;
	for (let rest = value; rest > 0; rest = rest / 2) { bits++; }
	return bits;
}

// GetRotationCount, 0 for a point already in the bottom left (IsInBottomLeft).
function turnsToBottomLeft(point: readonly int32[]): int32 {
	const s = point[0];
	const t = point[1];
	if (s == 0) { return t == 0 ? 0 : (t > 0 ? 3 : 1); }
	if (s > 0) { return t >= 0 ? 2 : 1; }
	return t <= 0 ? 0 : 3;
}

// RotatePoint, by quarter turns.
function turned(point: int32[], turns: int32): int32[] {
	return match (turns) {
		1 => [point[1], -point[0]],
		2 => [-point[0], -point[1]],
		3 => [-point[1], point[0]],
		_ => point,
	};
}
