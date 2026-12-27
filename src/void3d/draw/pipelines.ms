import { stop } from "../stop";
import { familyOf, programFor } from "../appMaterial";
import {
	VertexLayout,
	doorProgram,
	builtDoorProgram,
	doorLayout,
	programRow,
	ProgramKey,
} from "../gpu3d";
import { contextGeneration, startAskedPipelines } from "../../gpu/door";
import { RenderState } from "../../gpu/state";
import { Material } from "../material";
import { IndexType, PipelineStanding, pipelineAhead, pipelineFor } from "../../gpu/pipeline";
import { TargetLayout } from "../../gpu/target";
import { GpuMesh, isIndexed, indexType } from "./gpuMesh";
import { DrawContext } from "./context";
import { NO_PIPELINE, NO_SHADER, PipelineId } from "../../gpu/handles";

// The pipeline the last draw got, and every input its key was made of, with the context and its
// generation: a draw that repeats them takes the id again without making the key. A pipeline
// exists only while its program's shader does, and releasePipelines drops both.
export struct PipelineMemo {
	serial: int32;
	generation: int32;
	program: int32;
	layout: VertexLayout;
	indexed: boolean;
	format: IndexType;
	state: RenderState;
	targets: TargetLayout;
	pipeline: PipelineId;
}

export function holds(
	this memo: PipelineMemo,
	next: PipelineMemo,
	shaderLive: boolean,
): boolean {
	return shaderLive && memo.serial == next.serial && memo.generation == next.generation &&
		memo.program == next.program && memo.layout == next.layout &&
		memo.indexed == next.indexed && memo.format == next.format &&
		memo.state == next.state && memo.targets == next.targets;
}

let pipelineMemo: PipelineMemo | null = null;

// A frame that only prepares pipelines (forwardRenderer precompileFrame) builds them until its
// budget is spent, then holds back each draw whose pipeline is unbuilt, as Babylon skips a submesh
// whose effect is not ready (Meshes/mesh.pure.ts:4021-4035 @dafb8b0); one build always runs, so
// every frame advances.
class Precompile {
	until: float64 = 0.0;
	built: int32 = 0;
	held: int32 = 0;

	// Whether the budget holds the next build back; one it lets through is counted.
	spent(): boolean {
		if (this.built > 0 && performance.now() > this.until) {
			this.held++;
			return true;
		}
		this.built++;
		return false;
	}
}

let precompiling: Precompile | null = null;

export function openPrecompile(budgetMs: float64): void {
	if (precompiling !== null) { stop("openPrecompile inside a precompile frame"); }
	let p = new Precompile();
	p.until = performance.now() + budgetMs;
	precompiling = p;
}

// The draws this precompile frame held back for an unbuilt pipeline.
export function closePrecompile(): int32 {
	const p = precompiling;
	if (p === null) { stop("closePrecompile without openPrecompile"); }
	precompiling = null;
	startAskedPipelines();
	return p.held;
}

// In a precompile frame, builds the item's program and pipeline before its textures are read,
// since a program does not depend on them; false when the budget holds the draw back.
export function precompiled(
	context: DrawContext,
	material: Material,
	mesh: GpuMesh,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	kept: uint32,
): boolean {
	const p = precompiling;
	if (p === null) { return true; }
	const layout: VertexLayout = kept != 0 ? VertexLayout.LitResident : mesh.layout;
	let linked: int32 =
		material.appFamily == 0 ? builtDoorProgram(program) : appProgramOf(material, program);
	const unlinked = linked < 0;
	if (unlinked) {
		if (p.spent()) { return false; }
		linked = doorProgram(program);
	}
	const standing = pipelineAhead(
		context.pipelines, linked, doorLayout(layout), mesh.isIndexed(), state, targets,
		mesh.indexType(),
	);
	if (standing == PipelineStanding.Waits) {
		p.held++;
		return false;
	}
	if (standing == PipelineStanding.Missing && !unlinked && p.spent()) { return false; }
	const _pipeline: PipelineId = context.pipelineOf(linked, mesh, layout, state, targets);
	return true;
}

export function pipelineOf(
	this context: DrawContext,
	doorId: int32,
	mesh: GpuMesh,
	layout: VertexLayout,
	state: RenderState,
	targets: TargetLayout,
): PipelineId {
	const asked: PipelineMemo = {
		serial: context.serial, generation: contextGeneration(), program: doorId,
		layout: layout, indexed: mesh.isIndexed(), format: mesh.indexType(), state: state,
		targets: targets.resolved(), pipeline: NO_PIPELINE,
	};
	const memo = pipelineMemo;
	const shaderLive: boolean = !context.pipelines.closed &&
		doorId < (context.pipelines.shaders.length as int32) &&
		context.pipelines.shaders[doorId] != NO_SHADER;
	if (memo !== null && memo.holds(asked, shaderLive)) { return memo.pipeline; }
	const pipeline: PipelineId = pipelineFor(
		context.pipelines, doorId, doorLayout(asked.layout), asked.indexed, state, asked.targets,
		asked.format,
	);
	pipelineMemo = { ...asked, pipeline: pipeline };
	return pipeline;
}

// The program an appMaterial family draws `key` with; the renderer refuses a row the family lacks
// before a draw reaches here.
export function appProgramOf(material: Material, key: ProgramKey): int32 {
	const family = familyOf(material.appFamily);
	const program: int32 = family.programFor(programRow(key));
	if (program < 0) { stop(`appMaterial ${family.name} has no program for ${key.describe()}`); }
	return program;
}
