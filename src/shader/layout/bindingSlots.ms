import {
	Access,
	ExprKind,
	Intrinsic,
	ResourceKind,
	SamplerType,
	ShaderExpr,
	ShaderModule,
	ShaderResource,
	ShaderStage,
	ShaderTypeKind,
} from "../ir";
import { stmtExprs } from "../irWalk";
import { TexturePair, readsFrom } from "../specialize";
import { ShaderTarget, isGl } from "./shaderTarget";
import { uniformBlockLayout } from "./hostLayout";

export const MAX_UNIFORM_SLOTS = 8;
export const MAX_VIEW_SLOTS = 19;
export const MAX_SAMPLER_SLOTS = 16;

// WebGPU's default maxSampledTexturesPerShaderStage: fewer than the view slots, which storage
// buffers take too.
export const MAX_STAGE_TEXTURES = 16;

const SAMPLER_BINDING_BASE = 32;

const ES_VERTEX_UNIFORM_VECTORS = 256;

const ES_FRAGMENT_UNIFORM_VECTORS = 224;

export const DUMMY_SAMPLER = "SPIRV_Cross_DummySampler";

export struct BindingSlot {
	resource: int32;
	texture: int32;
	stage: ShaderStage;
	group: int32;
	binding: int32;
	nativeSlot: int32;
	nativeName: string;
	textureBinding: int32;
}

struct Used {
	resource: int32;
	stage: ShaderStage;
}

struct PairUse {
	pair: TexturePair;
	stage: ShaderStage;
}

const UNPLACED = -2;

function highest(next: int32[], stages: int32[]): int32 {
	let slot = 0;
	for (const st of stages) { if (next[st] > slot) { slot = next[st]; } }
	return slot;
}

function stageIndex(s: ShaderStage): int32 {
	return match (s) {
		ShaderStage.Vertex => 0,
		ShaderStage.Fragment => 1,
		ShaderStage.Compute => 2,
	};
}

function isView(kind: ResourceKind): boolean {
	return kind == ResourceKind.Texture || kind == ResourceKind.StorageBuffer ||
		kind == ResourceKind.StorageTexture;
}

export function slotLimit(kind: ResourceKind): int32 {
	return match (kind) {
		ResourceKind.UniformBlock => MAX_UNIFORM_SLOTS,
		ResourceKind.Sampler => MAX_SAMPLER_SLOTS,
		ResourceKind.Texture | ResourceKind.StorageBuffer |
			ResourceKind.StorageTexture => MAX_VIEW_SLOTS,
	};
}

function sameSpace(a: ShaderResource, b: ShaderResource): boolean {
	return a.kind == b.kind || isView(a.kind) && isView(b.kind);
}

// The binding a bind group names a resource by: samplers sit past the views of their group.
export function deviceBinding(r: ShaderResource): int32 {
	return r.kind == ResourceKind.Sampler ? SAMPLER_BINDING_BASE + r.binding : r.binding;
}

function slotOf(m: ShaderModule, u: Used, target: ShaderTarget): BindingSlot {
	const r = m.resources[u.resource];
	const native = target == ShaderTarget.Hlsl5 || target == ShaderTarget.Msl;
	const uniform = r.kind == ResourceKind.UniformBlock;
	return {
		resource: u.resource,
		texture: -1,
		stage: u.stage,
		group: uniform ? 0 : 1,
		binding: deviceBinding(r),
		nativeSlot: native && (uniform || r.kind == ResourceKind.Sampler) ? r.binding : -1,
		nativeName: uniform && isGl(target) ? r.name : "",
		textureBinding: -1,
	};
}

function samplerlessReads(e: ShaderExpr, out: int32[]): void {
	const fetch = e.kind == ExprKind.Intrinsic && (e.intrinsic == Intrinsic.TextureLoad ||
		e.intrinsic == Intrinsic.TextureDimensions ||
		e.intrinsic == Intrinsic.TextureNumSamples || e.intrinsic == Intrinsic.TextureNumLevels ||
		e.intrinsic == Intrinsic.TextureNumLayers);
	if (fetch && e.operands.length > 0 && e.operands[0].kind == ExprKind.Resource &&
		e.operands[0].type.kind == ShaderTypeKind.Texture &&
		!e.operands.some((o) => o.type.kind == ShaderTypeKind.Sampler) &&
		!out.includes(e.operands[0].index)) {
		out.push(e.operands[0].index);
	}
	for (const o of e.operands) { samplerlessReads(o, out); }
}

