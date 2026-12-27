import { dx12BarrierFlush, dx12BarrierTransition } from "./d3d12.h";
import { stop } from "../types.ms";

@include("d3d12.h");
export extern const STATE_COMMON: uint32 from "D3D12_RESOURCE_STATE_COMMON";
export extern const STATE_PRESENT: uint32 from "D3D12_RESOURCE_STATE_PRESENT";
export extern const STATE_VERTEX_AND_CONSTANT_BUFFER: uint32
	from "D3D12_RESOURCE_STATE_VERTEX_AND_CONSTANT_BUFFER";
export extern const STATE_INDEX_BUFFER: uint32 from "D3D12_RESOURCE_STATE_INDEX_BUFFER";
export extern const STATE_RENDER_TARGET: uint32 from "D3D12_RESOURCE_STATE_RENDER_TARGET";
export extern const STATE_UNORDERED_ACCESS: uint32 from "D3D12_RESOURCE_STATE_UNORDERED_ACCESS";
export extern const STATE_DEPTH_WRITE: uint32 from "D3D12_RESOURCE_STATE_DEPTH_WRITE";
export extern const STATE_INDIRECT_ARGUMENT: uint32 from "D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT";
export extern const STATE_COPY_DEST: uint32 from "D3D12_RESOURCE_STATE_COPY_DEST";
export extern const STATE_COPY_SOURCE: uint32 from "D3D12_RESOURCE_STATE_COPY_SOURCE";
export extern const STATE_GENERIC_READ: uint32 from "D3D12_RESOURCE_STATE_GENERIC_READ";
export extern const STATE_RESOLVE_DEST: uint32 from "D3D12_RESOURCE_STATE_RESOLVE_DEST";
export extern const STATE_RESOLVE_SOURCE: uint32 from "D3D12_RESOURCE_STATE_RESOLVE_SOURCE";
extern const STATE_ALL_SHADER_RESOURCE: uint32 from "D3D12_RESOURCE_STATE_ALL_SHADER_RESOURCE";
const TEXTURE_PROMOTABLE_READS: uint32 = STATE_COPY_SOURCE | STATE_ALL_SHADER_RESOURCE;
extern const ALL_SUBRESOURCES: uint32 from "D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES";
const DX12_OK: int32 = 0;

export enum Tracking {
	Buffer,
	Texture,
}

struct SubState {
	state: uint32;
	target: uint32;
	decays: boolean;
}

export struct SubresourceRange {
	baseMip: int32;
	mips: int32;
	baseLayer: int32;
	layers: int32;
}

struct Tracked {
	native: uint64;
	tracking: Tracking;
	whole: SubState;
	subs: Vec<SubState>;
	mips: int32;
	layers: int32;
	planes: int32;
	// The last dispatch that bound it for unordered access.
	uavTurn: int64;
}

export struct StateTracker {
	resources: Vec<Tracked>;
	free: Vec<int32>;
	queued: Vec<int32>;
	uav: boolean;
	// The next dispatch's number, and the last one a UAV barrier made everything after it wait for.
	turn: int64;
	settledTurn: int64;
}

function untracked(): Tracked {
	return {
		native: 0,
		tracking: Tracking.Buffer,
		whole: { state: STATE_COMMON, target: STATE_COMMON, decays: false },
		subs: [],
		mips: 1,
		layers: 1,
		planes: 1,
		uavTurn: 0,
	};
}

export function newTracker(): StateTracker {
	return { resources: [], free: [], queued: [], uav: false, turn: 1, settledTurn: 0 };
}

function place(ref t: StateTracker, tracked: Tracked): int32 {
	if (t.free.length > 0) {
		const index = t.free[t.free.length - 1];
		t.free.pop();
		t.resources[index] = tracked;
		return index;
	}
	t.resources.push(tracked);
	return t.resources.length as int32 - 1;
}

