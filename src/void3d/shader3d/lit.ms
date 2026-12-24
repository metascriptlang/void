import { Vec3f, Vec4f, builtin, discard, hook, normalize, vec3f, vec4f } from "../../shader/std";
import { LitBindings, LitKey, LitOutput, VertexBindings } from "./bindings";
import { VertexWorld } from "./phases";
import {
	LitAttributes,
	LitResidentAttributes,
	instanceWorld,
	morphVertex,
	placedIn,
	skinNormal,
	skinWorld,
} from "./vertex";
import { colorTransformed, toneMapped } from "./colour";
import { facingNormal, writtenAlpha } from "./materialFlags";
import {
	colorAddOf,
	colorMatrixOf,
	materialColorOf,
	materialOf,
	pbrOf,
	specularOf,
	tintedSurface,
} from "./materialReaders";
import { cubeMapped } from "./cubeMap";
import { fogged } from "./fog";
import { litShade, surfaceOf } from "./lighting";
import { pbrShade } from "./pbrShade";

export struct LitVaryings {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LitFragmentInput {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function litVs(input: LitAttributes, b: VertexBindings, key: LitKey): LitVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		const shape = morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) });
		placed = placedIn(matrix, shape);
		color = input.color;
	}
	const moved = hook(placed);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		baseColor: color,
		clip: b.vertexParams.viewProj * vec4f(moved.position, 1.0),
	};
}

export function litResidentVs(input: LitResidentAttributes, b: VertexBindings): LitVaryings {
	const row = b.keptRows[input.rowSlot];
	const matrix = instanceWorld(row.row0, row.row1, row.row2);
	const world = matrix * vec4f(input.position, 1.0);
	return {
		worldPosition: world.xyz,
		worldNormal: skinNormal(matrix, input.normal),
		baseColor: input.color * row.color,
		clip: b.vertexParams.viewProj * world,
	};
}

// PENDING3D: material-saturation-only
export function litFs(input: LitFragmentInput, b: LitBindings, key: LitKey): LitOutput {
	const params = materialOf(b, key);
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	const surfaceNormal = n;
	let surfaceColor = tintedSurface(b, key, input.baseColor);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	let shaded = vec4f(0.0);
	if (key.pbr) {
		const pbrValues = pbrOf(b, key).xyz;
		shaded = pbrShade(shaped, surfaceNormal, input.fragCoord.xy, b, key, pbrValues,
			specularOf(b, key));
	} else {
		shaded = litShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	return {
		color: vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a)),
		normal: vec4f(shaped.normal * 0.5 + 0.5, 1.0),
	};
}

export function shadowLitFs(input: LitFragmentInput, b: LitBindings, key: LitKey): void {
	if (key.cutout) {
		if (input.baseColor.a * materialColorOf(b, key).a < materialOf(b, key).w) {
			discard();
		}
	}
}
