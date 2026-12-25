import { Mat4, Vec4, identity, srgbToLinear, linearToSrgb } from "../math/math3d";
import { RenderState, FilterMode, Wrap } from "../gpu/state";
import { SWAPCHAIN_LAYOUT, RenderTarget } from "../gpu/target";
import { PixelFormat, contextGeneration } from "../gpu/door";
import { BINDING_VIEW, BINDING_SAMPLER } from "../gpu/draw";
import { Texture, DetachedHandles } from "../gpu/texture";
import {
	Program,
	VertexLayout,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	ProgramKey,
	EMISSIVE_LENGTH,
	EMISSIVE_VIEW_SLOT,
	NORMAL_VIEW_SLOT,
} from "../void3d/gpu3d";
import { Material, Phase, UniformBlock, movingDefaults } from "../void3d/material";
import {
	TextureData, TextureId, TextureUploadError, TextureAlpha, NO_TEXTURE,
} from "../void3d/texture";
import { UniformError } from "../void3d/uniformPool";
import {
	DrawContext,
	DrawItem,
	MeshId,
	MaterialId,
	MaterialError,
	HandleError,
	addMaterial,
	addTexture,
	addTargetTexture,
	retainTexture,
	releaseTexture,
	rebuildTextures,
	buryDoomed,
	samplerSlot,
	reserveUniforms,
	writeUniforms,
} from "../void3d/draw";
import {
	Renderer,
	RendererError,
	RENDERER_UNIFORM_LENGTH,
	beginFrame,
	drawScreen,
} from "../void3d/renderer";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
	renderFrame,
} from "../void3d/forwardRenderer";
import {
	PixelArtRenderer,
	PixelArtSettings,
	PixelArtLook,
	PixelArtError,
	PIXEL_ART_UNIFORM_LENGTH,
	renderFrame as renderPixelArt,
} from "../void3d/pixelArtRenderer";
import { LowResView } from "../void3d/blit";
import { added, addedOwner, loseTextureAt, litShape } from "./drawHelpers";
import { ImageId, ImageViewId, NO_IMAGE, NO_SAMPLER, NO_VIEW, SamplerId } from "../gpu/handles";

let FIRST_SLOT: TextureId = { store: 0, index: 0, generation: 1 };

function firstSlotOf(context: DrawContext): TextureId {
	return { ...FIRST_SLOT, store: context.serial };
}

function sized(width: int32, height: int32, pixels: int32): TextureData {
	let words: uint32[] = new Array(pixels);
	for (let i = 0; i < pixels; i++) { words[i] = 0xFFFFFFFF; }
	return {
		pixels: words,
		width: width,
		height: height,
		filter: FilterMode.Nearest,
		wrap: Wrap.Repeat,
	};
}

function texturedLit(context: DrawContext): Material {
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const plain: Material =
		Material.plain(Program.LitTextured, RenderState.defaults(), Phase.Opaque);
	return { ...plain, uniforms: block.value };
}

function materialError(result: Result<MaterialId, MaterialError>): MaterialError {
	return result.ok ? MaterialError.ReleasedUniforms : result.error;
}

function texturedItem(context: DrawContext, material: MaterialId): DrawItem {
	const world: Mat4 = identity();
	const mesh: MeshId = added(context, { ...litShape(), layout: VertexLayout.LitTextured });
	return { mesh: mesh, material: material, world: world };
}

test "texture data is well formed only with a positive size and one word per pixel" {
	assert sized(2, 2, 4).isWellFormed();
	assert sized(3, 1, 3).isWellFormed();
	assert !sized(0, 2, 0).isWellFormed();
	assert !sized(-2, -2, 4).isWellFormed();
	assert !sized(2, 2, 3).isWellFormed() && !sized(2, 2, 5).isWellFormed();
	assert !TextureData.empty().isWellFormed();
}

test "a texture of the wrong size is refused before anything is made, and takes no slot" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const refused: Result<TextureId, TextureUploadError> = addTexture(context, sized(2, 2, 3));
	assert !refused.ok && refused.error == TextureUploadError.BadSize;
	assert context.liveTextures() == 0 && context.textures.length == 0;
	assert context.textureSlots.generations.length == 0 && rebuildTextures(context) == 0;
}

