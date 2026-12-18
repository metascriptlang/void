import { Mat4, translation } from "../math/math3d";
import {
	Program,
	VertexLayout,
	vertexLayoutOf,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH,
	MOVING_FLIPBOOK_FRAMES,
	MOVING_FLIPBOOK_SPEED,
	MOVING_SINUS_SPEED,
	MOVING_SINUS_AMPLITUDE,
	ProgramKey,
	movingBase,
} from "../void3d/gpu3d";
import { RenderState, BlendMode, Compare, Face } from "../gpu/state";
import {
	Material, MaterialKind, Phase, UniformBlock, alphaKillFor, passFor, DEFAULT_ALPHA_KILL,
	ShadowCasting,
} from "../void3d/material";
import {
	DrawContext,
	DrawItem,
	GpuMesh,
	addMaterial,
	MaterialId,
	MaterialError,
	reserveUniforms,
	releaseUniforms,
	releaseMaterial,
	releaseMesh,
	writeUniforms,
} from "../void3d/draw";
import { lastMaterial, added, collect, litShape } from "./drawHelpers";
import { UniformError } from "../void3d/uniformPool";
import { PassList, sortBackToFront } from "../void3d/passList";
import { LowResView, ViewError, lowResView } from "../void3d/blit";
import {
	PaletteLut,
	PaletteError,
	DEFAULT_PALETTE_LEVELS,
	cellIndex,
	nearestColor,
	textureColor,
	fill,
} from "../void3d/palette";
import {
	PixelArtRenderer,
	PixelArtSettings,
	PixelArtError,
	DepthSource,
	Stage,
	PixelArtLook,
	PIXEL_ART_UNIFORM_LENGTH,
	PIXEL_ART_HDR_UNIFORM_LENGTH,
	POST_UNIFORM_LENGTH,
	planStages,
	closePixelArt,
	setSettings,
	setLook,
	setPalette,
	renderFrame,
} from "../void3d/pixelArtRenderer";
import {
	Renderer, RendererError, RENDERER_UNIFORM_LENGTH, markChanged, readsFrameTime,
} from "../void3d/renderer";
import { contextGeneration } from "../gpu/door";

function look(): PixelArtLook {
	return {
		background: { x: 0.0, y: 0.0, z: 0.0, w: 0.0 },
		outline: {
			depthThreshold: 0.006,
			normalThreshold: 0.6,
			depthShade: 0.55,
			normalShade: 1.35,
		},
		fog: { start: 0.5, end: 0.8, strength: 0.85, color: { x: 0.02, y: 0.02, z: 0.07, w: 0.0 } },
		saturation: 0.0,
	};
}

function view(
	width: int32,
	height: int32,
	shortSide: int32,
	divisor: int32,
	margin: int32,
): LowResView {
	const empty: LowResView = { width: 0, height: 0, scale: 0, offsetX: 0.0, offsetY: 0.0 };
	return try lowResView(width, height, shortSide, divisor, margin) catch empty;
}

// Levels in range always make a table.
function table(levels: int32): PaletteLut {
	const made: Result<PaletteLut, PaletteError> = PaletteLut.withLevels(levels);
	if (!made.ok) { unreachable; }
	return made.value;
}

function sameStages(stages: Readonly<Span<Stage>>, expected: Readonly<Span<Stage>>): boolean {
	if (stages.length != expected.length) { return false; }
	for (let i = 0; i < (stages.length as int32); i++) {
		if (stages[i] != expected[i]) { return false; }
	}
	return true;
}

// The low-res texel a framebuffer pixel samples (blitFs).
function texelOf(pixel: int32, scale: int32, offset: float32): int32 {
	const position: float32 = (pixel as float32) + 0.5 + offset;
	return (position / (scale as float32)) as int32;
}

function contextWith(phases: Readonly<Span<Phase>>): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	for (const phase of phases) {
		const plain: Material = Material.plain(Program.Lit, RenderState.defaults(), phase);
		const _added: Result<MaterialId, MaterialError> = addMaterial(context, plain);
	}
	return context;
}

// Drawn with the first mesh of its context, which a renderer adds when it is made (its screen
// triangle), and the material at `material` in a context that has released none.
function itemAt(context: DrawContext, material: int32, depth: float32): DrawItem {
	const world: Mat4 = translation(0.0, 0.0, depth);
	return {
		mesh: { store: context.serial, index: 0, generation: 1 },
		material: { store: context.serial, index: material, generation: 1 },
		world: world,
	};
}

function itemOnItsLayout(context: DrawContext, material: MaterialId): DrawItem {
	const program: ProgramKey = context.materials[material.index].program;
	const mesh: GpuMesh = match (vertexLayoutOf(program)) {
		VertexLayout.Lit | VertexLayout.LitResident => litShape(),
		VertexLayout.Particle => GpuMesh.streamMesh(1, 0, 0),
		VertexLayout.ParticleVisual => GpuMesh.streamMesh(1, 0, 0, VertexLayout.ParticleVisual),
		VertexLayout.Billboard => GpuMesh.billboards(0, 0),
		VertexLayout.Fullscreen => GpuMesh.fullscreen(0, 3),
		VertexLayout.LitTextured => ({ ...litShape(), layout: VertexLayout.LitTextured }),
		VertexLayout.MeshInstances => GpuMesh.streamMesh(1, 0, 0, VertexLayout.MeshInstances),
		VertexLayout.LitTexturedTangent =>
			({ ...litShape(), layout: VertexLayout.LitTexturedTangent }),
		VertexLayout.SkinLit | VertexLayout.SkinLitTextured |
			VertexLayout.SkinLitTexturedTangent | VertexLayout.LitTexturedUvB |
			VertexLayout.LitTexturedTangentUvB | VertexLayout.SkinLitTexturedUvB |
			VertexLayout.SkinLitTexturedTangentUvB =>
			({ ...litShape(), layout: vertexLayoutOf(program) }),
	};
	return { ...itemAt(context, material.index, 0.0), mesh: added(context, mesh) };
}

