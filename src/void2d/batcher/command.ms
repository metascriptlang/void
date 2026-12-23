import { doorViewIsColorAttachment } from "../../gpu/doorGpu.ms";
import { CMD_SAMPLER, SAMPLER_COUNT } from "../commandFields";
import { CommandKind, Pipeline } from "../displayList";
import { truncated } from "../coverage";

export const KIND_DRAW: int32 = CommandKind.Draw as int32;
export const PIPELINE_SPRITE: int32 = Pipeline.Sprite as int32;

export function fail(message: string): never {
	console.error(message);
	unreachable;
}

export function field(cmd: Readonly<Span<float32>>, index: int32): int32 {
	return truncated(cmd[index] as float64);
}

function sourceOf(cmd: Readonly<Span<float32>>): int32 {
	const source: int32 = field(cmd, CMD_SAMPLER);
	if (source < 0 || source >= 2 * SAMPLER_COUNT) {
		fail(`void2d: a command's sampler field is ${source}, outside 0..${2 * SAMPLER_COUNT - 1}`);
	}
	return source;
}

export function samplerOf(cmd: Readonly<Span<float32>>): int32 { return sourceOf(cmd) % SAMPLER_COUNT; }

export function premultipliedSource(cmd: Readonly<Span<float32>>): boolean {
	return sourceOf(cmd) >= SAMPLER_COUNT;
}

export function sampledTarget(view: uint32): boolean { return doorViewIsColorAttachment(view) != 0; }
