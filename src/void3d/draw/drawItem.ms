import { stop } from "../stop";
import { AppMaterialFamily, familyOf, slotIn } from "../appMaterial";
import { writePalette } from "../skinPalette";
import {
	VertexLayout,
	SKIN_UNIFORM_SLOT,
	readsInstanceRows,
	doorProgram,
	applyPipeline,
	applyUniforms,
	draw,
	drawCounted,
	uniformBlockLength,
	ProgramKey,
	Preset,
} from "../gpu3d";
import { PixelFormat } from "../../gpu/door";
import { declaresBlock } from "../../gpu/pipeline";
import { applyStencilReference } from "../../gpu/draw";
import { RenderState } from "../../gpu/state";
import { Texture } from "../../gpu/texture";
import { TextureId, TextureAlpha } from "../texture";
import {
	Material,
	NO_UNIFORMS,
	UniformBlock,
	MATERIAL_TEXTURE_ROLES,
	colorRole,
} from "../material";
import { TargetLayout } from "../../gpu/target";
import { holds } from "../uniformPool";
import {
	GpuMesh,
	isIndexed,
	elementCount,
	hasNothingToDraw,
	MESH_INSTANCE_STRIDE,
} from "./gpuMesh";
import { logicalElementCount } from "./meshes";
import { DrawItem, validRange, validInstances, skinPoseOf, validSkin, sameBatch } from "./item";
import { DrawContext, RecordedRows, VertexStorage, requireOpen } from "./context";
import { hasMesh, hasMaterial } from "./handles";
import { uploadKeptRows } from "./streams";
import { keepsItsUniforms, keepsItsTexture } from "./materials";
import { applyOnce, applyBlockHead } from "./blocks";
import { SceneTexture, NO_SCENE_TEXTURE, bindItem, textureReady } from "./bindings";
import { takeListRows, stageRows, writeItemRow, appendRows } from "./rows";
import { precompiled, pipelineOf, appProgramOf } from "./pipelines";
import { BufferId, NO_BUFFER } from "../../gpu/handles";

function stopOnSharedPalette(program: ProgramKey): void {
	stop(`drawItem batches skins on ${program.describe()}, which reads one ` +
		"palette block a draw; only the joint-storage program reads a palette per instance");
}

function stopOnNoJointBuffer(program: ProgramKey): void {
	stop(`drawItem draws ${program.describe()} with no joint buffer; ` +
		"beginFrame uploads the joints of the skins bound to the context");
}

function stopOnUntakenInstances(program: ProgramKey, layout: VertexLayout): void {
	stop(`drawItem draws ${program.describe()} on a ${layout.toString()} ` +
		"mesh with instances it does not take");
}

function stopOnAlphaMismatch(program: ProgramKey, alpha: TextureAlpha): void {
	stop(`drawItem draws ${program.describe()} for a ${alpha.toString()} ` +
		"material or texture; premultiplied input needs a premultiplied program, straight a " +
		"straight one");
}

// A float picture keeps its own values only as data texels, and is encoded as a colour otherwise.
function stopOnFloatRole(texture: TextureId, colour: boolean): void {
	stop(`drawItem reads float texture ${texture.index} as ` +
		`${colour ? "a colour" : "data"}; add it with dataTexels ${colour ? "false" : "true"}`);
}

function stopOnUnheldItem(): void {
	stop("drawItem on an item its context does not hold; beginFrame refuses one");
}

function stopOnPendingMesh(): void {
	stop("drawItem on a dynamic mesh whose vertices were not uploaded; " +
		"beginFrame uploads them, so this frame changed the mesh after it began");
}

function stopOnUnheldBlock(slot: int32): void {
	stop(`drawItem with a block at slot ${slot} its context does not hold`);
}

function stopOnReplacedBlock(): void {
	stop("drawItem with a material whose block is not the one it was added with");
}

function stopOnReplacedTexture(): void {
	stop("drawItem with a material whose texture is not the one it was added with");
}