test "a target texture refuses a target with no texture view or no GPU objects, taking no slot" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const unsampled: Result<TextureId, TextureUploadError> = addTargetTexture(
		context, RenderTarget.unallocated(PixelFormat.Rgba8, false),
		FilterMode.Linear, Wrap.Clamp, TextureAlpha.Premultiplied,
	);
	assert !unsampled.ok && unsampled.error == TextureUploadError.TargetNotSampled;
	const empty: Result<TextureId, TextureUploadError> = addTargetTexture(
		context, RenderTarget.unallocated(PixelFormat.Rgba8, true),
		FilterMode.Linear, Wrap.Clamp, TextureAlpha.Premultiplied,
	);
	assert !empty.ok && empty.error == TextureUploadError.TargetNotAllocated;
	assert context.liveTextures() == 0 && context.textures.length == 0;
}

test "a premultiplied half-red texel decodes to linear 1 and draws red 128 over black" {
	const stored: float32 = (128.0 / 255.0) as float32;
	const straight: float32 = stored / stored;
	assert straight == 1.0 && srgbToLinear(straight) == 1.0;
	const misread: float32 = srgbToLinear(stored);
	console.log(`a premultiplied 128 read as straight decodes to ${misread}`);
	assert misread > 0.215 && misread < 0.217;
	const output: float32 = linearToSrgb(srgbToLinear(straight)) * stored;
	assert (Math.round(output * 255.0) as int32) == 128;
	assert (Math.round(linearToSrgb(srgbToLinear(straight)) * 255.0) as int32) == 255;
}

test "no texture has generation 0, so the empty id names none" {
	assert !NO_TEXTURE.isTexture() && FIRST_SLOT.isTexture();
	const plain: Material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque);
	assert !plain.namesTexture() && plain.texture == NO_TEXTURE;
}

test "a texture id that names nothing is refused by every hold" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const retained: Result<int32, HandleError> = retainTexture(context, firstSlotOf(context));
	assert !retained.ok && retained.error == HandleError.StaleTexture;
	const released: Result<int32, HandleError> = releaseTexture(context, firstSlotOf(context));
	assert !released.ok && released.error == HandleError.StaleTexture;
	const slot: TextureId = firstSlotOf(context);
	assert !context.hasTexture(slot) && context.texturePinned(slot) == 0;
	const foreign: Result<int32, HandleError> = releaseTexture(context, FIRST_SLOT);
	assert !foreign.ok && foreign.error == HandleError.ForeignTexture;
}

test "a material naming a texture refuses a view or sampler at slot 0 too, and a stale one" {
	const context: DrawContext = DrawContext.withUniformCapacity(MATERIAL_UNIFORM_LENGTH);
	const material: Material = { ...texturedLit(context), texture: firstSlotOf(context) };
	const viewToo: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...material, texture0: 7 as ImageViewId });
	assert materialError(viewToo) == MaterialError.TextureNamedTwice;
	const samplerToo: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...material, sampler0: 7 as SamplerId });
	assert materialError(samplerToo) == MaterialError.TextureNamedTwice;
	const stale: Result<MaterialId, MaterialError> = addMaterial(context, material);
	assert materialError(stale) == MaterialError.StaleTexture;
	assert context.liveMaterials() == 0;
	const withoutTexture: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...material, texture: NO_TEXTURE });
	assert withoutTexture.ok;
}

test "the core takes a textured material with no texture, and refuses half a binding or a changed one" {
	const capacity: int32 = RENDERER_UNIFORM_LENGTH + 4 * MATERIAL_UNIFORM_LENGTH;
	const context: DrawContext = DrawContext.withUniformCapacity(capacity);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	const core: Renderer = created.value;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const bare: Result<MaterialId, MaterialError> = addMaterial(context, texturedLit(context));
	assert bare.ok;
	if (!bare.ok) { return; }
	let bareItems: Vec<DrawItem> = [texturedItem(context, bare.value)];
	const unset: Result<boolean, RendererError> =
		beginFrame(core, bareItems, shortCamera, lights);
	assert !unset.ok && unset.error == RendererError.CameraBlockLength;
	const unsampled: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...texturedLit(context), texture0: 1 as ImageViewId });
	assert unsampled.ok;
	if (!unsampled.ok) { return; }
	let unsampledItems: Vec<DrawItem> = [texturedItem(context, unsampled.value)];
	const half: Result<boolean, RendererError> =
		beginFrame(core, unsampledItems, camera, lights);
	assert !half.ok && half.error == RendererError.MaterialTexture;
	const raw: Result<MaterialId, MaterialError> =
		addMaterial(
			context,
			{ ...texturedLit(context), texture0: 1 as ImageViewId, sampler0: 1 as SamplerId },
		);
	assert raw.ok;
	if (!raw.ok) { return; }
	let rawItems: Vec<DrawItem> = [texturedItem(context, raw.value)];
	const rawFrame: Result<boolean, RendererError> =
		beginFrame(core, rawItems, shortCamera, lights);
	assert !rawFrame.ok && rawFrame.error == RendererError.CameraBlockLength;
	context.materials[bare.value.index].texture = firstSlotOf(context);
	const swapped: Result<boolean, RendererError> =
		beginFrame(core, bareItems, camera, lights);
	assert !swapped.ok && swapped.error == RendererError.TextureReplaced;
	assert core.generation == 0 && core.drawn.length == 0;
}