function fetchesThrough(m: ShaderModule, use: PairUse, texture: int32, stage: ShaderStage):
	boolean {
	return use.stage == stage && use.pair.texture == texture && use.pair.sampler >= 0 &&
		m.resources[use.pair.sampler].samplerType != SamplerType.Comparison;
}

function pairSamplerBinding(m: ShaderModule, pair: TexturePair): int32 {
	return pair.sampler < 0 ? -1 : m.resources[pair.sampler].binding;
}

function esUniformBudget(m: ShaderModule, used: Used[]): Result<void, string> {
	for (const stage of [ShaderStage.Vertex, ShaderStage.Fragment]) {
		let vectors = 0;
		for (const u of used) {
			if (u.stage != stage || m.resources[u.resource].kind != ResourceKind.UniformBlock) {
				continue;
			}
			const layout = try uniformBlockLayout(m, u.resource);
			vectors += layout.size / 16;
		}
		const vertex = stage == ShaderStage.Vertex;
		const limit = vertex ? ES_VERTEX_UNIFORM_VECTORS : ES_FRAGMENT_UNIFORM_VECTORS;
		if (vectors > limit) {
			return Result.err("the " + (vertex ? "vertex" : "fragment") + " stage reads " +
				String(vectors) + " uniform vec4s; GLSL ES 3.0 guarantees " + String(limit));
		}
	}
	return Result.ok(null);
}

function useResource(
	m: ShaderModule,
	used: Used[],
	index: int32,
	stage: ShaderStage,
	target: ShaderTarget,
): Result<void, string> {
	const r = m.resources[index];
	const owner = "resource '" + r.name + "'";
	const seen = used.filter((u) => u.resource == index);
	if (seen.some((u) => u.stage == stage)) { return Result.ok(null); }
	if (seen.length > 0) {
		used.push({ resource: index, stage });
		return Result.ok(null);
	}
	if (r.binding < 0 || r.binding >= slotLimit(r.kind)) {
		return Result.err(owner + ": @binding(" + String(r.binding) + ") is outside 0.." +
			String(slotLimit(r.kind) - 1));
	}
	for (const u of used) {
		const other = m.resources[u.resource];
		if (other.binding == r.binding && sameSpace(other, r)) {
			return Result.err(owner + ": @binding(" + String(r.binding) + ") is also '" +
				other.name + "', and this program reads both");
		}
	}
	if (target == ShaderTarget.Glsl300es && (r.kind == ResourceKind.StorageBuffer ||
		r.kind == ResourceKind.StorageTexture)) {
		return Result.err(owner + ": GLSL ES 3.0 has no storage resources");
	}
	used.push({ resource: index, stage });
	return Result.ok(null);
}

struct ProgramUses {
	resources: Used[];
	pairs: PairUse[];
}

function programUses(m: ShaderModule, entries: int32[], target: ShaderTarget):
	Result<ProgramUses, string> {
	let resources: Used[] = [];
	let pairs: PairUse[] = [];
	for (const entryIndex of entries) {
		const entry = m.entries[entryIndex];
		const reads = try readsFrom(m, entry.functionIndex);
		for (const index of reads.resources) {
			try useResource(m, resources, index, entry.stage, target);
		}
		const textures = resources.filter((u) => u.stage == entry.stage &&
			m.resources[u.resource].kind == ResourceKind.Texture).length;
		if (textures > MAX_STAGE_TEXTURES) {
			return Result.err(entry.name + " reads " + String(textures) + " textures; a stage takes " +
				String(MAX_STAGE_TEXTURES));
		}
		for (const p of reads.pairs) { pairs.push({ pair: p, stage: entry.stage }); }
		let samplerless: int32[] = [];
		for (const f of reads.functions) {
			stmtExprs(m.functions[f].body, (e) => samplerlessReads(e, samplerless));
		}
		for (const texture of samplerless) {
			if (pairs.some((u) => fetchesThrough(m, u, texture, entry.stage))) { continue; }
			pairs.push({ pair: { texture, sampler: -1 }, stage: entry.stage });
		}
	}
	return Result.ok({ resources, pairs });
}

