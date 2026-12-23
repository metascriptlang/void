// Sub-emitters of the GPU target: a parent's step records its particles' births, collisions and
// deaths (gpuExecutor.ms), and each link of the effect turns those of its kind into children the
// child system bears in the same step, as Unity's GPU events do (Shaders/VFXGPUEvent.hlsl and
// VFXInit.template:92 @09e812d), with T0's draws (effect.ms emitChild, system.ms emitBirth and
// spawnFromEvent). A child carries what it inherits, so its system reads nothing of its parent.

import { CompiledCurves } from "./compiled";
import { CompiledMinMaxCurve, mix, unitDraw } from "./curve";
import { SubEmitter, SubEmitterProperty, SubEmitterType } from "./asset";
import { BIRTH_CARRY } from "./columns";
import { DRAW_BURST_COUNT, DRAW_SUB_EMITTER } from "./simBlocks";
import {
	COUNT_BIRTHS, COUNT_EVENTS, EVENT_ARGS_OFFSET, EVENT_BIRTH, EVENT_BORN, EVENT_COLLISION, EVENT_DEATH, GpuSimState,
	SimInput, aliveArgs, birthSeedsBuffer, birthsBuffer, cell, columnsBuffer, countersBuffer, eventsBuffer,
} from "./gpuExecutor";
import { LINK_BURSTS, LinkParams, StepBindings } from "./stepBindings";
import { asked } from "./moduleValues";
import { ASK_CONSTANTS, ASK_HEADER, SimTables, V_RATE, rateTables } from "./simTables";
import { shaderCompute } from "../shader/program";
import { Vec4f, atomicAdd, atomicLoad, floor, length, vec2i, vec2u, vec3f, vec4f } from "../shader/std";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass, computeDispatchIndirect,
	computePipelineFor, endComputePass,
} from "../gpu/doorCompute.ms";

