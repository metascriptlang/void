import { applyUniforms, uniformStamp, ProgramKey, Preset } from "../gpu3d";
import { UNIFORM_SLOTS } from "../../gpu/door";
import { UniformBlock, TypedBlock, NO_UNIFORMS } from "../material";
import {
	UniformError,
	reserveRange,
	releaseRange,
	writeRange,
	uniformWrites,
	reserveBlock as reserveTypedBlock,
	writeBlock as writeTypedBlock,
} from "../uniformPool";
import { DrawContext, stopOnClosedContext } from "./context";

export function reserveUniforms(
	context: DrawContext,
	slot: int32,
	length: int32,
): Result<UniformBlock, UniformError> {
	if (context.closed) { stopOnClosedContext("reserveUniforms"); }
	return reserveRange(context.uniforms, slot, length);
}

// Once released, `block` is refused wherever it is written, and its range goes to the next
// reserve of the same length. A material's range goes with the material, never before it
// (UniformError.Owned).
export function releaseUniforms(
	context: DrawContext,
	block: UniformBlock,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("releaseUniforms"); }
	return releaseRange(context.uniforms, block);
}

export function writeUniforms(
	context: DrawContext,
	block: UniformBlock,
	values: Readonly<Span<float32>>,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("writeUniforms"); }
	return writeRange(context.uniforms, block, values);
}

export function reserveBlock<T>(
	context: DrawContext,
	slot: int32,
): Result<TypedBlock<T>, UniformError> {
	if (context.closed) { stopOnClosedContext("reserveBlock"); }
	return reserveTypedBlock<T>(context.uniforms, slot);
}

export function releaseBlock<T>(
	context: DrawContext,
	handle: TypedBlock<T>,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("releaseBlock"); }
	return releaseRange(context.uniforms, handle.block);
}

export function writeBlock<T>(
	context: DrawContext,
	handle: TypedBlock<T>,
	value: T,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("writeBlock"); }
	return writeTypedBlock<T>(context.uniforms, handle, value);
}

function applyRange(this context: DrawContext, block: UniformBlock, declared: int32): void {
	applyUniforms(block.slot, context.uniforms.values[block.offset..block.offset + declared]);
}

// What the last apply to a slot was, as the door numbered it and as the pool stood: the block,
// the floats of it applied, and the pool's write count. The record is the module's, like the
// door's bound state: any context's apply replaces it.
export struct SlotApply { block: UniformBlock; declared: int32; stamp: int32; writes: int64; }

export function stillBound(
	this last: SlotApply,
	block: UniformBlock,
	declared: int32,
	stamp: int32,
	writes: int64,
): boolean {
	return stamp != 0 && stamp == last.stamp && last.block == block && last.declared == declared &&
		last.writes == writes;
}

let slotApplies: Vec<SlotApply> = [];

// A block's first `declared` floats are applied once for as long as the door keeps the pipeline:
// while the slot's stamp is the one its apply got, the block and its length are the same and no
// pool write came since, they are still bound. A pass-wide global applies all of its block, a
// material's block the head its program reads.
export function applyOnce(this context: DrawContext, block: UniformBlock, declared: int32): void {
	while ((slotApplies.length as int32) < UNIFORM_SLOTS) {
		slotApplies.push({ block: NO_UNIFORMS, declared: 0, stamp: 0, writes: 0 });
	}
	const slot: int32 = block.slot;
	if (slot < 0 || slot >= UNIFORM_SLOTS) {
		context.applyRange(block, declared);
		return;
	}
	const stamp: int32 = uniformStamp(slot);
	const last: SlotApply = slotApplies[slot];
	if (last.stillBound(block, declared, stamp, uniformWrites())) { return; }
	context.applyRange(block, declared);
	slotApplies[slot] = {
		block: block, declared: declared, stamp: uniformStamp(slot), writes: uniformWrites(),
	};
}

// The first `declared` floats of a block: a program that reads less than its material's block
// takes the head, since gpu3d.ms puts the features a caster drops last (emissiveBase).
// Only a shadow program may read less than its material's block; a colour pass reads all of it.
export function applyBlockHead(
	this context: DrawContext,
	block: UniformBlock,
	program: ProgramKey,
	declared: int32,
): void {
	if (block.length < declared) { stopOnShortBlock(program, block, declared); }
	if (program.preset != Preset.Shadow && block.length != declared) {
		stopOnLongBlock(program, block, declared);
	}
	context.applyOnce(block, declared);
}

function stopOnShortBlock(program: ProgramKey, block: UniformBlock, declared: int32): void {
	console.log(`void3d: ${program.describe()} reads ${declared} floats of slot ${block.slot} ` +
		`and its material's block holds ${block.length}`);
	unreachable;
}

function stopOnLongBlock(program: ProgramKey, block: UniformBlock, declared: int32): void {
	console.log(`void3d: ${program.describe()} reads ${declared} floats of slot ${block.slot}, ` +
		`so a block of ${block.length} is not its own; only a shadow caster takes a head`);
	unreachable;
}