test "a frame runs scene, post, then blit; without the post pass it blits the scene" {
	const full: Vec<Stage> = [Stage.Scene, Stage.Post, Stage.Blit];
	assert sameStages(planStages(PixelArtSettings.full(), false), full);
	assert sameStages(planStages(PixelArtSettings.preview(), false), full);
	const direct: Vec<Stage> = [Stage.Scene, Stage.Blit];
	assert sameStages(planStages({ ...PixelArtSettings.full(), postPass: false }, false), direct);
	const toneMapped: Vec<Stage> = [Stage.Scene, Stage.ToneMap, Stage.Post, Stage.Blit];
	assert sameStages(planStages(PixelArtSettings.full(), true), toneMapped);
}

test "preview halves the resolution and drops the outline, nothing else" {
	const full: PixelArtSettings = PixelArtSettings.full();
	const preview: PixelArtSettings = PixelArtSettings.preview();
	assert preview.resolutionDivisor == 2 && full.resolutionDivisor == 1;
	assert !preview.outline && full.outline;
	assert preview.postPass && preview.palette == full.palette;
	assert preview.lowResShortSide == full.lowResShortSide && preview.margin == full.margin;
	assert preview.depthSource == full.depthSource;
	const hibernal: LowResView = view(1080, 2400, preview.lowResShortSide, 2, 0);
	assert hibernal.width == 180 && hibernal.height == 400 && hibernal.scale == 6;
}

test "Hibernal's framebuffer is 360x800 at 3x, centered with no offset" {
	const hibernal: LowResView = view(1080, 2400, 360, 1, 0);
	assert hibernal.width == 360 && hibernal.height == 800 && hibernal.scale == 3;
	assert hibernal.offsetX == 0.0 && hibernal.offsetY == 0.0;
	const landscape: LowResView = view(1280, 720, 360, 1, 0);
	assert landscape.width == 640 && landscape.height == 360 && landscape.scale == 2;
	const small: LowResView = view(320, 240, 360, 1, 0);
	assert small.scale == 1 && small.width == 320 && small.height == 240;
}

test "a framebuffer between whole texels is covered and centered" {
	// 1084 / 3 rounds up to 362 texels, 2 pixels too many: one hangs off each side.
	const odd: LowResView = view(1084, 2400, 360, 1, 0);
	assert odd.width == 362 && odd.offsetX == 1.0 && odd.offsetY == 0.0;
	assert texelOf(0, odd.scale, odd.offsetX) == 0;
	assert texelOf(1083, odd.scale, odd.offsetX) == odd.width - 1;
	for (let pixel = 0; pixel < 1084; pixel++) {
		const texel: int32 = texelOf(pixel, odd.scale, odd.offsetX);
		assert texel >= 0 && texel < odd.width;
	}
}

test "a margin adds texels on every side and the blit skips them" {
	const margin: LowResView = view(1080, 2400, 360, 1, 1);
	assert margin.width == 362 && margin.height == 802;
	assert margin.offsetX == 3.0 && margin.offsetY == 3.0;
	assert texelOf(0, margin.scale, margin.offsetX) == 1;
	assert texelOf(1079, margin.scale, margin.offsetX) == 360;
}

test "the sub-pixel remainder moves the sampling right and up" {
	const base: LowResView = view(1080, 2400, 360, 1, 1);
	const topLeft: LowResView = base.withRemainder(0.5, 0.25, true);
	assert topLeft.offsetX == 4.5 && topLeft.offsetY == 2.25;
	const bottomLeft: LowResView = base.withRemainder(0.5, 0.25, false);
	assert bottomLeft.offsetX == 4.5 && bottomLeft.offsetY == 3.75;
	// A remainder just under one texel never reaches past the margin.
	const most: LowResView = base.withRemainder(0.99, 0.0, true);
	assert texelOf(1079, most.scale, most.offsetX) == 361;
	assert !topLeft.sameAs(base) && base.withRemainder(0.0, 0.0, true).sameAs(base);
	let params: Vec<float32> = [0.0, 0.0, 0.0, 0.0];
	topLeft.writeBlitParams(params);
	assert params[0] == 3.0 && params[1] == 3.0 && params[2] == 4.5 && params[3] == 2.25;
}

test "a view is refused for an empty framebuffer or bad settings" {
	const empty: Result<LowResView, ViewError> = lowResView(0, 800, 360, 1, 0);
	assert !empty.ok;
	if (!empty.ok) { assert empty.error == ViewError.EmptyFramebuffer; }
	const divisor: Result<LowResView, ViewError> = lowResView(1080, 2400, 360, 0, 0);
	assert !divisor.ok;
	if (!divisor.ok) { assert divisor.error == ViewError.BadDivisor; }
	assert !lowResView(1080, 2400, 0, 1, 0).ok;
	assert !lowResView(1080, 2400, 360, 1, -1).ok;
}

test "the palette LUT lays cells out red + blue * levels across, green down" {
	assert cellIndex(16, 0, 0, 0) == 0;
	assert cellIndex(16, 1, 0, 0) == 1;
	assert cellIndex(16, 0, 0, 1) == 16;
	assert cellIndex(16, 0, 1, 0) == 256;
	assert cellIndex(16, 1, 2, 3) == 2 * 256 + 3 * 16 + 1;
	const lut: PaletteLut = table(16);
	assert lut.width() == 256 && lut.height() == 16;
	assert (lut.pixels.length as int32) == 16 * 16 * 16;
	assert textureColor(0x112233) == 0xFF332211;
}

