// A stencilled material's draw applies its reference after its pipeline, and a scene pass over a
// DepthStencil depth clears the stencil; without either the reference stays 0 and the stencil holds
// whatever the texture started with. The device is the dummy one.

when (voidDummy) {
	import { Vec4, identity, vec3 } from "../math/math3d";
	import { RenderState, Stencil, StencilOp, Compare } from "../gpu/state";
	import { LoadAction } from "../gpu/door";
	import { doorSetup, doorShutdown, doorStencilReference } from "../gpu/doorGpu.ms";
	import {
		Program, ProgramKey, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
		MATERIAL_UNIFORM_LENGTH,
	} from "../void3d/gpu3d";
	import {
		DrawContext, DrawItem, MeshId, MaterialId, MaterialError, MeshUploadError, addMaterial, addMeshData, reserveUniforms, 
	} from "../void3d/draw";
	import { Material, Phase, UniformBlock } from "../void3d/material";
	import { UniformError } from "../void3d/uniformPool";
	import { MeshData, MeshError, Rgba, addQuad } from "../void3d/meshData";
	import {
		ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, endPrepared,
	} from "../void3d/forwardRenderer";

	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

	function material(context: DrawContext, reference: uint8): MaterialId {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { unreachable; }
		const stencil: Stencil = Stencil.defaults()
			.withOps(StencilOp.Keep, StencilOp.Keep, StencilOp.Replace)
			.withReference(reference);
		const made: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.keyed(
				ProgramKey.of(Program.Lit), RenderState.defaults().withStencil(stencil), Phase.Opaque,
			),
			uniforms: block.value,
		});
		if (!made.ok) { unreachable; }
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

	function referenceAfterDraw(reference: uint8): int32 {
		doorSetup(null, null, 2, 0, 1);
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		const mesh: MeshId = quad(context);
		const made: Result<ForwardRenderer, ForwardError> =
			ForwardRenderer.create(context, CLEAR, true);
		if (!made.ok) { unreachable; }
		const renderer: ForwardRenderer = made.value;
		let items: Vec<DrawItem> =
			[{ mesh: mesh, material: material(context, reference), world: identity() }];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const result: Result<int32, ForwardError> =
			prepareFrame(renderer, items, camera, lights, 64, 64);
		if (!result.ok || result.value != 1) { return -1; }
		const applied: int32 = doorStencilReference() as int32;
		endPrepared(renderer);
		doorShutdown();
		return applied;
	}

	test "a stencilled material's draw applies its reference to the pass" {
		assert referenceAfterDraw(1) == 1;
		assert referenceAfterDraw(7) == 7;
	}

	test "the forward scene pass clears the stencil of a DepthStencil depth and only then" {
		doorSetup(null, null, 2, 0, 1);
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		for (const stencil of [false, true]) {
			const made: Result<ForwardRenderer, ForwardError> =
				ForwardRenderer.create(context, CLEAR, stencil);
			if (!made.ok) { unreachable; }
			let items: Vec<DrawItem> = [];
			const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
			const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
			const prepared: Result<int32, ForwardError> =
				prepareFrame(made.value, items, camera, lights, 64, 64);
			if (!prepared.ok) { console.log(`prepareFrame: ${prepared.error.toString()}`); }
			assert prepared.ok;
			const depth = made.value.sceneDepth;
			assert depth.load == LoadAction.Clear;
			assert stencil ? depth.stencilClear == 0 : depth.stencilClear == null;
			endPrepared(made.value);
		}
		doorShutdown();
	}
}
