import { Compare, Wrap } from "../../gpu/state";
import { Vec4f } from "./floatVectors";
import { Vec4i, Vec4u } from "./vectors";

export function checkedLayer(op: string, layer: int32, layers: int32): void {
	if (layer < 0 || layer >= layers) {
		throw new Error(op + ": the layer is outside the texture");
	}
}

// The index of a texel's first component in texels that run slice by slice, four to a texel.
export function texelFirst(
	op: string,
	width: int32,
	height: int32,
	depth: int32,
	x: int32,
	y: int32,
	z: int32,
): int32 {
	if (x < 0 || y < 0 || z < 0 || x >= width || y >= height || z >= depth) {
		throw new Error(op + ": the texel is outside the texture");
	}
	return ((z * height + y) * width + x) * 4;
}

export function sliceTexels(texels: float32[], first: int32, count: int32): float32[] {
	let slice: float32[] = [];
	for (let i = 0; i < count; i++) { slice.push(texels[first + i]); }
	return slice;
}

// The Vulkan specification's "Wrapping Operation", on a texel index.
export function wrapped(i: int32, size: int32, wrap: Wrap): int32 {
	return match (wrap) {
		Wrap.Clamp => Math.min(Math.max(i, 0), size - 1),
		Wrap.Repeat => (i % size + size) % size,
		Wrap.Mirror => mirrored((i % (2 * size) + 2 * size) % (2 * size) - size, size),
	};
}

function mirrored(a: int32, size: int32): int32 { return size - 1 - (a >= 0 ? a : -(1 + a)); }

export function texelIndex(at: float32): int32 {
	const i = Math.floor(at);
	if (!(Math.abs(i) < 1.0e9)) {
		unreachable("textureSample: the coordinate is not finite, or past any texel index");
	}
	return i as int32;
}

export function depthPasses(compare: Compare, reference: float32, depth: float32): float32 {
	const passes = match (compare) {
		Compare.Always => true,
		Compare.Never => false,
		Compare.Equal => reference == depth,
		Compare.NotEqual => reference != depth,
		Compare.Greater => reference > depth,
		Compare.GreaterEqual => reference >= depth,
		Compare.Less => reference < depth,
		Compare.LessEqual => reference <= depth,
	};
	return passes ? 1.0 : 0.0;
}

export function storeTexel(texels: float32[], first: int32, value: Vec4f): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

export function loadTexel(texels: float32[], first: int32): Vec4f {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}

export function storeTexel(texels: uint32[], first: int32, value: Vec4u): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

export function loadTexel(texels: uint32[], first: int32): Vec4u {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}

export function storeTexel(texels: int32[], first: int32, value: Vec4i): void {
	texels[first] = value.x;
	texels[first + 1] = value.y;
	texels[first + 2] = value.z;
	texels[first + 3] = value.w;
}

export function loadTexel(texels: int32[], first: int32): Vec4i {
	return { x: texels[first], y: texels[first + 1], z: texels[first + 2], w: texels[first + 3] };
}