test "an unfilled LUT keeps every color at its level" {
	const lut: Result<PaletteLut, PaletteError> = PaletteLut.withLevels(16);
	assert lut.ok;
	if (lut.ok) {
		const table: PaletteLut = lut.value;
		assert table.pixels[cellIndex(16, 0, 0, 0)] == 0xFF000000;
		assert table.pixels[cellIndex(16, 15, 0, 0)] == 0xFF0000FF;
		assert table.pixels[cellIndex(16, 0, 15, 0)] == 0xFF00FF00;
		assert table.pixels[cellIndex(16, 15, 15, 15)] == 0xFFFFFFFF;
		// Level 1 of 15 is 17 in a byte.
		assert table.pixels[cellIndex(16, 1, 0, 0)] == 0xFF000011;
		assert table.dirty;
	}
}

test "a filled LUT maps each cell to its nearest palette color" {
	const lut: PaletteLut = table(DEFAULT_PALETTE_LEVELS);
	lut.dirty = false;
	const palette: Vec<uint32> = [0x000000, 0xFFFFFF, 0xFF0000];
	const written: Result<int32, PaletteError> = fill(lut, palette);
	assert written.ok;
	if (written.ok) { assert written.value == 4096; }
	assert lut.dirty;
	assert lut.pixels[cellIndex(16, 0, 0, 0)] == textureColor(0x000000);
	assert lut.pixels[cellIndex(16, 15, 15, 15)] == textureColor(0xFFFFFF);
	assert lut.pixels[cellIndex(16, 15, 1, 1)] == textureColor(0xFF0000);
	assert lut.pixels[cellIndex(16, 2, 2, 2)] == textureColor(0x000000);
	// Green weighs most: dark green is nearer to black than a dark red of the same level.
	assert nearestColor(palette, 0.0, 0.3, 0.0) == 0;
	const twins: Vec<uint32> = [0x808080, 0x808080];
	assert nearestColor(twins, 0.5, 0.5, 0.5) == 0;
}

test "a LUT refuses an empty palette and levels it cannot address" {
	assert !PaletteLut.withLevels(1).ok;
	assert !PaletteLut.withLevels(33).ok;
	assert PaletteLut.withLevels(32).ok;
	const lut: PaletteLut = table(4);
	const none: Vec<uint32> = [];
	const refused: Result<int32, PaletteError> = fill(lut, none);
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == PaletteError.EmptyPalette; }
}

test "pass lists keep item order per phase and sort alpha back to front" {
	const phases: Vec<Phase> = [Phase.Opaque, Phase.Alpha, Phase.Additive];
	const context: DrawContext = contextWith(phases);
	let items: Vec<DrawItem> = [
		itemAt(context, 0, 0.1),
		itemAt(context, 1, 0.2),
		itemAt(context, 0, 0.3),
		itemAt(context, 2, 0.4),
		itemAt(context, 1, 0.7),
		itemAt(context, 1, 0.2),
	];
	let opaque: PassList = PassList.forPhase(Phase.Opaque);
	let alpha: PassList = PassList.forPhase(Phase.Alpha);
	let additive: PassList = PassList.forPhase(Phase.Additive);
	collect(opaque, items, context.materials);
	collect(alpha, items, context.materials);
	collect(additive, items, context.materials);
	assert opaque.count == 2 && opaque.indices[0] == 0 && opaque.indices[1] == 2;
	assert additive.count == 1 && additive.indices[0] == 3;
	assert alpha.count == 3 && alpha.indices[0] == 1 && alpha.indices[1] == 4;
	// Clip z = world z: the camera block's third column is (0, 0, 1, 0).
	let camera: Vec<float32> = new Array(24);
	for (let i = 0; i < 24; i++) {
		camera[i] = 0.0;
	}
	camera[10] = 1.0;
	camera[15] = 1.0;
	sortBackToFront(alpha, items, camera);
	assert alpha.indices[0] == 4;
	assert alpha.indices[1] == 1 && alpha.indices[2] == 5;
}


function invalidFogLooks(): Vec<PixelArtLook> {
	let looks: Vec<PixelArtLook> = [];
	const ranges: Vec<Vec<float32>> = [
		[0.5, 0.5], [0.8, 0.2], [(0.0 / 0.0) as float32, 1.0],
		[0.0, (0.0 / 0.0) as float32], [0.0, (1.0 / 0.0) as float32],
		[(-1.0 / 0.0) as float32, 1.0],
	];
	for (const edges of ranges) {
		looks.push({ ...look(), fog: {
			...look().fog, start: edges[0], end: edges[1], strength: 0.0,
		} });
	}
	return looks;
}

test "pixel-art creation refuses undefined Fog ranges before reserving anything" {
	for (const invalid of invalidFogLooks()) {
		for (const hdr of [false, true]) {
			const context = DrawContext.withUniformCapacity(PIXEL_ART_HDR_UNIFORM_LENGTH);
			const made = hdr
				? PixelArtRenderer.createHdrWhere(context, PixelArtSettings.full(), invalid, true)
				: PixelArtRenderer.create(context, PixelArtSettings.full(), invalid);
			assert !made.ok;
			if (!made.ok) { assert made.error == PixelArtError.FogRange; }
			assert context.uniforms.used == 0 && context.liveMaterials() == 0;
			assert context.liveMeshes() == 0 && context.liveTextures() == 0;
		}
	}
}