// One item into the current pass, whose attachments match `targets`, drawn with `program`:
// the material's own, or its key in the renderer's preset (gpu3d.ms drawnIn). `globals` are
// the pass-wide blocks (camera, lights) applied before the material's own.
export function drawItem(
	context: DrawContext,
	item: Readonly<DrawItem>,
	program: ProgramKey,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
): void {
	context.requireOpen("drawItem");
	if (!context.hasMaterial(item.material)) { stopOnUnheldItem(); }
	const state: RenderState = context.materials[item.material.index].pass;
	drawItemWith(context, item, program, state, targets, globals, NO_SCENE_TEXTURE);
}

// A caster draws with h3d.mat.Material's "shadow" Pass state, not the material's main pass.
// `family` draws the item with its programs in place of the material's own, and no block or
// texture of theirs.
export function drawItemWith(
	context: DrawContext,
	item: Readonly<DrawItem>,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	family: AppMaterialFamily | null = null,
): void {
	context.requireOpen("drawItemWith");
	let rowOffset: int32 = NOT_STAGED;
	if (context.listActive) {
		rowOffset = context.takeListRows(1);
	} else {
		stageRows(context, 1);
		writeItemRow(context.rows, 0, item);
	}
	drawStaged(
		context, item, 1, rowOffset, program, state, targets, globals, scene, NO_BUFFER, family,
	);
}

// The items at `batch`, neighbours that differ only in their world matrices, as one instanced
// draw of their rows in their order (Bevy's batch_and_prepare_binned_render_phase). The pass
// list makes the batches: opaque items whose mesh, material and range are the same (sameBatch),
// so their program and state are too. A staged list was cut by sameBatch or by the cull rows' bins,
// which prove it, so the items past the first are not read.
export function drawBatchWith(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	batch: Readonly<Span<int32>>,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	family: AppMaterialFamily | null = null,
): void {
	context.requireOpen("drawBatchWith");
	const count: int32 = batch.length as int32;
	if (count == 0) { return; }
	const first: Readonly<DrawItem> = items[batch[0]];
	let rowOffset: int32 = NOT_STAGED;
	if (context.listActive) {
		rowOffset = context.takeListRows(count);
	} else {
		stageRows(context, count);
		for (let i = 0; i < count; i++) {
			if (!first.sameBatch(items[batch[i]])) { stopOnMixedBatch(i); }
			writeItemRow(context.rows, i, items[batch[i]]);
		}
	}
	drawStaged(
		context, first, count, rowOffset, program, state, targets, globals, scene, NO_BUFFER, family,
	);
}

const NOT_STAGED: int32 = -1;

export function drawKeptBatch(
	context: DrawContext,
	first: Readonly<DrawItem>,
	count: int32,
	slotOffset: int32,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	kept: BufferId,
): void {
	context.requireOpen("drawKeptBatch");
	if (count == 0) { return; }
	drawStaged(context, first, count, slotOffset, program, state, targets, globals, scene, kept);
}

// drawBatchWith for a batch whose instance rows and count the GPU wrote; `first` is any item of it.
export function drawRecordedBatch(
	context: DrawContext,
	first: Readonly<DrawItem>,
	recorded: RecordedRows,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
): void {
	context.requireOpen("drawRecordedBatch");
	context.recorded = recorded;
	drawStaged(context, first, 1, 0, program, state, targets, globals, scene);
	context.recorded = null;
}

function stopOnMixedBatch(at: int32): void {
	stop(`drawBatchWith item ${at} differs from the first in more than its world matrix`);
}

// One draw of `item`'s mesh, material and range, over the `staged` rows stageRows holds (or the
// ones at `rowOffset` of the staged list), or over its InstanceRun when it has one.
function drawStaged(
	context: DrawContext,
	item: Readonly<DrawItem>,
	staged: int32,
	rowOffset: int32,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	kept: BufferId = NO_BUFFER,
	family: AppMaterialFamily | null = null,
): void {
	requireHeld(context, item, globals);
	if (family !== null) {
		const drawnAs: Material = {
			...context.materials[item.material.index],
			appFamily: family.id,
			appBlock: NO_UNIFORMS,
			appTextures: [],
		};
		drawStagedAs(
			context, item, drawnAs, staged, rowOffset, program, state, targets, globals, scene, kept,
		);
		return;
	}
	drawStagedAs(
		context, item, context.materials[item.material.index], staged, rowOffset, program, state,
		targets, globals, scene, kept,
	);
}

