// Draco's vertex attributes (draco.ms): compression/attributes/sequential_*_attribute_decoder.cc, its
// prediction_schemes/, normal_compression_utils.h and attributes/attribute_quantization_transform.cc
// of google/draco d6c1acf, without what bitstreams before 2.2 need.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { Buffer } from "std/core/buffer";
import { DracoFlags, DracoReader, dracoSymbols, low32, signedOf } from "./dracoEntropy";
import { DracoCorners, DracoOrder } from "./dracoConnectivity";

const BROKEN = "an attribute is broken";
const UNKNOWN = "an attribute is predicted in no known way";

// SequentialAttributeEncoderType.
const RAW: int32 = 0;
const INTEGER: int32 = 1;
const QUANTIZED: int32 = 2;
const NORMAL: int32 = 3;

// PredictionSchemeMethod and PredictionSchemeTransformType.
const PREDICT_NONE: int32 = -2;
const PREDICT_DIFFERENCE: int32 = 0;
const PREDICT_PARALLELOGRAM: int32 = 1;
const PREDICT_PARALLELOGRAMS: int32 = 4;
const PREDICT_TEX_COORDS: int32 = 5;
const PREDICT_NORMAL: int32 = 6;
const TRANSFORM_WRAP: int32 = 1;
const TRANSFORM_OCTAHEDRON: int32 = 3;

export const DRACO_POSITION: int32 = 0;
const DATA_FLOAT32: int32 = 9;
// DataType 1 to 11, as an accessor names what it can hold (5120 to 5126), 0 for the rest.
const COMPONENT_TYPES: readonly int32[] = [0, 5120, 5121, 5122, 5123, 0, 5125, 0, 0, 5126, 0, 0];
const DATA_BYTES: readonly int32[] = [0, 1, 1, 2, 2, 4, 4, 8, 8, 4, 8, 1];
const MOST_COMPONENTS: int32 = 16;
const MOST_VALUES: int64 = 536870912;
// The farthest two positions may be apart for the sums of squares below to fit int64.
const FARTHEST: int64 = 1073741824;
const INT64_LIMIT: int64 = 9223372036854775807;

function magnitude(value: int64): int64 { return value < 0 ? -value : value; }
function size(value: int32): int32 { return value < 0 ? -value : value; }
function size(value: float32): float32 { return value < 0.0 ? -value : value; }

// Products and sums that C++ takes as uint64 and reads back signed.
function wrappedProduct(a: int64, b: int64): uint64 { return (a as uint64) * (b as uint64); }

// PredictionSchemeWrapDecodingTransform: a value stays within the attribute's range by wrapping.
class Wrap {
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
		let value: int64 = Math.min(this.most, Math.max(this.least, predicted)) as int64 + correction;
		if (value > this.most) { value -= this.span; } else if (value < this.least) { value += this.span; }
		if (value > this.most || value < this.least) {
			reader.fail(BROKEN);
			return this.least;
		}
		return value as int32;
	}
}

// OctahedronToolBox: a direction as a point of a square folded from an octahedron.
class Octahedron {
	center: int32 = 0;
	private highest: int32 = 0;

	// False unless `bits` is from 2 to 30.
	sized(bits: int32): boolean {
		if (bits < 2 || bits > 30) { return false; }
		this.highest = (1 << bits) - 2;
		this.center = this.highest / 2;
		return true;
	}