test "pixel-art frame refuses direct Fog mutations before changing context or output" {
	for (const post of [false, true]) {
		const context = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
		const made = PixelArtRenderer.create(context,
			{ ...PixelArtSettings.full(), postPass: post }, look());
		assert made.ok;
		if (!made.ok) { continue; }
		const renderer = made.value;
		let values: Vec<float32> = new Array(POST_UNIFORM_LENGTH);
		for (let i = 0; i < values.length; i++) { values[i] = -77.0; }
		let none: Vec<DrawItem> = [];
		for (const invalid of invalidFogLooks()) {
			renderer.look = invalid;
			const drawn = renderFrame(renderer, none, [], [], view(320, 240, 120, 0, 0));
			assert !drawn.ok;
			if (!drawn.ok) { assert drawn.error == PixelArtError.FogRange; }
			assert renderer.core.generation == 0 && !renderer.core.prepared;
			assert renderer.colorTarget.width == 0 && renderer.normalTarget.width == 0;
			for (const value of context.uniforms.values) { assert value == 0.0; }
		}
		setLook(renderer, {
			...look(), fog: { ...look().fog, start: 0.0, end: 1.0, strength: 0.0 },
		});
		renderer.look.writePostParams(renderer.settings, 16, true, values);
		assert values[4] == 0.0 && values[5] == 1.0 && values[6] == 0.0;
		const retry = renderFrame(renderer, none, [], [], view(320, 240, 120, 0, 0));
		assert !retry.ok;
		if (!retry.ok) { assert retry.error == PixelArtError.CameraBlockLength; }
	}
}

test "post parameters carry the look, the switches and the depth unpack" {
	let values: Vec<float32> = new Array(POST_UNIFORM_LENGTH);
	look().writePostParams(PixelArtSettings.full(), 16, true, values);
	const style: PixelArtLook = look();
	assert values[0] == style.outline.depthThreshold && values[3] == style.outline.normalShade;
	assert values[4] == style.fog.start && values[6] == style.fog.strength;
	assert values[10] == style.fog.color.z;
	assert values[12] == 1.0 && values[13] == 0.0 && values[14] == 0.0 && values[15] == 16.0;
	assert values[16] == 1.0 && values[17] == 0.0;
	const every: PixelArtSettings = {
		...PixelArtSettings.preview(),
		palette: true,
		depthSource: DepthSource.DepthTexture,
	};
	look().writePostParams(every, 32, false, values);
	assert values[12] == 0.0 && values[13] == 1.0 && values[14] == 1.0 && values[15] == 32.0;
	// GL keeps (z + 1) / 2 in its depth buffer.
	assert values[16] == 2.0 && values[17] == -1.0;
	assert values[20] == 0.0;
	const grey: PixelArtLook = { ...look(), saturation: -0.75 };
	grey.writePostParams(every, 32, false, values);
	assert values[20] == -0.75 && values[21] == 1.0 && values[23] == 0.0;
	const transparent: PixelArtLook = {
		...look(), background: { x: 0, y: 0, z: 0, w: 0 },
	};
	transparent.writePostParams(every, 32, false, values);
	assert values[21] == 1.0;
	const opaque: PixelArtLook = {
		...look(), background: { x: 0, y: 0, z: 0, w: 1 },
	};
	opaque.writePostParams(every, 32, false, values);
	assert values[21] == 0.0;
}

test "an HDR pixel-art preset is refused by name without Rgba16f, and tone maps before post" {
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_HDR_UNIFORM_LENGTH);
	const refused: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.createHdrWhere(context, PixelArtSettings.full(), look(), false);
	assert !refused.ok && refused.error == PixelArtError.HdrUnsupported;
	assert context.uniforms.used == 0 && context.liveMaterials() == 0;
	const small: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_HDR_UNIFORM_LENGTH - 1);
	const tight: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.createHdrWhere(small, PixelArtSettings.full(), look(), true);
	assert !tight.ok && tight.error == PixelArtError.UniformPoolFull;
	assert small.uniforms.used == 0 && small.liveMaterials() == 0;
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.createHdrWhere(context, PixelArtSettings.full(), look(), true);
	assert created.ok;
	if (created.ok) {
		const renderer: PixelArtRenderer = created.value;
		assert renderer.toneMap !== null && renderer.core.linearOutput;
		assert context.uniforms.used == PIXEL_ART_HDR_UNIFORM_LENGTH;
		assert context.liveMaterials() == 7;
		const toneMapped: Vec<Stage> = [Stage.Scene, Stage.ToneMap, Stage.Post, Stage.Blit];
		assert sameStages(renderer.stages, toneMapped);
		setSettings(renderer, { ...PixelArtSettings.full(), postPass: false });
		const direct: Vec<Stage> = [Stage.Scene, Stage.ToneMap, Stage.Blit];
		assert sameStages(renderer.stages, direct);
		closePixelArt(renderer);
		assert context.liveMaterials() == 0;
	}
}

test "an HDR pixel-art preset fits a pool whose blocks a closed one freed" {
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_HDR_UNIFORM_LENGTH);
	for (let round = 0; round < 2; round++) {
		const created: Result<PixelArtRenderer, PixelArtError> =
			PixelArtRenderer.createHdrWhere(context, PixelArtSettings.full(), look(), true);
		assert created.ok;
		if (created.ok) { closePixelArt(created.value); }
	}
}