test "the forward preset passes a replaced texture on by name" {
	const capacity: int32 = FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH;
	const context: DrawContext = DrawContext.withUniformCapacity(capacity);
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, background);
	assert created.ok;
	if (!created.ok) { return; }
	const forward: ForwardRenderer = created.value;
	const material: Result<MaterialId, MaterialError> = addMaterial(context, texturedLit(context));
	assert material.ok;
	if (!material.ok) { return; }
	context.materials[material.value.index].texture = firstSlotOf(context);
	let items: Vec<DrawItem> = [texturedItem(context, material.value)];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const refused: Result<int32, ForwardError> =
		renderFrame(forward, items, camera, lights, 640, 480);
	assert !refused.ok && refused.error == ForwardError.TextureReplaced;
	assert forward.core.generation == 0 && forward.colorTarget.image == NO_IMAGE;
}

test "a material names a texture only on a program that reads one at slot 0" {
	const context: DrawContext = DrawContext.withUniformCapacity(MATERIAL_UNIFORM_LENGTH);
	const lit: Material = {
		...texturedLit(context),
		program: ProgramKey.of(Program.Lit),
		texture: firstSlotOf(context),
	};
	assert materialError(addMaterial(context, lit)) == MaterialError.TextureNotSampled;
	const particle: Material = {
		...Material.plain(Program.Particle, RenderState.defaults(), Phase.Opaque),
		texture: firstSlotOf(context),
	};
	assert materialError(addMaterial(context, particle)) == MaterialError.TextureNotSampled;
	assert context.liveMaterials() == 0;
	let copy: Material = {
		...Material.plain(Program.Copy, RenderState.defaults(), Phase.Opaque),
		texture: firstSlotOf(context),
	};
	assert materialError(addMaterial(context, copy)) == MaterialError.StaleTexture;
}

test "each filter and wrap has a sampler slot of its own" {
	let taken: Vec<int32> = [0, 0, 0, 0, 0, 0];
	const filters: Vec<FilterMode> = [FilterMode.Nearest, FilterMode.Linear];
	const wraps: Vec<Wrap> = [Wrap.Clamp, Wrap.Repeat, Wrap.Mirror];
	for (const filter of filters) {
		for (const wrap of wraps) {
			const slot: int32 = samplerSlot(filter, wrap);
			assert slot >= 0 && slot < 6;
			taken[slot] = taken[slot] + 1;
		}
	}
	for (const count of taken) { assert count == 1; }
}

test "a screen draw refuses a material whose texture changed" {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	const core: Renderer = created.value;
	const copy: Material = Material.plain(Program.Copy, RenderState.defaults(), Phase.Opaque);
	const added: Result<MaterialId, MaterialError> = addMaterial(context, copy);
	assert added.ok;
	if (!added.ok) { return; }
	context.materials[added.value.index].texture = firstSlotOf(context);
	const drawn: Result<int32, RendererError> =
		drawScreen(core, added.value, SWAPCHAIN_LAYOUT);
	assert !drawn.ok && drawn.error == RendererError.TextureReplaced;
}

