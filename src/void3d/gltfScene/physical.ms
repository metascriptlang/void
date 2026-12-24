import { DrawContext, reserveUniforms, writeUniforms } from "../draw";
import { AppMaterialFamily } from "../appMaterialFamily";
import { PHYSICAL_MAPS } from "../gltfPhysical";
import type { GltfPhysical } from "../gltfPhysical";
import { Material, Phase, withSegmentTextures, withSegments } from "../material";
import { PHYSICAL_PARAMS_LENGTH, PHYSICAL_UNIFORM_SLOT } from "../physicalParams";
import { TextureId } from "../texture";
import { GltfSceneError } from "./error";
import { GltfAssets } from "./assets";

// What physicalMaterial.ms draws a GltfPhysical with.
export interface PhysicalDrawing {
	family: () => AppMaterialFamily;
	// The block of PhysicalParams; `flags` as gpu3d.ms MATERIAL_DOUBLE_SIDED holds them.
	write: (physical: Readonly<GltfPhysical>, flags: float32, out: Span<float32>) => void;
	// One hold on the scene's copy, which a transmitting material reads.
	holdScene: (context: DrawContext) => TextureId | null;
}

let physicalDrawing: PhysicalDrawing | null = null;

export function drawPhysicalWith(drawing: PhysicalDrawing): void { physicalDrawing = drawing; }

export function physicalDrawingOf(): PhysicalDrawing | null { return physicalDrawing; }

// A material from a GltfPhysical, its key's own block in `material` already.
export function physicalMaterial(
	assets: GltfAssets,
	index: int32,
	physical: Readonly<GltfPhysical>,
	material: Material,
	flags: float32,
): Result<Material, GltfSceneError> {
	const context: DrawContext = assets.context;
	const drawing = physicalDrawing;
	if (drawing === null) { return Result.err(GltfSceneError.PhysicalOff); }
	let textures: Vec<TextureId> = [];
	for (let map = 0; map < PHYSICAL_MAPS; map++) {
		textures.push(assets.textures[
			map < physical.maps.length ? physical.maps[map].texture : physical.white
		]);
	}
	const base: TextureId = textures[0];
	textures.shift();
	let shown: Material = { ...material, texture: base };
	if (physical.transmits) {
		const behind = drawing.holdScene(context);
		if (behind === null) { return Result.err(GltfSceneError.TextureRefused); }
		assets.textures.push(behind);
		textures[PHYSICAL_MAPS - 2] = behind;
		shown = { ...shown, phase: Phase.Alpha, layer: -1 };
	}
	const reserved = reserveUniforms(context, PHYSICAL_UNIFORM_SLOT, PHYSICAL_PARAMS_LENGTH);
	if (!reserved.ok) { return Result.err(GltfSceneError.UniformsFull); }
	assets.physical.push({ material: index, flags: flags, block: reserved.value });
	let values: Vec<float32> = new Array(PHYSICAL_PARAMS_LENGTH);
	drawing.write(physical, flags, values);
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	return Result.ok(shown
		.withSegments(drawing.family(), reserved.value)
		.withSegmentTextures(textures));
}