test "a renderer needs a frame until one is drawn, then only when something changed" {
	const small: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH - 1);
	const refused: Result<PixelArtRenderer, PixelArtError> = PixelArtRenderer.create(
		small,
		PixelArtSettings.full(),
		look(),
	);
	assert !refused.ok;
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const created: Result<PixelArtRenderer, PixelArtError> = PixelArtRenderer.create(
		context,
		PixelArtSettings.full(),
		look(),
	);
	assert created.ok;
	if (created.ok) {
		const renderer: PixelArtRenderer = created.value;
		assert (context.materials.length as int32) == 3 && (context.meshes.length as int32) == 1;
		assert !context.materials[renderer.blitMaterial.index].pass.blends();
		assert context.materials[renderer.overMaterial.index].pass.blends();
		assert context.uniforms.used == PIXEL_ART_UNIFORM_LENGTH;
		const drawn: LowResView = view(1080, 2400, 360, 1, 0);
		assert renderer.needsFrame(drawn);
		// What prepareFrame records once it has taken `drawn`.
		renderer.view = drawn;
		renderer.core.changed = false;
		renderer.core.generation = contextGeneration();
		assert !renderer.needsFrame(drawn);
		assert renderer.needsFrame(drawn.withRemainder(0.5, 0.0, true));
		markChanged(renderer.core);
		assert renderer.needsFrame(drawn);
		renderer.core.changed = false;
		setSettings(renderer, { ...PixelArtSettings.full(), postPass: false });
		assert renderer.needsFrame(drawn);
		const direct: Vec<Stage> = [Stage.Scene, Stage.Blit];
		assert sameStages(renderer.stages, direct);
		renderer.core.changed = false;
		const palette: Vec<uint32> = [0x101010];
		assert setPalette(renderer, palette).ok;
		assert renderer.needsFrame(drawn) && renderer.palette.dirty;
	}
}

test "a camera or light block of the wrong length refuses the frame before it adopts a context" {
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, PixelArtSettings.full(), look());
	assert created.ok;
	if (created.ok) {
		const renderer: PixelArtRenderer = created.value;
		let items: Vec<DrawItem> = [];
		const drawn: LowResView = view(1080, 2400, 360, 1, 0);
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
		const longLights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH + 1);
		const noCamera: Result<int32, PixelArtError> =
			renderFrame(renderer, items, shortCamera, lights, drawn);
		assert !noCamera.ok && noCamera.error == PixelArtError.CameraBlockLength;
		const noLights: Result<int32, PixelArtError> =
			renderFrame(renderer, items, camera, longLights, drawn);
		assert !noLights.ok && noLights.error == PixelArtError.LightBlockLength;
		assert renderer.core.generation == 0 && renderer.view.width == 0;
	}
}

test "the core reserves the camera, light and frame blocks and one screen mesh, nothing else" {
	const small: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH - 1);
	const refused: Result<Renderer, RendererError> = Renderer.create(small);
	assert !refused.ok;
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (created.ok) {
		const core: Renderer = created.value;
		assert context.uniforms.used == RENDERER_UNIFORM_LENGTH;
		assert (context.meshes.length as int32) == 1 && (context.materials.length as int32) == 0;
		assert core.cameraBlock.offset == 0 && core.lightBlock.offset == core.cameraBlock.length;
		assert core.frameBlock.offset == core.lightBlock.offset + core.lightBlock.length;
		assert core.sceneGlobals.length == 3;
		assert core.needsFrame();
		core.changed = false;
		core.generation = contextGeneration();
		assert !core.needsFrame();
		markChanged(core);
		assert core.needsFrame();
	}
}

// A pixel-art renderer over a context whose material 0 names `program` with `levels` in a
// material block of its own, or with no block when `levels` is negative.
function presetOver(context: DrawContext, program: Program, levels: float32): PixelArtRenderer {
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, PixelArtSettings.full(), look());
	if (!created.ok) { unreachable; }
	let material: Material = Material.plain(program, RenderState.defaults(), Phase.Opaque);
	if (levels >= 0.0) {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { unreachable; }
		let values: Vec<float32> = [levels, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
		if (!writeUniforms(context, block.value, values).ok) { unreachable; }
		material = { ...material, uniforms: block.value };
	}
	const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (!added.ok) { unreachable; }
	return created.value;
}