test "both presets refuse a frame whose own screen material's texture changed" {
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	let none: Vec<DrawItem> = [];
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const forwardContext: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH);
	const forward: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(forwardContext, background);
	assert forward.ok;
	if (!forward.ok) { return; }
	const copy: ForwardRenderer = forward.value;
	forwardContext.materials[copy.copyMaterial.index].texture = firstSlotOf(forwardContext);
	const copied: Result<int32, ForwardError> =
		renderFrame(copy, none, camera, lights, 640, 480);
	assert !copied.ok && copied.error == ForwardError.TextureReplaced;
	const look: PixelArtLook = {
		background: background,
		outline: {
			depthThreshold: 0.006,
			normalThreshold: 0.6,
			depthShade: 0.55,
			normalShade: 1.35,
		},
		fog: { start: 0.5, end: 0.8, strength: 0.0, color: background },
		saturation: 0.0,
	};
	const view: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
	for (const post of [true, false]) {
		const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
		const created: Result<PixelArtRenderer, PixelArtError> =
			PixelArtRenderer.create(context, PixelArtSettings.full(), look);
		assert created.ok;
		if (!created.ok) { return; }
		const preset: PixelArtRenderer = created.value;
		const screen: MaterialId = post ? preset.postMaterial : preset.blitMaterial;
		context.materials[screen.index].texture = firstSlotOf(context);
		const drawn: Result<int32, PixelArtError> =
			renderPixelArt(preset, none, camera, lights, view);
		assert !drawn.ok && drawn.error == PixelArtError.TextureReplaced;
		assert preset.core.generation == 0;
	}
}

// A LitTextured material of `key` over a block of its length, its base texture a raw view.
function movingLit(context: DrawContext, key: ProgramKey): Material {
	let values: Vec<float32> =
		key.moves() ? movingDefaults(key) : [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (key.emissive) {
		for (let i = 0; i < EMISSIVE_LENGTH; i++) { values.push(1.0); }
	}
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!block.ok) { unreachable; }
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	return {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		texture0: 1 as ImageViewId, sampler0: 1 as SamplerId, uniforms: block.value,
	};
}

test "a back or noise texture is refused off its program, beside a raw view, or unissued" {
	const context: DrawContext = DrawContext.withUniformCapacity(1024);
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured);
	const back: ProgramKey = plain.withBackTexture();
	const dissolve: ProgramKey = plain.withDissolve();
	const slot: TextureId = firstSlotOf(context);
	const unsampled: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, dissolve), backTexture: slot });
	assert materialError(unsampled) == MaterialError.TextureNotSampled;
	const noNoise: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, back), dissolveTexture: slot });
	assert materialError(noNoise) == MaterialError.TextureNotSampled;
	const twiceBack: Result<MaterialId, MaterialError> = addMaterial(context, {
		...movingLit(context, back), backTexture: slot, texture1: 3 as ImageViewId,
	});
	assert materialError(twiceBack) == MaterialError.TextureNamedTwice;
	const twiceNoise: Result<MaterialId, MaterialError> = addMaterial(context, {
		...movingLit(context, dissolve), dissolveTexture: slot, sampler1: 3 as SamplerId,
	});
	assert materialError(twiceNoise) == MaterialError.TextureNamedTwice;
	const foreign: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, back), backTexture: FIRST_SLOT });
	assert materialError(foreign) == MaterialError.ForeignTexture;
	const stale: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, dissolve), dissolveTexture: slot });
	assert materialError(stale) == MaterialError.StaleTexture;
	assert context.liveMaterials() == 0;
}

test "the core takes a moving material with no back or noise texture, and refuses a replaced one" {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + 256);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	const core: Renderer = created.value;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const back: ProgramKey = ProgramKey.of(Program.LitTextured).withBackTexture();
	const dissolve: ProgramKey = ProgramKey.of(Program.LitTextured).withDissolve();
	for (const key of [back, dissolve]) {
		const bare: Result<MaterialId, MaterialError> = addMaterial(context, movingLit(context, key));
		assert bare.ok;
		if (!bare.ok) { return; }
		let items: Vec<DrawItem> = [texturedItem(context, bare.value)];
		const unset: Result<boolean, RendererError> = beginFrame(core, items, shortCamera, lights);
		assert !unset.ok && unset.error == RendererError.CameraBlockLength;
		const raw: Material = {
			...movingLit(context, key),
			texture1: 2 as ImageViewId, texture2: 2 as ImageViewId, sampler1: 2 as SamplerId,
		};
		const bound: Result<MaterialId, MaterialError> = addMaterial(context, raw);
		assert bound.ok;
		if (!bound.ok) { return; }
		let boundItems: Vec<DrawItem> = [texturedItem(context, bound.value)];
		const reached: Result<boolean, RendererError> =
			beginFrame(core, boundItems, shortCamera, lights);
		assert !reached.ok && reached.error == RendererError.CameraBlockLength;
		if (key.backTexture) {
			context.materials[bound.value.index].backTexture = firstSlotOf(context);
		} else {
			context.materials[bound.value.index].dissolveTexture = firstSlotOf(context);
		}
		const swapped: Result<boolean, RendererError> =
			beginFrame(core, boundItems, camera, lights);
		assert !swapped.ok && swapped.error == RendererError.TextureReplaced;
	}
	assert core.generation == 0;
}