function drawStagedAs(
	context: DrawContext,
	item: Readonly<DrawItem>,
	material: Material,
	staged: int32,
	rowOffset: int32,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	kept: BufferId,
): void {
	const mesh: GpuMesh = context.meshes[item.mesh.index];
	requireDrawable(context, item, mesh, program, staged);
	const run = item.instances;
	const rowsRead: boolean = readsInstanceRows(mesh.layout);
	const instanceCount: int32 = run !== null ? run.count : rowsRead ? staged : mesh.instanceCount;
	if (mesh.hasNothingToDraw() || instanceCount == 0) { return; }
	if (context.meshStorage[item.mesh.index] == VertexStorage.Pending) { stopOnPendingMesh(); }
	const declared: TextureAlpha = material.program.premultiplied ?
		TextureAlpha.Premultiplied : TextureAlpha.Straight;
	// Depth has no colour to premultiply, and the alpha a caster cuts by is the same either way.
	const colored: boolean = program.preset != Preset.Shadow;
	if (colored && program.premultiplied != material.program.premultiplied) {
		stopOnAlphaMismatch(program, declared);
	}
	if (!precompiled(context, material, mesh, program, state, targets, kept)) { return; }
	if (!texturesReady(context, material, program, declared, colored)) { return; }
	const doorId: int32 =
		material.appFamily == 0 ? doorProgram(program) : appProgramOf(material, program);
	if (program.jointStorage && context.joints.rows.buffer == NO_BUFFER) {
		stopOnNoJointBuffer(program);
	}
	const layout: VertexLayout = kept != NO_BUFFER ? VertexLayout.LitResident : mesh.layout;
	applyPipeline(context.pipelineOf(doorId, mesh, layout, state, targets));
	if (state.stencil != null) { applyStencilReference(state.stencil.reference); }
	bindRows(context, item, mesh, material, scene, staged, rowOffset, program, doorId, kept);
	applyBlocks(context, item, material, program, doorId, globals);
	drawElements(context, item, mesh, instanceCount);
}

function requireHeld(
	context: DrawContext,
	item: Readonly<DrawItem>,
	globals: Readonly<Span<UniformBlock>>,
): void {
	if (!context.hasMesh(item.mesh) || !context.hasMaterial(item.material)) { stopOnUnheldItem(); }
	for (const block of globals) {
		if (!context.uniforms.holds(block)) { stopOnUnheldBlock(block.slot); }
	}
	if (!context.keepsItsUniforms(item.material)) { stopOnReplacedBlock(); }
	if (!context.keepsItsTexture(item.material)) { stopOnReplacedTexture(); }
}

function requireDrawable(
	context: DrawContext,
	item: Readonly<DrawItem>,
	mesh: GpuMesh,
	program: ProgramKey,
	staged: int32,
): void {
	if (!item.validRange(context.logicalElementCount(item.mesh.index)) ||
		!item.validSkin(program)) {
		stop("drawItem with invalid skin pose or element range");
	}
	if (!item.validInstances(context, program)) { stopOnUntakenInstances(program, mesh.layout); }
	if (staged > 1 && program.skinned && !program.jointStorage) { stopOnSharedPalette(program); }
}

function texturesReady(
	context: DrawContext,
	material: Material,
	program: ProgramKey,
	declared: TextureAlpha,
	colored: boolean,
): boolean {
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (!texture.isTexture()) { continue; }
		const alpha: TextureAlpha = context.textureAlphas[texture.index];
		if (colored && colorRole(role) && alpha != declared) {
			stopOnAlphaMismatch(program, alpha);
		}
		if (!context.textureReady(texture.index)) { return false; }
		const texels: Texture | null = context.textures[texture.index].texture;
		if (colored && texels !== null && texels.format == PixelFormat.Rgba16f &&
			texels.linear == colorRole(role)) {
			stopOnFloatRole(texture, colorRole(role));
		}
	}
	for (const texture of material.appTextures) {
		if (!context.textureReady(texture.index)) { return false; }
	}
	return true;
}

