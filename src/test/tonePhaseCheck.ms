import { identity, vec3 } from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D } from "../void3d/frustum";
import {
	DrawContext, DrawItem, MeshId, addMaterial, reserveUniforms,
} from "../void3d/draw";
import { Material, Phase } from "../void3d/material";
import { RenderState, Compare } from "../gpu/state";
import {
	Program, Preset, ProgramKey, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, FRAME_EXPOSURE, FRAME_LINEAR, FRAME_TONE_MODE,
} from "../void3d/gpu3d";
import {
	Renderer, RendererError, RENDERER_UNIFORM_LENGTH, ToneMode, beginFrame, phaseCount,
	setExposure, setToneMode,
} from "../void3d/renderer";
import { TailStage, tailStageAt, tailStageCount } from "../void3d/forwardRenderer";
import {
	Scene3D, Transform3D, addMeshNode, refresh,
} from "../void3d/scene";
import { PassList, collectVisible, collectVisibleCulled } from "../void3d/passList";
import { added, litShape, materialAt } from "./drawHelpers";
when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { DistanceFog, FogFalloffKind, hazeOf } from "../void3d/fog";
	import { FRAME_FOG_RANGE } from "../void3d/gpu3d/sceneBlocks";
	import { setCameraPosition, setFog } from "../void3d/renderer";
}

const PHASES: Vec<Phase> = [
	Phase.Opaque, Phase.Alpha, Phase.Additive, Phase.BeforeToneMap, Phase.AfterToneMap,
	Phase.Overlay,
];