test "an emissive or normal map is refused off its program, beside a raw view, or unissued" {
	const context: DrawContext = DrawContext.withUniformCapacity(1024);
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured);
	const emissive: ProgramKey = plain.withEmissive();
	const normal: ProgramKey = plain.withNormalMap();
	const slot: TextureId = firstSlotOf(context);
	const noEmission: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, normal), emissiveTexture: slot });
	assert materialError(noEmission) == MaterialError.TextureNotSampled;
	const noNormals: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, emissive), normalTexture: slot });
	assert materialError(noNormals) == MaterialError.TextureNotSampled;
	const twice: Result<MaterialId, MaterialError> = addMaterial(context, {
		...movingLit(context, emissive), emissiveTexture: slot, texture3: 3 as ImageViewId,
	});
	assert materialError(twice) == MaterialError.TextureNamedTwice;
	const foreign: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, normal), normalTexture: FIRST_SLOT });
	assert materialError(foreign) == MaterialError.ForeignTexture;
	const stale: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, emissive), emissiveTexture: slot });
	assert materialError(stale) == MaterialError.StaleTexture;
	assert context.liveMaterials() == 0;
}

test "the core takes an emissive or normal-mapped material with no map" {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + 256);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	const core: Renderer = created.value;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const emissive: ProgramKey = ProgramKey.of(Program.LitTextured).withEmissive();
	const bare: Result<MaterialId, MaterialError> =
		addMaterial(context, movingLit(context, emissive));
	assert bare.ok;
	if (!bare.ok) { return; }
	let items: Vec<DrawItem> = [texturedItem(context, bare.value)];
	const unset: Result<boolean, RendererError> = beginFrame(core, items, shortCamera, lights);
	assert !unset.ok && unset.error == RendererError.CameraBlockLength;
	const raw: Result<MaterialId, MaterialError> =
		addMaterial(context, { ...movingLit(context, emissive), texture3: 2 as ImageViewId });
	assert raw.ok;
	if (!raw.ok) { return; }
	let rawItems: Vec<DrawItem> = [texturedItem(context, raw.value)];
	const reached: Result<boolean, RendererError> = beginFrame(core, rawItems, shortCamera, lights);
	assert !reached.ok && reached.error == RendererError.CameraBlockLength;
	const normal: ProgramKey = ProgramKey.of(Program.LitTextured).withNormalMap();
	const unmapped: Result<MaterialId, MaterialError> =
		addMaterial(context, movingLit(context, normal));
	assert unmapped.ok;
	if (!unmapped.ok) { return; }
	const tangentMesh: MeshId =
		added(context, { ...litShape(), layout: VertexLayout.LitTexturedTangent });
	const world: Mat4 = identity();
	let tangentItems: Vec<DrawItem> =
		[{ mesh: tangentMesh, material: unmapped.value, world: world }];
	const noMap: Result<boolean, RendererError> =
		beginFrame(core, tangentItems, shortCamera, lights);
	assert !noMap.ok && noMap.error == RendererError.CameraBlockLength;
	let plainItems: Vec<DrawItem> = [texturedItem(context, unmapped.value)];
	const wrongLayout: Result<boolean, RendererError> = beginFrame(core, plainItems, camera, lights);
	assert !wrongLayout.ok && wrongLayout.error == RendererError.VertexLayout;
	assert core.generation == 0;
}

test "a freed texture gives its handles to buryDoomed and closes its owner without destroying" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const owner: Texture = Texture.adopt(NO_IMAGE, 77 as ImageViewId, 1, 1);
	const id: TextureId = addedOwner(context, owner);
	assert context.liveTextures() == 1 && rebuildTextures(context) == 0;
	assert releaseTexture(context, id).ok;
	assert owner.isClosed() && owner.view == NO_VIEW && owner.generation == 0;
	assert context.liveTextures() == 0 && context.doomedTextures.length == 1;
	assert context.doomedTextures[0].view == (77 as uint32) &&
		context.doomedTextures[0].generation == contextGeneration();
	assert buryDoomed(context, contextGeneration() + 1) == 0;
	assert context.doomedTextures.length == 0;
}