	// CanonicalizeIntegerVector and IntegerVectorToQuantizedOctahedralCoords, of `normal` or its opposite.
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
		if ((s == 0 && t == 0) || (s == 0 && t == high) || (s == high && t == 0)) { return [high, high]; }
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
		if (correctionS < 0 || correctionS > this.highest + 1 || correctionT < 0 || correctionT > this.highest + 1) {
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
		if (s >= 0 && t >= 0) { signS = 1; signT = 1; } else if (s <= 0 && t <= 0) { signS = -1; signT = -1; }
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

function bitsOf(value: int32): int32 {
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

// IntSqrt: the floor of the square root.
function rootOf(value: uint64): uint64 {
	if (value == 0) { return 0; }
	let rest = value;
	let root: uint64 = 1;
	while (rest >= 2) {
		root *= 2;
		rest /= 4;
	}
	root = (root + value / root) / 2;
	while (root * root > value) { root = (root + value / root) / 2; }
	return root;
}

// Where one decoder's attributes stand: `table` is null for a mesh stored in sequence, whose values
// are predicted from the one before.
export interface DracoPlace {
	table: DracoCorners | null;
	order: DracoOrder;
	// The value each point takes.
	valueAt: int32[];
}

// One attribute: its header, then its integers, then what makes them its values again.
export class DracoValues {
	kind: int32;
	id: int32;
	componentType: int32;
	components: int32;
	private dataType: int32;
	private coder: int32 = RAW;
	private place: DracoPlace | null = null;
	// The integers before dequantization (the portable attribute), two for a normal.
	private integers: int32[] = [];
	private width: int32 = 0;
	private raw: uint8[] = [];
	private least: float32[] = [];
	private delta: float32 = 0.0;
	private octahedron: Octahedron = new Octahedron();

	// The entry of AttributesDecoder::DecodeAttributesDecoderData.
	constructor(reader: DracoReader) {
		this.kind = reader.byte();
		this.dataType = reader.byte();
		this.components = reader.byte();
		const _normalized = reader.byte();
		this.id = reader.count();
		const known = this.dataType > 0 && this.dataType < (DATA_BYTES.length as int32);
		this.componentType = known ? COMPONENT_TYPES[this.dataType] : 0;
		if (!known || this.components < 1 || this.components > MOST_COMPONENTS) { reader.fail(BROKEN); }
	}

	readCoder(reader: DracoReader): void {
		this.coder = reader.byte();
		const floats = this.dataType == DATA_FLOAT32;
		const fits = match (this.coder) {
			RAW => true,
			INTEGER => this.dataType <= 6,
			QUANTIZED => floats,
			NORMAL => floats && this.components == 3,
			_ => false,
		};
		if (!fits) { reader.fail("an attribute is coded in no known way"); }
		this.width = this.coder == NORMAL ? 2 : this.components;
	}

	// DecodePortableAttribute. `position` is the mesh's, which texture coordinates and normals are
	// predicted from.
	readIntegers(reader: DracoReader, place: DracoPlace, position: DracoValues | null): boolean {
		this.place = place;
		const entries = place.order.points.length as int32;
		if (this.coder == RAW) {
			const length = (entries as int64) * this.components * DATA_BYTES[this.dataType];
			if (length > reader.left()) { return reader.fail(BROKEN); }
			this.raw = reader.bytes.slice(reader.pos, reader.pos + (length as int32));
			reader.pos += length as int32;
			return true;
		}
		if ((entries as int64) * this.width > MOST_VALUES) { return reader.fail("an attribute is too large"); }
		const method = reader.signedByte();
		const transform = method == PREDICT_NONE ? 0 : reader.signedByte();
		if (!reader.ok()) { return false; }
		if (method != PREDICT_NONE && transform != (this.coder == NORMAL ? TRANSFORM_OCTAHEDRON : TRANSFORM_WRAP)) {
			return reader.fail(UNKNOWN);
		}
		// Corrections of a predicted normal are never negative, so they are stored as they are.
		if (!this.readSymbols(reader, entries * this.width, this.coder == NORMAL && method != PREDICT_NONE)) { return false; }
		if (method == PREDICT_NONE) { return true; }
		if (method != PREDICT_DIFFERENCE && place.table === null) { return reader.fail(UNKNOWN); }
		if (this.coder == NORMAL) {
			return this.readNormals(reader, method, place, position);
		}
		return match (method) {
			PREDICT_DIFFERENCE => this.addDifferences(reader),
			PREDICT_PARALLELOGRAM => this.addParallelogram(reader, place),
			PREDICT_PARALLELOGRAMS => this.addParallelograms(reader, place),
			PREDICT_TEX_COORDS => this.addTexCoords(reader, place, position),
			_ => reader.fail(UNKNOWN),
		};
	}

	private readSymbols(reader: DracoReader, count: int32, positive: boolean): boolean {
		let symbols: uint32[];
		if (reader.byte() > 0) {
			symbols = dracoSymbols(reader, count, this.width);
		} else {
			const byteCount = reader.byte();
			if (byteCount > 4 || (byteCount as int64) * count > reader.left()) { return reader.fail(BROKEN); }
			symbols = new Array(count);
			for (let i: int32 = 0; i < count; i++) { symbols[i] = reader.word(byteCount); }
		}
		if (!reader.ok()) { return false; }
		const integers: int32[] = new Array(count);
		for (let i: int32 = 0; i < count; i++) {
			integers[i] = positive ? low32(symbols[i] as int64) : signedOf(symbols[i]);
		}
		this.integers = integers;
		return true;
	}

	// PredictionSchemeDeltaDecoder.
	private addDifferences(reader: DracoReader): boolean {
		const wrap = new Wrap(reader);
		if (!reader.ok()) { return false; }
		const values = this.integers;
		for (let i: int32 = 0; i < (values.length as int32); i++) {
			values[i] = wrap.corrected(reader, i < this.width ? 0 : values[i - this.width], values[i]);
		}
		return reader.ok();
	}

	// ComputeParallelogramPrediction into `predicted`: the corner across completes a parallelogram,
	// when its three values came before `entry`.
	private parallelogram(place: DracoPlace, corner: int32, entry: int32, predicted: int32[]): boolean {
		const table = place.table!;
		const across = table.opposite(corner);
		if (across < 0) { return false; }
		const valueOf = place.order.valueOf;
		const far = valueOf[table.vertexOf[across]];
		const next = valueOf[table.vertexOf[table.next(across)]];
		const previous = valueOf[table.vertexOf[table.previous(across)]];
		if (far >= entry || next >= entry || previous >= entry) { return false; }
		const width = this.width;
		const values = this.integers;
		for (let c: int32 = 0; c < width; c++) {
			predicted[c] = low32((values[next * width + c] as int64) + values[previous * width + c] - values[far * width + c]);
		}
		return true;
	}

	// Corrects entry `entry` from `predicted`, or from the entry before it.
	private settle(reader: DracoReader, wrap: Wrap, entry: int32, predicted: readonly int32[] | null): void {
		const width = this.width;
		const values = this.integers;
		for (let c: int32 = 0; c < width; c++) {
			const at = entry * width + c;
			const from: int32 = predicted !== null ? predicted[c] : (entry > 0 ? values[at - width] : 0);
			values[at] = wrap.corrected(reader, from, values[at]);
		}
	}

	// MeshPredictionSchemeParallelogramDecoder.
	private addParallelogram(reader: DracoReader, place: DracoPlace): boolean {
		const wrap = new Wrap(reader);
		if (!reader.ok()) { return false; }
		const predicted: int32[] = new Array(this.width);
		const corners = place.order.corners;
		for (let entry: int32 = 0; entry < (corners.length as int32); entry++) {
			const found = entry > 0 && this.parallelogram(place, corners[entry], entry, predicted);
			this.settle(reader, wrap, entry, found ? predicted : null);
		}
		return reader.ok();
	}

	// MeshPredictionSchemeConstrainedMultiParallelogramDecoder: the mean of up to four parallelograms
	// around the vertex, less those the encoder marked as across a crease.
	private addParallelograms(reader: DracoReader, place: DracoPlace): boolean {
		const table = place.table!;
		const creases: boolean[][] = [];
		for (let i = 0; i < 4; i++) {
			const count = reader.count();
			const marks: boolean[] = [];
			if (count > (table.vertexOf.length as int32)) { return reader.fail(BROKEN); }
			if (count > 0) {
				const flags = new DracoFlags(reader);
				if (!flags.open(reader)) { return false; }
				for (let j: int32 = 0; j < count; j++) { marks.push(flags.next()); }
			}
			creases.push(marks);
		}
		const wrap = new Wrap(reader);
		if (!reader.ok()) { return false; }
		const taken: int32[] = [0, 0, 0, 0];
		const width = this.width;
		const each: int32[][] = [new Array(width), new Array(width), new Array(width), new Array(width)];
		const mean: int32[] = new Array(width);
		const corners = place.order.corners;
		for (let entry: int32 = 0; entry < (corners.length as int32); entry++) {
			const found = entry > 0 ? this.parallelogramsAround(place, corners[entry], entry, each) : 0;
			let used: int32 = 0;
			for (let c: int32 = 0; c < width; c++) { mean[c] = 0; }
			for (let i: int32 = 0; i < found; i++) {
				const mark = taken[found - 1];
				taken[found - 1] = mark + 1;
				if (mark >= (creases[found - 1].length as int32)) { return reader.fail(BROKEN); }
				if (creases[found - 1][mark]) { continue; }
				used++;
				for (let c: int32 = 0; c < width; c++) { mean[c] = low32((mean[c] as int64) + each[i][c]); }
			}
			for (let c: int32 = 0; c < width && used > 1; c++) { mean[c] = mean[c] / used; }
			this.settle(reader, wrap, entry, used > 0 ? mean : null);
		}
		return reader.ok();
	}

	// The parallelograms of the corners around `start`, first to its left, then to its right.
	private parallelogramsAround(place: DracoPlace, start: int32, entry: int32, each: int32[][]): int32 {
		const table = place.table!;
		let found: int32 = 0;
		let toLeft = true;
		let corner = start;
		while (corner >= 0) {
			if (this.parallelogram(place, corner, entry, each[found])) {
				found++;
				if (found == 4) { break; }
			}
			corner = toLeft ? table.swingLeft(corner) : table.swingRight(corner);
			if (corner == start) { break; }
			if (corner < 0 && toLeft) {
				toLeft = false;
				corner = table.swingRight(start);
			}
		}
		return found;
	}

	// The position of the vertex that `entry` of another attribute belongs to.
	private positionAt(place: DracoPlace, entry: int32, out: int64[]): void {
		const at = this.place!.valueAt[place.order.points[entry]] * 3;
		for (let c: int32 = 0; c < 3; c++) { out[c] = this.integers[at + c] as int64; }
	}

	private isPosition(): boolean {
		return this.coder != RAW && this.width == 3 && this.integers.length > 0;
	}

	// MeshPredictionSchemeTexCoordsPortableDecoder: the triangle on the other side of the edge, laid
	// over this one by the shape of both in space.
	private addTexCoords(reader: DracoReader, place: DracoPlace, position: DracoValues | null): boolean {
		if (position === null || !position.isPosition() || this.width != 2) { return reader.fail(UNKNOWN); }
		const count = low32(reader.word() as int64);
		const flags = new DracoFlags(reader);
		if (count < 0 || count > (this.integers.length as int32)) { return reader.fail(BROKEN); }
		if (!flags.open(reader)) { return false; }
		const sides: boolean[] = new Array(count);
		let side = true;
		for (let i: int32 = 0; i < count; i++) {
			if (!flags.next()) { side = !side; }
			sides[i] = side;
		}
		const wrap = new Wrap(reader);
		if (!reader.ok()) { return false; }
		const table = place.table!;
		const corners = place.order.corners;
		const valueOf = place.order.valueOf;
		const predicted: int32[] = [0, 0];
		const values = this.integers;
		for (let entry: int32 = 0; entry < (corners.length as int32); entry++) {
			const next = valueOf[table.vertexOf[table.next(corners[entry])]];
			const previous = valueOf[table.vertexOf[table.previous(corners[entry])]];
			let found = false;
			if (next < entry && previous < entry) {
				if (values[next * 2] == values[previous * 2] && values[next * 2 + 1] == values[previous * 2 + 1]) {
					predicted[0] = values[next * 2];
					predicted[1] = values[next * 2 + 1];
					found = true;
				} else {
					found = this.overEdge(reader, place, position, entry, next, previous, sides, predicted);
					if (!reader.ok()) { return false; }
				}
			}
			if (!found && next < entry) {
				predicted[0] = values[next * 2];
				predicted[1] = values[next * 2 + 1];
				found = true;
			}
			this.settle(reader, wrap, entry, found ? predicted : null);
		}
		return reader.ok();
	}

	// MeshPredictionSchemeTexCoordsPortablePredictor::ComputePredictedValue over an edge of some length;
	// false for one of none in space.
	private overEdge(
		reader: DracoReader, place: DracoPlace, position: DracoValues,
		entry: int32, next: int32, previous: int32, sides: boolean[], predicted: int32[],
	): boolean {
		const tip: int64[] = [0, 0, 0];
		const from: int64[] = [0, 0, 0];
		const to: int64[] = [0, 0, 0];
		position.positionAt(place, entry, tip);
		position.positionAt(place, next, from);
		position.positionAt(place, previous, to);
		let squared: int64 = 0;
		let along: int64 = 0;
		let longest: int64 = 0;
		for (let c = 0; c < 3; c++) {
			const edge = to[c] - from[c];
			const reach = tip[c] - from[c];
			if (magnitude(edge) > FARTHEST || magnitude(reach) > FARTHEST) { return reader.fail("its positions are too far apart"); }
			squared += edge * edge;
			along += edge * reach;
			longest = Math.max(longest, magnitude(edge));
		}
		if (squared == 0) { return false; }
		const values = this.integers;
		const u = values[next * 2] as int64;
		const v = values[next * 2 + 1] as int64;
		const edgeU = (values[previous * 2] as int64) - u;
		const edgeV = (values[previous * 2 + 1] as int64) - v;
		if (Math.max(magnitude(u), magnitude(v)) > INT64_LIMIT / squared ||
			magnitude(along) > INT64_LIMIT / Math.max(magnitude(edgeU), magnitude(edgeV)) ||
			magnitude(along) > INT64_LIMIT / longest) {
			return reader.fail(BROKEN);
		}
		let apart: uint64 = 0;
		for (let c = 0; c < 3; c++) {
			const foot = from[c] + along * (to[c] - from[c]) / squared;
			apart += wrappedProduct(tip[c] - foot, tip[c] - foot);
		}
		const height = rootOf(apart * (squared as uint64));
		if (sides.length == 0) { return reader.fail(BROKEN); }
		const last = sides.pop()!;
		const footU = wrappedProduct(u, squared) + wrappedProduct(edgeU, along);
		const footV = wrappedProduct(v, squared) + wrappedProduct(edgeV, along);
		const offU = (edgeV as uint64) * height;
		const offV = (-edgeU as uint64) * height;
		predicted[0] = low32(int64Bits(last ? footU + offU : footU - offU) / squared);
		predicted[1] = low32(int64Bits(last ? footV + offV : footV - offV) / squared);
		return true;
	}

	private readNormals(reader: DracoReader, method: int32, place: DracoPlace, position: DracoValues | null): boolean {
		// PredictionSchemeNormalOctahedronCanonicalizedDecodingTransform::DecodeTransformData.
		const highest = low32(reader.word() as int64);
		const _center = reader.word();
		if (!reader.ok()) { return false; }
		const octahedron = new Octahedron();
		if (highest < 0 || highest % 2 == 0 || !octahedron.sized(bitsOf(highest))) { return reader.fail(BROKEN); }
		const values = this.integers;
		if (method == PREDICT_DIFFERENCE) {
			let previous: int32[] = [0, 0];
			for (let at: int32 = 0; at < (values.length as int32) && reader.ok(); at += 2) {
				octahedron.correct(reader, previous, values, at);
				previous = [values[at], values[at + 1]];
			}
			return reader.ok();
		}
		if (method != PREDICT_NORMAL || position === null || !position.isPosition()) { return reader.fail(UNKNOWN); }
		const flips = new DracoFlags(reader);
		if (!flips.open(reader)) { return false; }
		const corners = place.order.corners;
		for (let entry: int32 = 0; entry < (corners.length as int32) && reader.ok(); entry++) {
			const normal = position.normalAround(place, corners[entry]);
			octahedron.correct(reader, octahedron.fold(normal, flips.next()), values, entry * 2);
		}
		return reader.ok();
	}

	// MeshPredictionSchemeGeometricNormalPredictorArea: the sum of the normals of the triangles around
	// a corner's vertex, each as long as twice its area.
	private normalAround(place: DracoPlace, corner: int32): int64[] {
		const table = place.table!;
		const valueOf = place.order.valueOf;
		const center: int64[] = [0, 0, 0];
		const next: int64[] = [0, 0, 0];
		const previous: int64[] = [0, 0, 0];
		const sum: uint64[] = [0, 0, 0];
		this.positionAt(place, valueOf[table.vertexOf[corner]], center);
		table.around(corner, (each: int32): void => {
			this.positionAt(place, valueOf[table.vertexOf[table.next(each)]], next);
			this.positionAt(place, valueOf[table.vertexOf[table.previous(each)]], previous);
			for (let c = 0; c < 3; c++) {
				const d = (c + 1) % 3;
				const e = (c + 2) % 3;
				sum[c] += wrappedProduct(next[d] - center[d], previous[e] - center[e]) -
					wrappedProduct(next[e] - center[e], previous[d] - center[d]);
			}
		});
		const normal: int64[] = [int64Bits(sum[0]), int64Bits(sum[1]), int64Bits(sum[2])];
		// Broken positions may wrap to lengths whose sum fits no int64; an encoder makes none.
		const bound: int64 = 1 << 29;
		const longest: int64 = 3000000000000000000;
		if (normal.some((part: int64): boolean => part > longest || part < -longest)) { return [0, 0, 0]; }
		const length = magnitude(normal[0]) + magnitude(normal[1]) + magnitude(normal[2]);
		if (length <= bound) { return normal; }
		const over = length / bound;
		return [normal[0] / over, normal[1] / over, normal[2] / over];
	}

	// DecodeDataNeededByPortableTransform.
	readTransform(reader: DracoReader): boolean {
		if (this.coder == QUANTIZED) {
			for (let c: int32 = 0; c < this.components; c++) { this.least.push(reader.float()); }
			const range = reader.float();
			const bits = reader.byte();
			if (!reader.ok() || bits < 1 || bits > 30) { return reader.fail(BROKEN); }
			this.delta = range / (((1 << bits) - 1) as float32);
		} else if (this.coder == NORMAL && !this.octahedron.sized(reader.byte())) {
			return reader.fail(BROKEN);
		}
		return reader.ok();
	}

	// TransformAttributeToOriginalFormat, then a value for each point.
	bytes(): Vec<uint8> {
		const width = DATA_BYTES[this.dataType];
		const stride = width * this.components;
		const valueAt = this.place!.valueAt;
		const entries = this.coder == RAW ? Buffer.from(this.raw) : this.entryBytes(width, stride);
		let out: Vec<uint8> = new Array(valueAt.length * stride);
		for (let point: int32 = 0; point < (valueAt.length as int32); point++) {
			const from = valueAt[point] * stride;
			for (let i: int32 = 0; i < stride; i++) { out[point * stride + i] = entries[from + i]; }
		}
		return out;
	}

	private entryBytes(width: int32, stride: int32): Buffer {
		const entries = (this.integers.length as int32) / this.width;
		const out = Buffer.alloc(entries * stride);
		for (let entry: int32 = 0; entry < entries; entry++) {
			if (this.coder == NORMAL) {
				const direction = this.octahedron.direction(this.integers[entry * 2], this.integers[entry * 2 + 1]);
				for (let c: int32 = 0; c < 3; c++) { out.writeFloatLE(direction[c] as float64, entry * stride + c * 4); }
				continue;
			}
			for (let c: int32 = 0; c < this.components; c++) {
				const value = this.integers[entry * this.components + c];
				const at = entry * stride + c * width;
				if (this.coder == QUANTIZED) {
					const placed: float32 = (value as float32) * this.delta + this.least[c];
					out.writeFloatLE(placed as float64, at);
				} else {
					for (let i: int32 = 0; i < width; i++) { out[at + i] = (value >> (8 * i)) as uint8; }
				}
			}
		}
		return out;
	}
}
