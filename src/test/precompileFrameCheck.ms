// A precompile frame builds programs within its budget and holds back the draws it did not reach,
// so a host repeats it until nothing is held and then draws with nothing left to build.

import { Vec4f } from "../shader/std";
import { VertexWorld } from "../void3d/shader3d";
import { AppMaterialFamily, appMaterial, appMaterialFamily, blockSlot } from "../void3d/appMaterial";

struct LiftBlock {
	lift: Vec4f;
}

struct LiftBindings {
	liftParams: LiftBlock;
}

function lifted(v: VertexWorld, b: LiftBindings): VertexWorld {
	return { local: v.local, position: v.position + b.liftParams.lift.xyz, normal: v.normal };
}

appMaterial(liftedFamily, ["lit", "litCutout"], [lifted]);

when (voidDummy) {
	import { Vec4, identity, vec3 } from "../math/math3d";
	import { Face, RenderState, withCulling } from "../gpu/state";
	import { livePipelines } from "../gpu/door";
	import { askedPipelinesFinished, finishAskedPipelines, holdAskedPipelines } from "../webgpu/dummy/backend.ms";
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import {
		Program, ProgramKey, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
		MATERIAL_UNIFORM_LENGTH,
	} from "../void3d/gpu3d";
	import {
		DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError, addMaterial, addMeshData,
		reserveBlock, reserveUniforms, writeUniforms,
	} from "../void3d/draw";
	import { Material, Phase, TypedBlock, UniformBlock, withSegments } from "../void3d/material";
	import { MATERIAL_ALPHA_KILL } from "../void3d/materialBlock";
	import { UniformError } from "../void3d/uniformPool";
	import { MeshData, MeshError, Rgba, addQuad } from "../void3d/meshData";
	import {
		ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, endPrepared, precompileFrame, prepareFrame,
	} from "../void3d/forwardRenderer";
	import { ItemCulls, writeItemCull } from "../void3d/itemCull";

	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

	// What tells the scene's two materials apart: their stock program, the row of an app's own
	// material, or a render state on one program.
	enum Apart { Program, AppRow, State }

	function material(context: DrawContext, key: ProgramKey, state: RenderState, app: boolean): MaterialId {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { console.error("reserveUniforms failed"); unreachable; }
		let values: Vec<float32> = new Array(MATERIAL_UNIFORM_LENGTH);
		values[MATERIAL_ALPHA_KILL] = 0.5;
		const written: Result<int32, UniformError> = writeUniforms(context, block.value, values);
		if (!written.ok) { console.error("writeUniforms failed"); unreachable; }
		const stock: Material = { ...Material.keyed(key, state, Phase.Opaque), uniforms: block.value };
		let whole: Material = stock;
		if (app) {
			const lift: Result<TypedBlock<LiftBlock>, UniformError> =
				reserveBlock<LiftBlock>(context, liftedFamily.blockSlot());
			if (!lift.ok) { console.error("reserveBlock failed"); unreachable; }
			whole = stock.withSegments(liftedFamily, lift.value.block);
		}
		const made: Result<MaterialId, MaterialError> = addMaterial(context, whole);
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

	interface Shown { renderer: ForwardRenderer; items: Vec<DrawItem>; culls: ItemCulls; }

	function sceneOn(context: DrawContext, apart: Apart): Shown {
		const mesh: MeshId = quad(context);
		const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR, true);
		if (!made.ok) { console.error("create: " + made.error.toString()); unreachable; }
		const plain = RenderState.defaults();
		const app = apart == Apart.AppRow;
		const opaque: MaterialId = material(context, ProgramKey.of(Program.Lit), plain, app);
		const other: MaterialId = apart == Apart.State
			? material(context, ProgramKey.of(Program.Lit), plain.withCulling(Face.None), app)
			: material(context, ProgramKey.of(Program.Lit).withCutout(), plain, app);
		const items: Vec<DrawItem> = [
			{ mesh: mesh, material: opaque, world: identity() },
			{ mesh: mesh, material: other, world: identity() },
		];
		let culls: ItemCulls = ItemCulls.create();
		for (let i = 0; i < (items.length as int32); i++) {
			culls.writeItemCull(i, items[i], context.meshData);
		}
		return { renderer: made.value, items: items, culls: culls };
	}

	// Answers what each precompile frame held back with `budgetMs`, until one held none, then
	// how many pipelines a shown frame after them made, on the same scene or on a second one with
	// a DrawContext of its own; with `kept`, every frame draws from the scene's kept rows.
	function heldPerFrame(
		budgetMs: float64, secondScene: boolean, apart: Apart = Apart.Program, kept: boolean = false,
	): int32[] {
		doorSetup(null, null, 2, 0, 1);
		let scene: Shown = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH), apart);
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		let held: int32[] = [];
		for (let frame = 0; frame < 8; frame++) {
			const step: Result<int32, ForwardError> =
				precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, budgetMs,
					kept ? scene.culls : null);
			if (!step.ok) { console.error("precompileFrame: " + step.error.toString()); unreachable; }
			held.push(step.value);
			if (step.value == 0) { break; }
		}
		if (secondScene) { scene = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH), apart); }
		const pipelines: int32 = livePipelines();
		const shown: Result<int32, ForwardError> = prepareFrame(
			scene.renderer, scene.items, camera, lights, 64, 64, kept ? scene.culls : null,
		);
		if (!shown.ok) { console.error("prepareFrame: " + shown.error.toString()); unreachable; }
		if (shown.value != 2) { console.error("prepareFrame drew " + String(shown.value)); unreachable; }
		endPrepared(scene.renderer);
		held.push(livePipelines() - pipelines);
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

	test "an app's own materials are built within the budget too, one program a frame past it" {
		const held = heldPerFrame(0.0, false, Apart.AppRow);
		assert held.length == 3;
		assert held[0] == 1;
		assert held[1] == 0;
		assert held[2] == 0;
	}

	test "a second pipeline of a program already made is built within the budget too" {
		const held = heldPerFrame(0.0, false, Apart.State);
		assert held.length == 3;
		assert held[0] == 1;
		assert held[1] == 0;
		assert held[2] == 0;
	}

	test "a precompile given the scene's kept rows builds what the shown frame draws from them" {
		const held = heldPerFrame(0.0, false, Apart.Program, true);
		assert held.length == 3;
		assert held[0] == 1;
		assert held[1] == 0;
		assert held[2] == 0;
	}

	test "a pipeline compiled on another thread holds its draw back until it is ready, whatever the budget" {
		doorSetup(null, null, 2, 0, 1);
		const scene: Shown = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH), Apart.Program);
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		holdAskedPipelines(true);
		const before: int32 = livePipelines();
		for (let frame = 0; frame < 3; frame++) {
			const step = precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, 60000.0);
			assert step.ok && step.value == 2;
			assert livePipelines() == before;
		}
		finishAskedPipelines();
		const ready = precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, 60000.0);
		assert ready.ok && ready.value == 0;
		assert livePipelines() == before + 2;
		holdAskedPipelines(false);
		doorShutdown();
	}

	test "a precompile frame starts what it asked for, though no draw asks after it" {
		doorSetup(null, null, 2, 0, 1);
		const scene: Shown = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH), Apart.Program);
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		holdAskedPipelines(true);
		const step = precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, 60000.0);
		assert step.ok && step.value == 2;
		finishAskedPipelines();
		assert askedPipelinesFinished();
		holdAskedPipelines(false);
		doorShutdown();
	}

	test "a frame shown before its pipelines are ready makes them in place and draws everything" {
		doorSetup(null, null, 2, 0, 1);
		const scene: Shown = sceneOn(DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH), Apart.Program);
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		holdAskedPipelines(true);
		const step = precompileFrame(scene.renderer, scene.items, camera, lights, 64, 64, 60000.0);
		assert step.ok && step.value == 2;
		const shown = prepareFrame(scene.renderer, scene.items, camera, lights, 64, 64);
		assert shown.ok && shown.value == 2;
		endPrepared(scene.renderer);
		holdAskedPipelines(false);
		doorShutdown();
	}
}
