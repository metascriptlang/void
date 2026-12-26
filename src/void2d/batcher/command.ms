import { SAMPLER_COUNT } from "../commandFields";
import { DrawCommand } from "../displayList";

export function fail(message: string): never {
	console.error(message);
	unreachable;
}

function sourceOf(cmd: DrawCommand): int32 {
	const source: int32 = cmd.sampler;
	if (source < 0 || source >= 2 * SAMPLER_COUNT) {
		fail(`void2d: a command's sampler field is ${source}, outside 0..${2 * SAMPLER_COUNT - 1}`);
	}
	return source;
}

export function samplerOf(cmd: DrawCommand): int32 {
	return sourceOf(cmd) % SAMPLER_COUNT;
}

export function premultipliedSource(cmd: DrawCommand): boolean {
	return sourceOf(cmd) >= SAMPLER_COUNT;
}