export function track(
	ref t: StateTracker,
	native: uint64,
	state: uint32,
	tracking: Tracking,
): int32 {
	let tracked = untracked();
	tracked.native = native;
	tracked.tracking = tracking;
	tracked.whole = { state: state, target: state, decays: tracking == Tracking.Buffer };
	return place(t, tracked);
}

export function trackTexture(
	ref t: StateTracker,
	native: uint64,
	mips: int32,
	layers: int32,
	planes: int32,
): int32 {
	let tracked = untracked();
	tracked.native = native;
	tracked.tracking = Tracking.Texture;
	tracked.mips = mips;
	tracked.layers = layers;
	tracked.planes = planes;
	return place(t, tracked);
}

export function untrack(ref t: StateTracker, index: int32): void {
	if (pending(t.resources[index])) { dequeue(t, index); }
	t.resources[index] = untracked();
	t.free.push(index);
}

function pending(tracked: Tracked): boolean {
	if (tracked.subs.length == 0) { return tracked.whole.state != tracked.whole.target; }
	for (const sub of tracked.subs) {
		if (sub.state != sub.target) { return true; }
	}
	return false;
}

function dequeue(ref t: StateTracker, index: int32): void {
	for (let i: int32 = 0; i < t.queued.length; i++) {
		if (t.queued[i] == index) {
			t.queued.splice(i, 1);
			return;
		}
	}
	stop(`the transition of tracked resource ${index} is not queued`);
}

function requeue(ref t: StateTracker, index: int32, was: boolean): void {
	const now = pending(t.resources[index]);
	if (now && !was) { t.queued.push(index); }
	if (was && !now) { dequeue(t, index); }
}

function moved(sub: SubState, tracking: Tracking, to: uint32): SubState {
	if (sub.target == to) { return sub; }
	if (sub.state == to) { return { state: to, target: to, decays: sub.decays }; }
	if (sub.state == STATE_COMMON && sub.target == STATE_COMMON && promotes(tracking, to)) {
		return {
			state: to,
			target: to,
			decays: tracking == Tracking.Buffer || to != STATE_COPY_DEST,
		};
	}
	return { state: sub.state, target: to, decays: sub.decays };
}

function promotes(tracking: Tracking, to: uint32): boolean {
	return match (tracking) {
		Tracking.Buffer => true,
		Tracking.Texture => to == STATE_COPY_DEST || (to & ~TEXTURE_PROMOTABLE_READS) == 0,
	};
}

function sameSub(a: SubState, b: SubState): boolean {
	return a.state == b.state && a.target == b.target && a.decays == b.decays;
}

function split(ref tracked: Tracked): void {
	if (tracked.subs.length > 0) { return; }
	const count = tracked.mips * tracked.layers * tracked.planes;
	const whole = tracked.whole;
	for (let i: int32 = 0; i < count; i++) { tracked.subs.push(whole); }
}

function recompress(ref tracked: Tracked): void {
	if (tracked.subs.length == 0) { return; }
	for (const sub of tracked.subs) {
		if (!sameSub(sub, tracked.subs[0])) { return; }
	}
	tracked.whole = tracked.subs[0];
	tracked.subs.length = 0;
}

// Two dispatches with one resource in unordered access need a UAV barrier between them (Dawn
// BufferD3D12.cpp:389-397 @da6952f30); any other pair runs side by side.
function useUnordered(ref t: StateTracker, index: int32): void {
	const last = t.resources[index].uavTurn;
	if (last > t.settledTurn && last < t.turn) { t.uav = true; }
	t.resources[index].uavTurn = t.turn;
}

export function transition(ref t: StateTracker, index: int32, to: uint32): void {
	if ((to & STATE_UNORDERED_ACCESS) != 0) { useUnordered(t, index); }
	const was = pending(t.resources[index]);
	moveWhole(t.resources[index], to);
	requeue(t, index, was);
}

function moveWhole(ref tracked: Tracked, to: uint32): void {
	if (tracked.subs.length == 0) {
		tracked.whole = moved(tracked.whole, tracked.tracking, to);
		return;
	}
	for (let i: int32 = 0; i < tracked.subs.length; i++) {
		tracked.subs[i] = moved(tracked.subs[i], tracked.tracking, to);
	}
	recompress(tracked);
}