// Whether the core wakes for a moving unlit material holding `count` at `countAt` and `speed`
// at `speedAt` of its moving floats.
function movingReadsTime(countAt: int32, count: float32, speedAt: int32, speed: float32): boolean {
	let context: DrawContext =
		DrawContext.withUniformCapacity(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
	const key: ProgramKey = ProgramKey.of(Program.UnlitTextured).withUvTransform();
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	let values: Vec<float32> = new Array(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
	values[movingBase(key) + countAt] = count;
	values[movingBase(key) + speedAt] = speed;
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const material: Material = {
		...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Opaque),
		uniforms: block.value,
	};
	const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (!added.ok) { unreachable; }
	return readsFrameTime(context, added.value.index, key);
}

test "a flipbook wakes the core only while it has frames and a speed to play them at" {
	assert movingReadsTime(MOVING_FLIPBOOK_FRAMES, 4.0, MOVING_FLIPBOOK_SPEED, 2.0);
	assert !movingReadsTime(MOVING_FLIPBOOK_FRAMES, 4.0, MOVING_FLIPBOOK_SPEED, 0.0);
	assert !movingReadsTime(MOVING_FLIPBOOK_FRAMES, 0.0, MOVING_FLIPBOOK_SPEED, 2.0);
}

test "a sine wave wakes the core only while it has an amplitude and a speed" {
	assert movingReadsTime(MOVING_SINUS_AMPLITUDE, 0.1, MOVING_SINUS_SPEED, 2.0);
	assert !movingReadsTime(MOVING_SINUS_AMPLITUDE, 0.1, MOVING_SINUS_SPEED, 0.0);
	assert !movingReadsTime(MOVING_SINUS_AMPLITUDE, 0.0, MOVING_SINUS_SPEED, 2.0);
}

test "a material kind derives Heaps' blend, depth write, list and alpha kill" {
	const opaque: Material = Material.ofKind(Program.Lit, MaterialKind.Opaque);
	assert opaque.phase == Phase.Opaque && !opaque.pass.blends() && opaque.pass.depthWrite;
	const cut: Material = Material.ofKind(Program.Lit, MaterialKind.AlphaKill);
	assert cut.phase == Phase.Opaque && !cut.pass.blends() && cut.pass.depthWrite;
	const lit: ProgramKey = ProgramKey.of(Program.Lit).withShadowed();
	assert opaque.program == lit && cut.program == lit.withCutout();
	assert opaque.castShadows == ShadowCasting.On && cut.castShadows == ShadowCasting.On;
	const unlit: Material = Material.ofKind(Program.UnlitTextured, MaterialKind.AlphaKill);
	assert unlit.program == ProgramKey.of(Program.UnlitTextured).withCutout();
	assert unlit.castShadows == ShadowCasting.On;
	const billboard: Material = Material.ofKind(Program.Billboard, MaterialKind.Alpha);
	assert billboard.program == ProgramKey.of(Program.Billboard);
	assert billboard.castShadows == ShadowCasting.Off;
	const blended: RenderState = RenderState.defaults()
		.withBlendMode(BlendMode.Add)
		.withDepth(false, Compare.LessEqual)
		.withCulling(Face.None);
	const over: RenderState = passFor(MaterialKind.Opaque, blended);
	assert !over.blends() && over.depthWrite;
	assert over.depthTest == Compare.LessEqual && over.culling == Face.None;
	const alpha: Material = Material.ofKind(Program.Lit, MaterialKind.Alpha);
	const alphaOver: RenderState = RenderState.defaults().withBlendMode(BlendMode.Alpha)
		.withDepth(false, Compare.Less);
	assert alpha.phase == Phase.Alpha && alpha.pass.bits() == alphaOver.bits();
	assert !alpha.pass.depthWrite;
	const add: Material = Material.ofKind(Program.Lit, MaterialKind.Add);
	const added: RenderState = RenderState.defaults().withBlendMode(BlendMode.Add);
	assert add.phase == Phase.Additive && !add.pass.depthWrite;
	assert add.pass.blendSource == added.blendSource;
	assert add.pass.blendDestination == added.blendDestination;
	const soft: Material = Material.ofKind(Program.Lit, MaterialKind.SoftAdd);
	const softened: RenderState = RenderState.defaults().withBlendMode(BlendMode.SoftAdd);
	assert soft.phase == Phase.Additive && !soft.pass.depthWrite;
	assert soft.pass.blendSource == softened.blendSource;
	assert alphaKillFor(MaterialKind.AlphaKill) == DEFAULT_ALPHA_KILL && DEFAULT_ALPHA_KILL == 0.5;
	for (const kind of [MaterialKind.Opaque, MaterialKind.Alpha, MaterialKind.Add]) {
		assert alphaKillFor(kind) == 0.0;
	}
}

test "a render state blends unless it is One, Zero and Add on both channels" {
	assert !RenderState.defaults().blends();
	const reset: RenderState =
		RenderState.defaults().withBlendMode(BlendMode.Add).withBlendMode(BlendMode.None);
	assert !reset.blends();
	const modes: Vec<BlendMode> = [
		BlendMode.Alpha, BlendMode.Add, BlendMode.AlphaAdd, BlendMode.SoftAdd, BlendMode.Multiply,
		BlendMode.AlphaMultiply, BlendMode.Erase, BlendMode.Screen, BlendMode.Subtract,
		BlendMode.Max, BlendMode.Min,
	];
	for (const mode of modes) {
		assert RenderState.defaults().withBlendMode(mode).blends();
	}
}

test "the pixel-art preset refuses a blended material in the opaque phase" {
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const blended: RenderState = RenderState.defaults().withBlendMode(BlendMode.Alpha);
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, PixelArtSettings.full(), look());
	if (!created.ok) { unreachable; }
	const renderer: PixelArtRenderer = created.value;
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, Material.plain(Program.Particle, blended, Phase.Opaque));
	if (!made.ok) { unreachable; }
	let items: Vec<DrawItem> = [itemOnItsLayout(context, made.value)];
	const refused: Result<int32, PixelArtError> =
		renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
	assert !refused.ok && refused.error == PixelArtError.BlendedOpaque;
	assert renderer.core.generation == 0 && renderer.view.width == 0;
}

test "a decal pass neither writes nor tests depth, and the pixel-art preset draws no decal" {
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const unwritten: RenderState = RenderState.defaults().withDepth(false, Compare.Always);
	const states: Vec<RenderState> = [
		RenderState.defaults(), RenderState.defaults().withDepth(true, Compare.Always),
		RenderState.defaults().withDepth(false, Compare.LessEqual),
	];
	for (const state of states) {
		for (const phase of [Phase.Decal, Phase.DecalAfterToneMap]) {
			const refused: Result<MaterialId, MaterialError> =
				addMaterial(context, Material.plain(Program.Particle, state, phase));
			assert !refused.ok && refused.error == MaterialError.DecalDepth;
		}
	}
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, PixelArtSettings.full(), look());
	if (!created.ok) { unreachable; }
	const renderer: PixelArtRenderer = created.value;
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, Material.plain(Program.Particle, unwritten, Phase.Decal));
	if (!made.ok) { unreachable; }
	let items: Vec<DrawItem> = [itemOnItsLayout(context, made.value)];
	const refused: Result<int32, PixelArtError> =
		renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
	assert !refused.ok && refused.error == PixelArtError.Decal;
	assert renderer.core.generation == 0 && renderer.view.width == 0;
}

test "with the depth texture sampled, the pixel-art preset refuses a translucent depth write" {
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const blended: RenderState = RenderState.defaults().withBlendMode(BlendMode.Alpha);
	const settings: PixelArtSettings = {
		...PixelArtSettings.full(), depthSource: DepthSource.DepthTexture,
	};
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, settings, look());
	if (!created.ok) { unreachable; }
	const renderer: PixelArtRenderer = created.value;
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, Material.plain(Program.Particle, blended, Phase.Alpha));
	if (!made.ok) { unreachable; }
	let items: Vec<DrawItem> = [itemOnItsLayout(context, made.value)];
	const refused: Result<int32, PixelArtError> =
		renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
	assert !refused.ok && refused.error == PixelArtError.TranslucentDepthWrite;
	assert renderer.core.generation == 0 && renderer.view.width == 0;
}