function bindRows(
	context: DrawContext,
	item: Readonly<DrawItem>,
	mesh: GpuMesh,
	material: Material,
	scene: SceneTexture,
	staged: int32,
	rowOffset: int32,
	program: ProgramKey,
	doorId: int32,
	kept: BufferId,
): void {
	if (kept != NO_BUFFER) {
		bindItem(context, mesh, context.listBuffer, rowOffset, material, scene, doorId, kept);
		return;
	}
	const recorded: RecordedRows | null = context.recorded;
	if (recorded !== null) {
		bindItem(context, mesh, recorded.rows, recorded.rowOffset, material, scene, doorId);
		return;
	}
	const run = item.instances;
	if (run !== null) {
		if (context.meshStorage[run.stream.index] == VertexStorage.Pending &&
			!uploadKeptRows(context, run.stream.index)) {
			stop("drawItem could not upload a remade instance stream's kept rows");
		}
		const stream: GpuMesh = context.meshes[run.stream.index];
		bindItem(context, mesh, stream.instanceBuffer, run.first * MESH_INSTANCE_STRIDE * 4,
			material, scene, doorId);
		return;
	}
	if (!readsInstanceRows(mesh.layout)) {
		bindItem(context, mesh, NO_BUFFER, 0, material, scene, doorId);
		return;
	}
	const joints: BufferId = program.jointStorage ? context.joints.rows.buffer : NO_BUFFER;
	const morph = item.morph;
	if (rowOffset != NOT_STAGED) {
		bindItem(context, mesh, context.listBuffer, rowOffset, material, scene, doorId, joints,
			morph);
		return;
	}
	const offset: int32 = appendRows(context, staged);
	bindItem(context, mesh, context.rowBuffer, offset, material, scene, doorId, joints, morph);
}

function applyBlocks(
	context: DrawContext,
	item: Readonly<DrawItem>,
	material: Material,
	program: ProgramKey,
	doorId: int32,
	globals: Readonly<Span<UniformBlock>>,
): void {
	const pose = item.skinPoseOf();
	if (pose !== null && !program.jointStorage) {
		pose.palettes[item.skinPalette].writePalette(pose.jointMatrices, context.joints.block);
		applyUniforms(SKIN_UNIFORM_SLOT, context.joints.block);
	}
	for (const block of globals) {
		if (context.pipelines.declaresBlock(doorId, block.slot)) {
			context.applyOnce(block, block.length);
		}
	}
	if (material.appFamily != 0) {
		const slot: int32 = familyOf(material.appFamily).slotIn(doorId);
		if (slot >= 0) {
			context.applyOnce({ ...material.appBlock, slot: slot }, material.appBlock.length);
		}
	}
	// A caster that does not cut reads none of its material's block.
	if (material.uniforms.length > 0 &&
		context.pipelines.declaresBlock(doorId, material.uniforms.slot)) {
		const declared: int32 = uniformBlockLength(program, material.uniforms.slot);
		context.applyBlockHead(material.uniforms, program, declared);
	}
}

function drawElements(
	context: DrawContext,
	item: Readonly<DrawItem>,
	mesh: GpuMesh,
	instanceCount: int32,
): void {
	const recorded: RecordedRows | null = context.recorded;
	if (recorded !== null) {
		drawCounted(recorded.records, recorded.offset);
		return;
	}
	const run = item.instances;
	const range = item.range;
	const record: BufferId =
		run !== null ? context.meshes[run.stream.index].drawRecord : mesh.drawRecord;
	if (record != NO_BUFFER) {
		if (!mesh.isIndexed() || range !== null) { stopOnIndirectShape(); }
		drawCounted(record);
	} else if (range === null) {
		draw(0, mesh.elementCount(), instanceCount);
	} else {
		draw(range.base, range.count, instanceCount);
	}
}

function stopOnIndirectShape(): never {
	stop("a stream a compute pass writes draws a whole indexed mesh; this node's " +
		"mesh has no index buffer or draws a range of it");
}