function word(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

export function simEmitCs(input: SimInput, b: StepBindings): void {
	const e = input.id.x;
	const events = atomicLoad(b.counters[COUNT_EVENTS].v);
	if (e >= events) { return; }
	const at = e * 7;
	const from = b.events[at].v;
	const to = b.events[at + 1].v;
	const moved = b.events[at + 2].v;
	const ofBirth: boolean = b.link.shape.z == EVENT_BIRTH;
	const waited: boolean = ofBirth ? moved.w <= EVENT_BORN : moved.w == b.link.shape.z;
	if (!waited) { return; }
	const color = b.events[at + 3].v;
	const size = b.events[at + 4].v;
	const rotation = b.events[at + 5].v;
	const seed = word(rotation.w) + word(b.events[at + 6].v.w) * 65536;
	let rate: float32 = 0.0;
	if (ofBirth) {
		const rates = b.tables.rows[ASK_CONSTANTS];
		let perSecond: float32 = rates.x;
		let perUnit: float32 = rates.y;
		const asks = b.tables.rows[ASK_HEADER];
		for (let i = asks.x as int32; i < (asks.y as int32); i++) {
			const q = b.tables.rows[i];
			const value = asked(b, q, seed, seed, vec3f(to.w, 0.0, 0.0));
			if (q.y == 0.0) { perSecond = value; } else { perUnit = value; }
		}
		const carried = cell(BIRTH_CARRY + (b.link.shape.w as int32), word(b.link.shape.x), word(size.w));
		const carry: float32 = b.columns[carried].v + perSecond * from.w + perUnit * length(to.xyz - from.xyz);
		rate = floor(carry);
		b.columns[carried].v = carry - rate;
	}
	const inherit = b.link.inherit;
	for (let pass = 0; pass < 2; pass++) {
		const burst: boolean = pass == 0;
		const runs: boolean = burst ? !ofBirth || moved.w == EVENT_BORN : rate > 0.0;
		let asks: uint32 = 0xFFFFFFFF;
		if (!burst) { asks = word(rate); }
		const key = mix(mix(mix(seed, word(b.link.entry.y)), word(b.link.entry.z)), asks);
		if (runs && unitDraw(key, DRAW_SUB_EMITTER) < b.link.entry.x) {
			let children: float32 = rate;
			if (burst) {
				children = 0.0;
				for (let i = 0; i < (b.link.entry.w as int32); i++) {
					const range = b.link.bursts[i];
					const r = unitDraw(mix(key, vec2u(vec2i(i, 0)).x), DRAW_BURST_COUNT);
					children = children + floor(range.x + (range.y - range.x) * r + 0.5);
				}
			}
			for (let k = 0; k < (children as int32); k++) {
				const n = atomicAdd(b.childCounters[COUNT_BIRTHS].v, 1);
				if (n >= word(b.link.shape.y)) { break; }
				// A rate's children spread along the parent's path over the step, oldest first.
				const along: float32 = burst ? 1.0 : ((k + 1) as float32) / children;
				let place = from.xyz + (to.xyz - from.xyz) * along;
				if (burst && moved.w == EVENT_BORN) { place = from.xyz; }
				b.births[n * 5].v = vec4f(place.x, place.y, place.z, burst ? from.w : from.w * (1.0 - along));
				b.births[n * 5 + 1].v = inherit.x == 1.0 ? color : vec4f(1.0, 1.0, 1.0, 1.0);
				let factor = vec4f(1.0, 1.0, 1.0, inherit.w == 1.0 ? 1.0 - to.w : 1.0);
				if (inherit.y == 1.0) { factor = vec4f(size.x, size.y, size.z, factor.w); }
				b.births[n * 5 + 2].v = factor;
				let turn = vec4f(0.0, 0.0, 0.0, k as float32);
				if (inherit.z == 1.0) { turn = vec4f(rotation.x, rotation.y, rotation.z, turn.w); }
				b.births[n * 5 + 3].v = turn;
				b.births[n * 5 + 4].v = vec4f(moved.x, moved.y, moved.z, children);
				b.birthSeeds[n].v = mix(key, vec2u(vec2i(k, 0)).x);
			}
		}
	}
}

shaderCompute(simEmitProgram, simEmitCs, [64, 1, 1]);

// A sub-emitter as its kernel reads it; built once per effect, `entry`'s z set each step.
export struct GpuLink {
	params: LinkParams;
	rates: SimTables;
}

function flag(on: boolean): float32 { return on ? 1.0 : 0.0; }

// Why the GPU target cannot run a sub-emitter, or "".
export function gpuLinkGap(entry: SubEmitter, bursts: int32): string {
	if (entry.subEmitterType == SubEmitterType.Manual) { return "a Manual sub-emitter, which the app triggers for a particle it reads"; }
	if (entry.subEmitterType == SubEmitterType.Trigger) { return "a Trigger sub-emitter"; }
	if (bursts > LINK_BURSTS) { return `a sub-emitter of ${bursts} bursts, past the GPU's ${LINK_BURSTS}`; }
	return "";
}

// Link `number` of the effect, whose child's curves are `child`; `birth` is its place among the
// parent's Birth links, or -1.
export function gpuLink(
	entry: SubEmitter, number: int32, birth: int32, parentStride: int32, childCapacity: int32, child: CompiledCurves,
): Result<GpuLink, string> {
	const kind: float32 = match (entry.subEmitterType) {
		SubEmitterType.Birth => EVENT_BIRTH,
		SubEmitterType.Collision => EVENT_COLLISION,
		SubEmitterType.Death => EVENT_DEATH,
		SubEmitterType.Trigger => -1.0,
		SubEmitterType.Manual => -1.0,
	};
	let bursts: Vec4f[LINK_BURSTS] = [];
	const count: int32 = child.burstCounts.length as int32;
	for (let i = 0; i < count && i < LINK_BURSTS; i++) {
		const c: Borrow<CompiledMinMaxCurve> = child.burstCounts[i];
		bursts[i] = vec4f(c.evaluate(0.0, 0.0), c.evaluate(0.0, 1.0), 0.0, 0.0);
	}
	const has = (p: SubEmitterProperty): float32 => flag(entry.properties.has(p));
	return Result.ok({
		params: {
			shape: vec4f(parentStride as float32, childCapacity as float32, kind, (birth < 0 ? 0 : birth) as float32),
			entry: vec4f(entry.emitProbability, number as float32, 0.0, count as float32),
			inherit: vec4f(
				has(SubEmitterProperty.InheritColor), has(SubEmitterProperty.InheritSize), has(SubEmitterProperty.InheritRotation),
				has(SubEmitterProperty.InheritLifetime),
			),
			bursts,
		},
		rates: try rateTables(child.rateOverTime, child.rateOverDistance),
	});
}

// Asks `child` for the children the events of `parent`'s last step give it, before the child steps.
export function emitGpu(parent: GpuSimState, child: GpuSimState, link: GpuLink, stepIndex: uint32): void {
	let params = link.params;
	params.entry.z = (stepIndex % 16777216) as float32;
	beginComputePass();
	applyComputePipeline(computePipelineFor(simEmitProgram) as uint32);
	applyComputeResources([
		parent.columnsBuffer(), 0, 0, parent.countersBuffer(), 0, 0, 0, parent.eventsBuffer(), child.birthsBuffer(),
		child.birthSeedsBuffer(), child.countersBuffer(),
	][0..11], [], [], []);
	applyComputeUniformsOf(2, [link.rates][0..1]);
	applyComputeUniformsOf(3, [params][0..1]);
	computeDispatchIndirect(parent.aliveArgs(), EVENT_ARGS_OFFSET);
	endComputePass();
}