test "the pixel-art preset refuses a material naming a program it does not draw" {
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const renderer: PixelArtRenderer = presetOver(context, Program.Copy, -1.0);
	let items: Vec<DrawItem> = [itemAt(context, (context.materials.length as int32) - 1, 0.0)];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const refused: Result<int32, PixelArtError> =
		renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
	assert !refused.ok && refused.error == PixelArtError.ProgramNotDrawn;
	assert renderer.core.generation == 0 && renderer.view.width == 0;
}

test "zero ramp levels pass validation while a missing block or NaN refuses" {
	const capacity: int32 = PIXEL_ART_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const drawn: LowResView = view(1080, 2400, 360, 1, 0);
	const zero: DrawContext = DrawContext.withUniformCapacity(capacity);
	const atZero: PixelArtRenderer = presetOver(zero, Program.Lit, 0.0);
	let zeroItems: Vec<DrawItem> = [itemOnItsLayout(zero, zero.lastMaterial())];
	const noLevels: Result<int32, PixelArtError> =
		renderFrame(atZero, zeroItems, shortCamera, lights, drawn);
	assert !noLevels.ok && noLevels.error == PixelArtError.CameraBlockLength;
	const texturedZero: DrawContext = DrawContext.withUniformCapacity(capacity);
	const texturedAtZero: PixelArtRenderer = presetOver(texturedZero, Program.LitTextured, 0.0);
	let texturedItems: Vec<DrawItem> = [
		itemOnItsLayout(texturedZero, texturedZero.lastMaterial()),
	];
	let texturedLevels: Result<int32, PixelArtError> =
		renderFrame(texturedAtZero, texturedItems, shortCamera, lights, drawn);
	assert !texturedLevels.ok && texturedLevels.error == PixelArtError.CameraBlockLength;
	const bare: DrawContext = DrawContext.withUniformCapacity(capacity);
	const withoutBlock: PixelArtRenderer = presetOver(bare, Program.Lit, -1.0);
	let bareItems: Vec<DrawItem> = [itemOnItsLayout(bare, bare.lastMaterial())];
	const noBlock: Result<int32, PixelArtError> =
		renderFrame(withoutBlock, bareItems, camera, lights, drawn);
	assert !noBlock.ok && noBlock.error == PixelArtError.MaterialBlock;
	const notANumber: DrawContext = DrawContext.withUniformCapacity(capacity);
	const atNaN: PixelArtRenderer = presetOver(notANumber, Program.Lit, 4.0);
	const nanMaterial: int32 = (notANumber.materials.length as int32) - 1;
	const levelsAt: int32 = notANumber.materials[nanMaterial].uniforms.offset;
	notANumber.uniforms.values[levelsAt] = (0.0 / 0.0) as float32;
	assert notANumber.uniforms.values[levelsAt] != notANumber.uniforms.values[levelsAt];
	let nanItems: Vec<DrawItem> = [itemOnItsLayout(
		notANumber,
		notANumber.materialAt(nanMaterial),
	)];
	const nanLevels: Result<int32, PixelArtError> =
		renderFrame(atNaN, nanItems, camera, lights, drawn);
	assert !nanLevels.ok && nanLevels.error == PixelArtError.RampLevels;
	for (const invalid of [-1.0 as float32, Infinity as float32]) {
		notANumber.uniforms.values[levelsAt] = invalid;
		const refused = renderFrame(atNaN, nanItems, camera, lights, drawn);
		assert !refused.ok && refused.error == PixelArtError.RampLevels;
	}
	const four: DrawContext = DrawContext.withUniformCapacity(capacity);
	const atFour: PixelArtRenderer = presetOver(four, Program.Lit, 4.0);
	let fourItems: Vec<DrawItem> = [itemOnItsLayout(four, four.lastMaterial())];
	const past: Result<int32, PixelArtError> =
		renderFrame(atFour, fourItems, shortCamera, lights, drawn);
	assert !past.ok && past.error == PixelArtError.CameraBlockLength;
	assert atZero.core.generation == 0 && withoutBlock.core.generation == 0;
}

test "a billboard accepts zero ramp levels whether lit or unlit" {
	const capacity: int32 = PIXEL_ART_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH;
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const drawn: LowResView = view(1080, 2400, 360, 1, 0);
	const levelSteps: Vec<float32> = [0.0, 4.0];
	const lightSteps: Vec<float32> = [0.0, 1.0];
	for (const levels of levelSteps) {
		for (const light of lightSteps) {
			const context: DrawContext = DrawContext.withUniformCapacity(capacity);
			const created: Result<PixelArtRenderer, PixelArtError> =
				PixelArtRenderer.create(context, PixelArtSettings.full(), look());
			assert created.ok;
			const block: Result<UniformBlock, UniformError> =
				reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
			assert block.ok;
			if (created.ok && block.ok) {
				const renderer: PixelArtRenderer = created.value;
				const values: Vec<float32> = [0.2, 0.3, 0.5, 1.0, levels, light, 0.25, 0.0];
				assert writeUniforms(context, block.value, values).ok;
				const material: Result<MaterialId, MaterialError> = addMaterial(context, {
					...Material.keyed(cutBillboard(), RenderState.defaults(), Phase.Opaque),
					texture0: 1,
					sampler0: 1,
					uniforms: block.value,
				});
				assert material.ok;
				if (!material.ok) { return; }
				let items: Vec<DrawItem> = [itemOnItsLayout(context, material.value)];
				const result: Result<int32, PixelArtError> =
					renderFrame(renderer, items, shortCamera, lights, drawn);
				assert !result.ok && result.error == PixelArtError.CameraBlockLength;
			}
		}
	}
}

