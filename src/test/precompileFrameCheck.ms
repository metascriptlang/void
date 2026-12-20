// A precompile frame builds programs within its budget and holds back the draws it did not reach,
// so a host repeats it until nothing is held and then draws with nothing left to build.

when (voidDummy) {
	import { Vec4, identity, vec3 } from "../math/math3d";
	import { RenderState } from "../gpu/state";
	import { liveShaders } from "../gpu/door";
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import {
		Program, ProgramKey, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
		MATERIAL_UNIFORM_LENGTH,
	} from "../void3d/gpu3d";
	import {
		DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError, addMaterial, addMeshData,
		reserveUniforms, writeUniforms,
	} from "../void3d/draw";
	import { Material, Phase, UniformBlock } from "../void3d/material";
	import { MATERIAL_ALPHA_KILL } from "../void3d/materialBlock";
	import { UniformError } from "../void3d/uniformPool";
	import { MeshData, MeshError, Rgba, addQuad } from "../void3d/meshData";
	import {
		ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, endPrepared, precompileFrame, prepareFrame,
	} from "../void3d/forwardRenderer";

	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

	function material(context: DrawContext, key: ProgramKey, state: RenderState, phase: Phase): MaterialId {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { console.error("reserveUniforms failed"); unreachable; }
		let values: Vec<float32> = new Array(MATERIAL_UNIFORM_LENGTH);
		values[MATERIAL_ALPHA_KILL] = 0.5;
		const written: Result<int32, UniformError> = writeUniforms(context, block.value, values);
		if (!written.ok) { console.error("writeUniforms failed"); unreachable; }
		const made: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.keyed(key, state, phase),
			uniforms: block.value,
		});
		if (!made.ok) { console.error("addMaterial: " + made.error.toString()); unreachable; }
		return made.value;
	}

	function quad(context: DrawContext): MeshId {
		let data: MeshData = MeshData.empty();
		const white: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		const built: Result<int32, MeshError> = addQuad(
			data, vec3(-1.0, -1.0, 0.0), vec3(1.0, -1.0, 0.0), vec3(1.0, 1.0, 0.0),
			vec3(-1.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), white,
		);
		if (!built.ok) { unreachable; }
		const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
		if (!uploaded.ok) { unreachable; }
		return uploaded.value;
	}

	interface Shown { renderer: ForwardRenderer; items: Vec<DrawItem>; }

	function sceneOn(context: DrawContext): Shown {
		const mesh: MeshId = quad(context);
		const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR, true);
		if (!made.ok) { console.error("create: " + made.error.toString()); unreachable; }
		const opaque: MaterialId =
			material(context, ProgramKey.of(Program.Lit), RenderState.defaults(), Phase.Opaque);
		const cutout: MaterialId =
			material(context, ProgramKey.of(Program.Lit).withCutout(), RenderState.defaults(), Phase.Opaque);
		return {
			renderer: made.value,
			items: [
				{ mesh: mesh, material: opaque, world: identity() },
				{ mesh: mesh, material: cutout, world: identity() },
			],
		};
	}

	// Answers what each precompile frame held back with `budgetMs`, until one held none, then
	// how many shaders a shown frame after them made, on the same scene or on a second one with
	// a DrawContext of its own.
	function heldPerFrame(budgetMs: float64, secondScene: boolean): int32[] {
		doorSetup(null, null, 2, 0, 1);
		let scene: Shown = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH));
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		let held: int32[] = [];
		for (let frame = 0; frame < 8; frame++) {
			const step: Result<int32, ForwardError> =
				precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, budgetMs);
			if (!step.ok) { console.error("precompileFrame: " + step.error.toString()); unreachable; }
			held.push(step.value);
			if (step.value == 0) { break; }
		}
		if (secondScene) { scene = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH)); }
		const shaders: int32 = liveShaders();
		const shown: Result<int32, ForwardError> =
			prepareFrame(scene.renderer, scene.items, camera, lights, 64, 64);
		if (!shown.ok) { console.error("prepareFrame: " + shown.error.toString()); unreachable; }
		if (shown.value != 2) { console.error("prepareFrame drew " + String(shown.value)); unreachable; }
		endPrepared(scene.renderer);
		held.push(liveShaders() - shaders);
		doorShutdown();
		return held;
	}

	test "a precompile frame past its budget builds one program and holds back the other's draw" {
		const held = heldPerFrame(0.0, false);
		assert held.length == 3;
		assert held[0] == 1;
		assert held[1] == 0;
		assert held[2] == 0;
	}

	test "a precompile frame within its budget builds every program at once" {
		const held = heldPerFrame(60000.0, false);
		assert held.length == 2;
		assert held[0] == 0;
		assert held[1] == 0;
	}

	test "a second scene with a DrawContext of its own draws with the shaders the first precompiled" {
		const held = heldPerFrame(60000.0, true);
		assert held.length == 2;
		assert held[0] == 0;
		assert held[1] == 0;
	}
}
