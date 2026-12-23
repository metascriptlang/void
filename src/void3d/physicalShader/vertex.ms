import {
	Vec3f,
	Vec4f,
	builtin,
	length,
	transpose,
	upperLeft3x3,
	vec3f,
	vec4f,
} from "../../shader/std";
import {
	LitKey,
	TexturedAttributes,
	VertexBindings,
	handednessOf,
	instanceWorld,
	skinNormal,
	skinWorld,
} from "../shader3d";

// `physScale` is the model matrix's scale per axis, which a volume's thickness is measured in;
// `clipX`, `clipY` and `clipW` are the camera's rows, for where a refracted ray leaves the screen.
export struct PhysicalVaryings {
	worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUvs: Vec4f;
	vertexColor: Vec4f;
	physScale: Vec3f;
	clipX: Vec4f;
	clipY: Vec4f;
	clipW: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct PhysicalFragmentInput {
	worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUvs: Vec4f;
	vertexColor: Vec4f;
	physScale: Vec3f;
	clipX: Vec4f;
	clipY: Vec4f;
	clipW: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function physicalVs(
	input: TexturedAttributes, b: VertexBindings, key: LitKey,
): PhysicalVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	const world = matrix * vec4f(input.position, 1.0);
	const linear = upperLeft3x3(matrix);
	const rows = transpose(b.vertexParams.viewProj);
	let tangent = vec4f(0.0);
	if (key.normalMap) {
		tangent = vec4f(linear * input.tangent.xyz, input.tangent.w * handednessOf(matrix));
	}
	let uvB = input.uv;
	if (key.occlusionUvB) {
		uvB = input.uvB;
	}
	return {
		worldTangent: tangent,
		worldPosition: world.xyz,
		worldNormal: skinNormal(matrix, input.normal),
		surfaceUvs: vec4f(input.uv.x, input.uv.y, uvB.x, uvB.y),
		vertexColor: color,
		physScale: vec3f(length(linear.columns[0]), length(linear.columns[1]),
			length(linear.columns[2])),
		clipX: rows.columns[0],
		clipY: rows.columns[1],
		clipW: rows.columns[3],
		clip: b.vertexParams.viewProj * world,
	};
}
