// A box that holds every vertex of a mesh the GPU morphs, from a box of offsets a target instead of
// its vertices. The reference bounds such a mesh by its base alone, which culls one still in view.

import { Vec3, vec3 } from "../math/math3d";
import { Bounds3D, addPos } from "./bounds";
import { vertexCount } from "./meshData";
import { MorphPrimitiveData } from "./morphGeometry";

export function offsetBoxes(
	primitive: Readonly<MorphPrimitiveData>, targetCount: int32,
): Vec<Bounds3D> {
	const values: Readonly<Span<float32>> = primitive.targetVertexXyz;
	const width: int32 = primitive.base.vertexCount() * 9;
	let boxes: Vec<Bounds3D> = [];
	for (let target = 0; target < targetCount; target++) {
		let box: Bounds3D = Bounds3D.empty();
		for (let at = target * width; at < (target + 1) * width; at += 9) {
			addPos(box, values[at], values[at + 1], values[at + 2]);
		}
		boxes.push(box);
	}
	return boxes;
}

function low(weight: float32, least: float32, most: float32): float32 {
	return weight * (weight < 0.0 ? most : least);
}

function high(weight: float32, least: float32, most: float32): float32 {
	return weight * (weight < 0.0 ? least : most);
}

export function morphedCover(
	base: Bounds3D, boxes: Readonly<Span<Bounds3D>>, weights: Readonly<Span<float32>>,
): Bounds3D {
	let min: Vec3 = base.min;
	let max: Vec3 = base.max;
	for (let target = 0; target < boxes.length; target++) {
		const weight: float32 = weights[target];
		if (weight == 0.0) { continue; }
		const box: Bounds3D = boxes[target];
		min = min + vec3(low(weight, box.min.x, box.max.x), low(weight, box.min.y, box.max.y),
			low(weight, box.min.z, box.max.z));
		max = max + vec3(high(weight, box.min.x, box.max.x), high(weight, box.min.y, box.max.y),
			high(weight, box.min.z, box.max.z));
	}
	return { min, max };
}
