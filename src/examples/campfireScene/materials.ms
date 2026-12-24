import { GROUND } from "../campfireColours";
import { MATERIAL_UNIFORM_SLOT, MATERIAL_SATURATION, Program } from "../../void3d/gpu3d";
import { RenderState, Face, Compare } from "../../gpu/state";
import { Material, Phase, UniformBlock } from "../../void3d/material";
import { MaterialId, addMaterial, reserveUniforms, writeUniforms } from "../../void3d/draw";
import { Vec4, vec4, identity } from "../../math/math3d";
import { Rgba } from "../../void3d/meshData";
import { CampfireError, bailedAt, context } from "./stage";

export const LIGHT_LEVELS: float32 = 4.0;

// Lit geometry, grass and one flame, all opaque (the billboards discard their transparent
// texels). The spike draws unculled, depth-tested with LessEqual.
export const UNCULLED: RenderState = RenderState.defaults()
	.withCulling(Face.None)
	.withDepth(true, Compare.LessEqual);

let groundSaturation: float32 = 0.0;
let groundGreyOnCpu: boolean = false;

// The ground's saturation: on a lit material of its own, or, with `onCpu`, baked into its vertex
// colours through colorSaturated while it keeps the scene's material. 0 leaves it alone.
export function configureCampfireGreyGround(saturation: float32, onCpu: boolean): void {
	groundSaturation = saturation;
	groundGreyOnCpu = onCpu;
}

export function toonBlock(
	slot: int32,
	values: Readonly<Span<float32>>,
): Result<UniformBlock, CampfireError> {
	const reserved = reserveUniforms(context, slot, values.length as int32);
	if (!reserved.ok || !writeUniforms(context, reserved.value, values).ok) {
		return Result.err(bailedAt("the toon blocks"));
	}
	return Result.ok(reserved.value);
}

export function litValues(saturation: float32): Vec<float32> {
	let values: Vec<float32> = [LIGHT_LEVELS, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	values[MATERIAL_SATURATION] = saturation;
	return values;
}

export function litMaterial(block: UniformBlock): Result<MaterialId, CampfireError> {
	const added = addMaterial(context, {
		...Material.plain(Program.Lit, UNCULLED, Phase.Opaque),
		uniforms: block,
	});
	if (!added.ok) { return Result.err(bailedAt("a lit material")); }
	return Result.ok(added.value);
}

export function groundMaterial(lit: MaterialId): Result<MaterialId, CampfireError> {
	if (groundSaturation == 0.0 || groundGreyOnCpu) { return Result.ok(lit); }
	return litMaterial(try toonBlock(MATERIAL_UNIFORM_SLOT, litValues(groundSaturation)));
}

export function groundColor(): Rgba {
	if (!groundGreyOnCpu) { return GROUND; }
	const base: Vec4 = vec4(GROUND.red, GROUND.green, GROUND.blue, 1.0);
	const grey: Vec4 = base * identity().colorSaturated(groundSaturation);
	return { red: grey.x, green: grey.y, blue: grey.z, alpha: GROUND.alpha };
}