test "detach leaves the texture closed and returns the handles of an adopted one" {
	const owner: Texture = Texture.adopt(3 as ImageId, 9 as ImageViewId, 2, 2);
	const handles: DetachedHandles = owner.detach();
	assert handles.image == (3 as uint32) && handles.view == (9 as uint32) &&
		handles.generation == contextGeneration();
	assert owner.isClosed() && owner.view == NO_VIEW && owner.image == NO_IMAGE &&
		owner.generation == 0;
}

test "a freed texture's slot holds no owner, and its id is refused as stale" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const id: TextureId = addedOwner(context, Texture.adopt(NO_IMAGE, 5 as ImageViewId, 1, 1));
	assert releaseTexture(context, id).ok;
	assert buryDoomed(context, contextGeneration() + 1) == 0;
	assert !context.hasTexture(id) && context.textures[id.index].texture === null;
	const again: Result<int32, HandleError> = releaseTexture(context, id);
	assert !again.ok && again.error == HandleError.StaleTexture;
}

test "a texture whose image is of an older context is not ready until it is remade" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const id: TextureId = addedOwner(context, Texture.adopt(NO_IMAGE, 77 as ImageViewId, 1, 1));
	assert context.textureReady(id.index);
	loseTextureAt(context, id.index);
	assert !context.textureReady(id.index);
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { MeshData, MeshError, Rgba, addTangents, addTexturedQuad } from "../void3d/meshData";
	import { MeshUploadError, addMeshData } from "../void3d/draw";
	import { endPrepared, prepareFrame } from "../void3d/forwardRenderer";
	import { vec3 } from "../math/math3d";

	function mappedQuad(context: DrawContext, tangents: boolean): MeshId {
		let data: MeshData = MeshData.withUvs();
		const white: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		const built: Result<int32, MeshError> = addTexturedQuad(
			data, vec3(-1.0, -1.0, 0.0), vec3(1.0, -1.0, 0.0), vec3(1.0, 1.0, 0.0),
			vec3(-1.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), white,
		);
		if (!built.ok || (tangents && !addTangents(data).ok)) { unreachable; }
		const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
		if (!uploaded.ok) { unreachable; }
		return uploaded.value;
	}

	function drawOne(context: DrawContext, material: Material, tangents: boolean): void {
		const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
		if (!added.ok) { unreachable; }
		const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
		const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, background);
		if (!made.ok) { unreachable; }
		let items: Vec<DrawItem> =
			[{ mesh: mappedQuad(context, tangents), material: added.value, world: identity() }];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const drawn: Result<int32, ForwardError> =
			prepareFrame(made.value, items, camera, lights, 64, 64);
		if (!drawn.ok) { console.log(`prepareFrame: ${drawn.error.toString()}`); }
		if (!drawn.ok || drawn.value != 1) { unreachable; }
		endPrepared(made.value);
	}

	test "a base texture left unset reads white with the emissive map's own sampler" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		const map: Result<TextureId, TextureUploadError> = addTexture(context, sized(1, 1, 1));
		if (!map.ok) { unreachable; }
		const key: ProgramKey = ProgramKey.of(Program.LitTextured).withEmissive();
		drawOne(context, {
			...movingLit(context, key), texture0: NO_VIEW, sampler0: NO_SAMPLER,
			emissiveTexture: map.value,
		}, false);
		const bound: Vec<uint32> = context.bindings;
		assert context.standIns.whiteView != NO_VIEW;
		assert bound[BINDING_VIEW] == context.standIns.whiteView;
		assert bound[BINDING_VIEW + EMISSIVE_VIEW_SLOT] == context.viewOf(map.value);
		assert bound[BINDING_SAMPLER] == context.samplerOf(map.value);
		assert bound[BINDING_SAMPLER] != context.standIns.sampler;
	}

	test "a normal map left unset reads the flat normal, not white" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		const key: ProgramKey = ProgramKey.of(Program.LitTextured).withNormalMap();
		drawOne(
			context, { ...movingLit(context, key), texture0: NO_VIEW, sampler0: NO_SAMPLER }, true,
		);
		const bound: Vec<uint32> = context.bindings;
		assert bound[BINDING_VIEW + NORMAL_VIEW_SLOT] == context.standIns.flatNormalView;
		assert bound[BINDING_VIEW] == context.standIns.whiteView;
		assert context.standIns.flatNormalView != context.standIns.whiteView;
	}
}