function slotsOfKind(m: ShaderModule, used: Used[], kind: ResourceKind, target: ShaderTarget):
	BindingSlot[] {
	return used.filter((u) => m.resources[u.resource].kind == kind)
		.map((u) => slotOf(m, u, target));
}

function viewSlots(m: ShaderModule, used: Used[], target: ShaderTarget): BindingSlot[] {
	let slots: BindingSlot[] = [];
	let viewT = [0, 0, 0];
	let viewU = [0, 0, 0];
	let mslTexture = [0, 0, 0];
	let mslBuffer = [MAX_UNIFORM_SLOTS, MAX_UNIFORM_SLOTS, MAX_UNIFORM_SLOTS];
	let glImage = [0, 0, 0];
	// One count for the program, as Dawn's PipelineLayoutGL.cpp numbers a layout's: a stage's
	// binding points are the context's.
	let glBuffer = 0;
	let placed: int32[] = [];
	for (let i = 0; i < m.resources.length; i++) { placed.push(UNPLACED); }
	for (const u of used) {
		const r = m.resources[u.resource];
		if (!isView(r.kind)) { continue; }
		let s = slotOf(m, u, target);
		if (placed[u.resource] != UNPLACED) {
			s.nativeSlot = placed[u.resource];
			slots.push(s);
			continue;
		}
		const stages = used.filter((v) => v.resource == u.resource).map((v) => stageIndex(v.stage));
		const buffer = r.kind == ResourceKind.StorageBuffer;
		const image = r.kind == ResourceKind.StorageTexture;
		const writable = image || buffer && r.access != Access.Read;
		const hlsl = highest(writable ? viewU : viewT, stages);
		const msl = highest(buffer ? mslBuffer : mslTexture, stages);
		const gl = highest(glImage, stages);
		s.nativeSlot = match (target) {
			ShaderTarget.Hlsl5 => hlsl,
			ShaderTarget.Msl => msl,
			ShaderTarget.Glsl430 => buffer ? glBuffer : image ? gl : -1,
			ShaderTarget.Wgsl | ShaderTarget.Glsl300es | ShaderTarget.Spirv => -1,
		};
		for (const st of stages) {
			if (writable) { viewU[st] = hlsl + 1; } else { viewT[st] = hlsl + 1; }
			if (buffer) { mslBuffer[st] = msl + 1; } else { mslTexture[st] = msl + 1; }
			if (image) { glImage[st] = gl + 1; }
		}
		if (buffer) { glBuffer++; }
		placed[u.resource] = s.nativeSlot;
		slots.push(s);
	}
	return slots;
}

function pairSlot(m: ShaderModule, p: PairUse, target: ShaderTarget): BindingSlot {
	const texture = m.resources[p.pair.texture];
	let s: BindingSlot = {
		resource: -1,
		texture: -1,
		stage: p.stage,
		group: 1,
		binding: -1,
		nativeSlot: -1,
		nativeName: "",
		textureBinding: -1,
	};
	if (p.pair.sampler >= 0) {
		s = slotOf(m, { resource: p.pair.sampler, stage: p.stage }, target);
	}
	s.texture = p.pair.texture;
	s.nativeName = texture.name + "_" +
		(p.pair.sampler >= 0 ? m.resources[p.pair.sampler].name : DUMMY_SAMPLER);
	s.textureBinding = texture.binding;
	return s;
}

export function bindingSlots(m: ShaderModule, entries: int32[], target: ShaderTarget):
	Result<BindingSlot[], string> {
	const uses = try programUses(m, entries, target);
	const used = uses.resources;
	const pairs = uses.pairs;
	if (target == ShaderTarget.Glsl300es) { try esUniformBudget(m, used); }
	used.sort((a, b) => m.resources[a.resource].binding - m.resources[b.resource].binding);
	const placed = slotsOfKind(m, used, ResourceKind.UniformBlock, target)
		.concat(viewSlots(m, used, target));
	if (!isGl(target)) {
		return Result.ok(placed.concat(slotsOfKind(m, used, ResourceKind.Sampler, target)));
	}
	pairs.sort((a, b) => {
		const byTexture = m.resources[a.pair.texture].binding - m.resources[b.pair.texture].binding;
		return byTexture != 0 ? byTexture :
			pairSamplerBinding(m, a.pair) - pairSamplerBinding(m, b.pair);
	});
	return Result.ok(placed.concat(pairs.map((p) => pairSlot(m, p, target))));
}
