import { ForwardRenderer } from "../void3d/forwardRenderer";
import { Vec4 } from "../math/math3d";
import { Compare, RenderState } from "../gpu/state";
import { BloomSettings, natural } from "../void3d/bloom";
import { DrawContext, DrawItem, MeshId, addMaterial, reserveUniforms } from "../void3d/draw";
import { ForwardOutlineSettings, defaults } from "../void3d/forwardOutline";
import {
	createHdr, endPrepared, prepareFrame, setBloom, setEffects, setFxaa, setOutlineBlend, setOutlineSettings,
} from "../void3d/forwardRenderer";
import {
	LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT, Program, ProgramKey,
	VERTEX_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { Material, Phase } from "../void3d/material";
import { Scene3D, Transform3D, addMeshNode, refresh } from "../void3d/scene";
import { OUTLINE_EFFECT, ScreenEffect } from "../void3d/screenEffect";
import { added, litShape } from "./drawHelpers";

when (voidDummy) {
	import {
		doorEnableGpuTimer, doorGpuTimerPassCount, doorGpuTimerPassLabel, doorGpuTimerState, doorSetup, doorShutdown, doorSubmitFrame,
	} from "../gpu/doorGpu.ms";
	import { GPU_TIMER_OFF, GPU_TIMER_ON, GPU_TIMER_RING } from "../gpu/gpuTimer.ms";

	const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const SIZE: int32 = 64;

	// The names of one frame's passes in order, a run of one name given once.
	function passesOf(effects: Vec<ScreenEffect>): string {
		doorSetup(null, null, 2, 0, 1);
		if (doorGpuTimerState() == GPU_TIMER_OFF) { doorEnableGpuTimer(64); }
		if (doorGpuTimerState() != GPU_TIMER_ON) { unreachable; }
		const context: DrawContext = DrawContext.withGrowingUniforms(4096);
		const mesh: MeshId = added(context, litShape());
		const scene = Scene3D.create(context);
		for (const phase of [Phase.Opaque, Phase.Overlay]) {
			const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
			if (!block.ok) { unreachable; }
			const material = addMaterial(context, {
				...Material.keyed(ProgramKey.of(Program.Lit),
					RenderState.defaults().withDepth(phase == Phase.Opaque, Compare.LessEqual), phase),
				uniforms: block.value,
			});
			if (!material.ok) { unreachable; }
			if (!addMeshNode(scene, scene.rootId(), Transform3D.identity(), mesh, material.value).ok) { unreachable; }
		}
		let items: Vec<DrawItem> = [];
		if (refresh(scene, items) != 2) { unreachable; }
		const made = ForwardRenderer.createHdr(context, BLACK);
		if (!made.ok) { unreachable; }
		const renderer: ForwardRenderer = made.value;
		setBloom(renderer, BloomSettings.natural());
		setFxaa(renderer, true);
		setOutlineBlend(renderer, 1.0);
		setOutlineSettings(renderer, { ...ForwardOutlineSettings.defaults(), pixelWidth: 8.0 });
		setEffects(renderer, effects);
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		camera[0] = 1.0; camera[5] = 1.0; camera[10] = 1.0; camera[15] = 1.0;
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		for (let frame = 0; frame <= (GPU_TIMER_RING as int32); frame++) {
			const drawn = prepareFrame(renderer, items, camera, lights, SIZE, SIZE);
			if (!drawn.ok) { return drawn.error.toString(); }
			endPrepared(renderer);
			doorSubmitFrame();
		}
		let names: string[] = [];
		for (let i = 0; i < doorGpuTimerPassCount(); i++) {
			const name: string = doorGpuTimerPassLabel(i);
			if (names.length == 0 || names[names.length - 1] != name) { names.push(name); }
		}
		doorShutdown();
		return names.join(", ");
	}

	test "a frame's passes go by their names, the outline after the overlay when no list places it" {
		const passes: string = passesOf([]);
		assert passes == "scene, bloom, tone map, late items, outline mask, outline width, outline, fxaa", passes;
	}

	test "an outline placed among the effects is drawn before the overlay" {
		const passes: string = passesOf([OUTLINE_EFFECT]);
		assert passes == "scene, bloom, tone map, outline mask, outline width, outline, late items, fxaa", passes;
	}
}