export function transitionRange(
	ref t: StateTracker,
	index: int32,
	to: uint32,
	range: SubresourceRange,
): void {
	if (coversWhole(range, t.resources[index])) {
		transition(t, index, to);
		return;
	}
	if ((to & STATE_UNORDERED_ACCESS) != 0) { useUnordered(t, index); }
	const was = pending(t.resources[index]);
	moveRange(t.resources[index], to, range);
	requeue(t, index, was);
}

function coversWhole(range: SubresourceRange, tracked: Tracked): boolean {
	return range.baseMip == 0 && range.mips == tracked.mips &&
		range.baseLayer == 0 && range.layers == tracked.layers;
}

function moveRange(ref tracked: Tracked, to: uint32, range: SubresourceRange): void {
	const mips = tracked.mips;
	const layers = tracked.layers;
	split(tracked);
	for (let plane: int32 = 0; plane < tracked.planes; plane++) {
		for (let layer = range.baseLayer; layer < range.baseLayer + range.layers; layer++) {
			for (let mip = range.baseMip; mip < range.baseMip + range.mips; mip++) {
				const sub = mip + layer * mips + plane * mips * layers;
				tracked.subs[sub] = moved(tracked.subs[sub], tracked.tracking, to);
			}
		}
	}
}

export function settledAt(t: StateTracker, index: int32, state: uint32): boolean {
	const whole = t.resources[index].whole;
	return t.resources[index].subs.length == 0 && whole.state == state && whole.target == state;
}

export function countDispatch(ref t: StateTracker): void { t.turn += 1; }

function settled(sub: SubState, tracking: Tracking): SubState {
	return {
		state: sub.target,
		target: sub.target,
		decays: tracking == Tracking.Texture ? false : sub.decays,
	};
}

function flushResource(ref tracked: Tracked): int32 {
	recompress(tracked);
	if (tracked.subs.length == 0) {
		const whole = tracked.whole;
		const code = dx12BarrierTransition(
			tracked.native,
			ALL_SUBRESOURCES,
			whole.state,
			whole.target,
		);
		if (code == DX12_OK) { tracked.whole = settled(whole, tracked.tracking); }
		return code;
	}
	for (let i: int32 = 0; i < tracked.subs.length; i++) {
		const sub = tracked.subs[i];
		if (sub.state == sub.target) { continue; }
		const code = dx12BarrierTransition(tracked.native, i as uint32, sub.state, sub.target);
		if (code != DX12_OK) { return code; }
		tracked.subs[i] = settled(sub, tracked.tracking);
	}
	recompress(tracked);
	return DX12_OK;
}

export function flushTransitions(ref t: StateTracker, list: uint64): int32 {
	for (const index of t.queued) {
		const code = flushResource(t.resources[index]);
		if (code != DX12_OK) {
			t.queued.length = 0;
			t.uav = false;
			return code;
		}
	}
	t.queued.length = 0;
	const uav = t.uav;
	t.uav = false;
	if (uav) { t.settledTurn = t.turn - 1; }
	return dx12BarrierFlush(list, uav ? 1 : 0);
}

function decayed(sub: SubState, tracking: Tracking): SubState {
	if (!sub.decays) { return sub; }
	return { state: STATE_COMMON, target: STATE_COMMON, decays: tracking == Tracking.Buffer };
}

export function decay(ref t: StateTracker): void {
	for (let i: int32 = 0; i < t.resources.length; i++) { decayResource(t.resources[i]); }
}

function decayResource(ref tracked: Tracked): void {
	if (tracked.subs.length == 0) {
		tracked.whole = decayed(tracked.whole, tracked.tracking);
		return;
	}
	for (let i: int32 = 0; i < tracked.subs.length; i++) {
		tracked.subs[i] = decayed(tracked.subs[i], tracked.tracking);
	}
	recompress(tracked);
}