test "coverage does not restrict opaque depth writes or comparisons" {
	for (const post of [false, true]) {
		let context = DrawContext.withUniformCapacity(
			PIXEL_ART_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
		let renderer = presetOver(context, Program.Lit, 4.0);
		setLook(renderer, { ...look(), background: { x: 0, y: 0, z: 0, w: 0 } });
		setSettings(renderer, { ...renderer.settings, postPass: post });
		const material = context.lastMaterial();
		context.materials[material.index].pass.depthWrite = false;
		let items: Vec<DrawItem> = [itemOnItsLayout(context, material)];
		const refused = renderFrame(renderer, items, [], [], view(320, 240, 120, 1, 0));
		assert !refused.ok && refused.error == PixelArtError.CameraBlockLength;
		context.materials[material.index].pass.depthWrite = true;
		for (const compare of [Compare.LessEqual, Compare.Always]) {
			context.materials[material.index].pass.depthTest = compare;
			const ambiguous = renderFrame(renderer, items, [], [], view(320, 240, 120, 1, 0));
			assert !ambiguous.ok && ambiguous.error == PixelArtError.CameraBlockLength;
		}
		context.materials[material.index].phase = Phase.Alpha;
		context.materials[material.index].pass.depthWrite = true;
		const translucent = renderFrame(renderer, items, [], [], view(320, 240, 120, 1, 0));
		assert !translucent.ok && translucent.error == PixelArtError.CameraBlockLength;
		setSettings(renderer, { ...renderer.settings, postPass: true,
			depthSource: DepthSource.DepthTexture });
		const sampled = renderFrame(renderer, items, [], [], view(320, 240, 120, 1, 0));
		assert !sampled.ok && sampled.error == PixelArtError.TranslucentDepthWrite;
		assert renderer.core.generation == 0 && !renderer.core.prepared;
	}
}

test "a released material or mesh refuses the frame by name" {
	let context: DrawContext =
		DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const renderer: PixelArtRenderer = presetOver(context, Program.Lit, 4.0);
	const material: MaterialId = context.lastMaterial();
	const item: DrawItem = itemOnItsLayout(context, material);
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const drawn: LowResView = view(1080, 2400, 360, 1, 0);
	assert releaseMesh(context, item.mesh).ok;
	let noMesh: Vec<DrawItem> = [item];
	const meshGone: Result<int32, PixelArtError> =
		renderFrame(renderer, noMesh, camera, lights, drawn);
	assert !meshGone.ok && meshGone.error == PixelArtError.StaleMesh;
	assert releaseMaterial(context, material).ok;
	let noMaterial: Vec<DrawItem> = [itemOnItsLayout(context, material)];
	const materialGone: Result<int32, PixelArtError> =
		renderFrame(renderer, noMaterial, camera, lights, drawn);
	assert !materialGone.ok && materialGone.error == PixelArtError.StaleMaterial;
	assert renderer.core.generation == 0;
}

test "a material's block is its own, and a block put in by hand is refused" {
	const capacity: int32 = PIXEL_ART_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH * 2;
	const context: DrawContext = DrawContext.withUniformCapacity(capacity);
	const renderer: PixelArtRenderer = presetOver(context, Program.Lit, 4.0);
	const material: MaterialId = context.lastMaterial();
	const block: UniformBlock = context.materials[material.index].uniforms;
	const owned: Result<int32, UniformError> = releaseUniforms(context, block);
	assert !owned.ok && owned.error == UniformError.Owned;
	const twice: Result<MaterialId, MaterialError> =
		addMaterial(context, context.materials[material.index]);
	assert !twice.ok && twice.error == MaterialError.SharedUniforms;
	const spare: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	assert spare.ok;
	if (!spare.ok) { return; }
	assert releaseUniforms(context, spare.value).ok;
	let stale: Material = context.materials[material.index];
	stale.uniforms = spare.value;
	const readded: Result<MaterialId, MaterialError> = addMaterial(context, stale);
	assert !readded.ok && readded.error == MaterialError.ReleasedUniforms;
	context.materials[material.index].uniforms = spare.value;
	let items: Vec<DrawItem> = [itemOnItsLayout(context, material)];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const refused: Result<int32, PixelArtError> =
		renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
	assert !refused.ok && refused.error == PixelArtError.UniformsReplaced;
	assert renderer.core.generation == 0;
}

test "a billboard block too short to hold the ramp levels is refused by the core" {
	const short: int32 = BILLBOARD_UNIFORM_LENGTH / 2;
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH + short);
	const created: Result<PixelArtRenderer, PixelArtError> =
		PixelArtRenderer.create(context, PixelArtSettings.full(), look());
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, short);
	assert created.ok && block.ok;
	if (created.ok && block.ok) {
		const renderer: PixelArtRenderer = created.value;
		const material: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.keyed(cutBillboard(), RenderState.defaults(), Phase.Opaque),
			texture0: 1,
			sampler0: 1,
			uniforms: block.value,
		});
		assert material.ok;
		if (!material.ok) { return; }
		let items: Vec<DrawItem> = [itemOnItsLayout(context, material.value)];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const result: Result<int32, PixelArtError> =
			renderFrame(renderer, items, camera, lights, view(1080, 2400, 360, 1, 0));
		assert !result.ok && result.error == PixelArtError.MaterialBlock;
		assert renderer.core.generation == 0;
	}
}

function cutBillboard(): ProgramKey {
	return ProgramKey.of(Program.Billboard).withCutout();
}
