import { Vec3f, Vec4f, binding, builtin, normalize, select, vec3f, vec4f } from "../../shader/std";
import { FrameParams } from "./sceneBlocks";
import { LitKey, VertexBindings } from "./bindings";
import {
	LitAttributes,
	instanceWorld,
	morphVertex,
	placedIn,
	skinNormal,
	skinWorld,
} from "./vertex";
import { toneMapped } from "./colour";

export struct OutlineBindings {
	@binding(6) frameParams: FrameParams;
}

export struct OutlineVaryings {
	flatColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct OutlineFragmentInput {
	flatColor: Vec4f;
}

export function outlinePosition(world: Vec3f, normal: Vec3f, size: float32): Vec4f {
	return vec4f(world + normalize(normal) * size, 1.0);
}

export function outlineDepth(clip: Vec4f, distance: float32, reversed: boolean): Vec4f {
	const nearer = select(-distance, distance, reversed);
	return vec4f(clip.x, clip.y, clip.z + nearer * clip.w, clip.w);
}

export function outlineVs(input: LitAttributes, b: VertexBindings, key: LitKey): OutlineVaryings {
	const shape = b.outlineParams.outlineShape;
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		const pushed = outlinePosition(placed.position, placed.normal, shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y,
				b.vertexParams.cameraPosition.w < 0.0),
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		const pushed = outlinePosition(world.xyz, skinNormal(matrix, input.normal), shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y,
				b.vertexParams.cameraPosition.w < 0.0),
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		const pushed = outlinePosition(world.xyz, skinNormal(matrix, input.normal), shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y,
				b.vertexParams.cameraPosition.w < 0.0),
		};
	}
}

export function outlineFs(input: OutlineFragmentInput, b: OutlineBindings): Vec4f {
	return vec4f(toneMapped(input.flatColor.rgb, b.frameParams.frame), input.flatColor.a);
}