function phaseScene(): Scene3D {
	const context: DrawContext = DrawContext.withGrowingUniforms(RENDERER_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	context.meshData[mesh.index] = {
		...context.meshData[mesh.index],
		bounds: Bounds3D.fromValues(-0.3, -0.25, -0.1, 0.6, 0.5, 0.2),
	};
	for (const phase of PHASES) {
		const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { unreachable; }
		const made = addMaterial(context, {
			...Material.keyed(ProgramKey.of(Program.Lit), RenderState.defaults(), phase),
			uniforms: block.value,
		});
		if (!made.ok) { unreachable; }
	}
	const scene = Scene3D.create(context);
	for (let m = 0; m < (PHASES.length as int32); m++) {
		for (const x of [0, 90]) {
			const node = addMeshNode(
				scene, scene.rootId(), { ...Transform3D.identity(), position: vec3(x as float32, 0.0, 0.5) },
				mesh, context.materialAt(m),
			);
			if (!node.ok) { unreachable; }
		}
	}
	return scene;
}

// Each of the six lists holds the one visible item of its own material, and the decal lists none.
function holdsOwn(lists: Vec<PassList>, items: Vec<DrawItem>, context: DrawContext): boolean {
	const listOf: Vec<int32> = [0, 1, 2, 5, 6, 7];
	for (let m = 0; m < (PHASES.length as int32); m++) {
		const list: PassList = lists[listOf[m]];
		if (list.count != 1) { return false; }
		if (items[list.indices[0]].material.index != context.materialAt(m).index) { return false; }
	}
	return lists[3].count == 0 && lists[4].count == 0;
}

function fresh(phase: Phase): PassList {
	return PassList.forPhase(phase);
}

// Both walks over `items` at once: -1 unless each filled the six lists as holdsOwn wants and
// excluded the six items past the frustum.
function walkedBoth(scene: Scene3D, items: Vec<DrawItem>): int32 {
	const frustum: Frustum3D = Frustum3D.fromMatrix(identity());
	const context: DrawContext = scene.context;
	let a0 = fresh(Phase.Opaque); let a1 = fresh(Phase.Alpha); let a2 = fresh(Phase.Additive);
	let a3 = fresh(Phase.Decal); let a4 = fresh(Phase.DecalAfterToneMap);
	let a5 = fresh(Phase.BeforeToneMap); let a6 = fresh(Phase.AfterToneMap);
	let a7 = fresh(Phase.Overlay);
	let b0 = fresh(Phase.Opaque); let b1 = fresh(Phase.Alpha); let b2 = fresh(Phase.Additive);
	let b3 = fresh(Phase.Decal); let b4 = fresh(Phase.DecalAfterToneMap);
	let b5 = fresh(Phase.BeforeToneMap); let b6 = fresh(Phase.AfterToneMap);
	let b7 = fresh(Phase.Overlay);
	let trusted: Vec<boolean> = [];
	const walked = collectVisible(a0, a1, a2, a3, a4, a5, a6, a7, items, context.materials,
		context.meshData, frustum);
	const rows = collectVisibleCulled(b0, b1, b2, b3, b4, b5, b6, b7, items, context.materials,
		context.meshData, frustum, scene.itemCulls, trusted);
	const byItem: Vec<PassList> = [a0, a1, a2, a3, a4, a5, a6, a7];
	const byRows: Vec<PassList> = [b0, b1, b2, b3, b4, b5, b6, b7];
	if (!holdsOwn(byItem, items, context) || !holdsOwn(byRows, items, context)) { return -1; }
	return walked == rows ? walked : -1;
}

test "a material in each tone-map phase lands in its own list, whichever walk fills it" {
	const scene = phaseScene();
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert walkedBoth(scene, items) == 6;
}

test "the tail draws in the order of the reference renderer, with the tone map only for HDR" {
	const hdr: Vec<TailStage> = [
		TailStage.Decal, TailStage.Reflections, TailStage.BeforeToneMap, TailStage.EffectsBeforeToneMap,
		TailStage.ToneMap,
		TailStage.DecalAfterToneMap, TailStage.AfterToneMap, TailStage.EffectsAfterToneMap,
		TailStage.Overlay,
	];
	assert tailStageCount(true) == (hdr.length as int32);
	for (let i = 0; i < (hdr.length as int32); i++) { assert tailStageAt(true, i) == hdr[i]; }
	const ldr: Vec<TailStage> = [
		TailStage.Decal, TailStage.BeforeToneMap, TailStage.EffectsBeforeToneMap,
		TailStage.DecalAfterToneMap, TailStage.AfterToneMap, TailStage.EffectsAfterToneMap,
		TailStage.Overlay,
	];
	assert tailStageCount(false) == (ldr.length as int32);
	for (let i = 0; i < (ldr.length as int32); i++) { assert tailStageAt(false, i) == ldr[i]; }
}

test "a material in a tone-map phase may test and write depth, as the scene lists do" {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	for (const phase of [Phase.BeforeToneMap, Phase.AfterToneMap, Phase.Overlay]) {
		for (const state of [
			RenderState.defaults(), RenderState.defaults().withDepth(true, Compare.LessEqual),
			RenderState.defaults().withDepth(false, Compare.Always),
		]) {
			assert addMaterial(context, Material.plain(Program.Particle, state, phase)).ok;
		}
	}
}

// Accepted frames make the renderer's stand-in textures, so this runs on the dummy device.
when (voidDummy) {
	function coreOf(scene: Scene3D, preset: Preset): Renderer {
		const created = Renderer.createDrawing(scene.context, preset);
		if (!created.ok) { unreachable; }
		return created.value;
	}

	test "a frame counts and culls the tone-map lists, and writes the late frame block unexposed" {
		doorSetup(null, null, 2, 0, 1);
		const scene = phaseScene();
		let items: Vec<DrawItem> = [];
		const _count = refresh(scene, items);
		const core: Renderer = coreOf(scene, Preset.Core);
		setExposure(core, 1.0);
		setToneMode(core, ToneMode.Reinhard);
		core.linearOutput = true;
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		camera[0] = 1.0; camera[5] = 1.0; camera[10] = 1.0; camera[15] = 1.0;
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const began = beginFrame(core, items, camera, lights, scene.itemCulls);
		assert began.ok;
		assert core.culledCount == 6;
		for (const phase of [Phase.Opaque, Phase.Alpha, Phase.Additive, Phase.BeforeToneMap,
			Phase.AfterToneMap, Phase.Overlay]) {
			assert core.phaseCount(phase) == 1;
		}
		assert core.phaseCount(Phase.Decal) == 0 && core.phaseCount(Phase.DecalAfterToneMap) == 0;
		const values = core.context.uniforms.values;
		const frame: int32 = core.frameBlock.offset;
		const late: int32 = core.lateFrameBlock.offset;
		assert values[frame + FRAME_LINEAR] == 1.0 && values[late + FRAME_LINEAR] == 0.0;
		assert values[frame + FRAME_EXPOSURE] > 2.7 && values[late + FRAME_EXPOSURE] == 1.0;
		assert values[frame + FRAME_TONE_MODE] == 1.0 && values[late + FRAME_TONE_MODE] == 0.0;
		doorShutdown();
	}

	test "a fogged frame needs its eye, and what is drawn over the tone map stays out of the fog" {
		doorSetup(null, null, 2, 0, 1);
		const scene = phaseScene();
		let items: Vec<DrawItem> = [];
		const _count = refresh(scene, items);
		const core: Renderer = coreOf(scene, Preset.Core);
		setFog(core, DistanceFog.hazeOf(vec3(1.0, 1.0, 1.0), { kind: FogFalloffKind.Linear, start: 5.0, end: 50.0 }));
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		camera[0] = 1.0; camera[5] = 1.0; camera[10] = 1.0; camera[15] = 1.0;
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const blind = beginFrame(core, items, camera, lights, scene.itemCulls);
		assert !blind.ok && blind.error == RendererError.CameraPosition;
		setCameraPosition(core, vec3(0.0, 0.0, 0.0));
		assert beginFrame(core, items, camera, lights, scene.itemCulls).ok;
		const values = core.context.uniforms.values;
		const frame: int32 = core.frameBlock.offset + FRAME_FOG_RANGE;
		assert values[frame] == 5.0 && values[frame + 1] == 50.0 && values[frame + 3] == 1.0;
		assert values[core.lateFrameBlock.offset + FRAME_FOG_RANGE + 3] == 0.0;
		doorShutdown();
	}

	test "the pixel-art preset refuses an item in a tone-map phase by name" {
		doorSetup(null, null, 2, 0, 1);
		const scene = phaseScene();
		let items: Vec<DrawItem> = [];
		const _count = refresh(scene, items);
		const core: Renderer = coreOf(scene, Preset.PixelArt);
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		camera[0] = 1.0; camera[5] = 1.0; camera[10] = 1.0; camera[15] = 1.0;
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const began = beginFrame(core, items, camera, lights, scene.itemCulls);
		assert !began.ok && began.error == RendererError.TonePhasePreset;
		doorShutdown();
	}
}
