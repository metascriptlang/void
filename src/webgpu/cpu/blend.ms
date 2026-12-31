import { GPUBlendComponent, GPUBlendFactor, GPUColorTargetState } from "../types.ms";
import { stopOnMember } from "../dummy/stop";

function factorOf(
	factor: GPUBlendFactor,
	source: float32,
	sourceAlpha: float32,
	held: float32,
	heldAlpha: float32,
): float32 {
	return match (factor) {
		"zero" => 0.0,
		"one" => 1.0,
		"src" => source,
		"one-minus-src" => 1.0 - source,
		"src-alpha" => sourceAlpha,
		"one-minus-src-alpha" => 1.0 - sourceAlpha,
		"dst" => held,
		"one-minus-dst" => 1.0 - held,
		"dst-alpha" => heldAlpha,
		"one-minus-dst-alpha" => 1.0 - heldAlpha,
		_ => stopOnMember("blend factor", factor),
	};
}

function mixed(
	part: GPUBlendComponent,
	source: float32,
	sourceAlpha: float32,
	held: float32,
	heldAlpha: float32,
): float32 {
	const from: float32 =
		source * factorOf(part.srcFactor ?? "one", source, sourceAlpha, held, heldAlpha);
	const kept: float32 =
		held * factorOf(part.dstFactor ?? "zero", source, sourceAlpha, held, heldAlpha);
	const operation = part.operation ?? "add";
	return match (operation) {
		"add" => from + kept,
		"subtract" => from - kept,
		"reverse-subtract" => kept - from,
		"min" => source < held ? source : held,
		"max" => source > held ? source : held,
		_ => stopOnMember("blend operation", operation),
	};
}

// A normalised target takes 0 to 1, and a GPU clamps to it before it blends.
function clamped(value: float32): float32 {
	return value > 0.0 ? value < 1.0 ? value : 1.0 : 0.0;
}

function unorm(value: float32): uint8 {
	const scaled: float32 = value * 255.0 + 0.5;
	if (!(scaled > 0.0)) {
		return 0;
	}
	return scaled >= 255.0 ? 255 : scaled as uint8;
}

function isOver(part: GPUBlendComponent): boolean {
	return (
		(part.operation ?? "add") == "add" &&
		(part.srcFactor ?? "one") == "one" &&
		(part.dstFactor ?? "zero") == "one-minus-src-alpha"
	);
}

// Whether a target lays premultiplied colours over what it holds, as nearly every 2D draw does.
export function isPlainOver(target: GPUColorTargetState): boolean {
	return (
		target.blendEnabled &&
		(target.writeMask ?? 15) == 15 &&
		isOver(target.blend.color) &&
		isOver(target.blend.alpha)
	);
}

// Writes one shaded colour over the four bytes at `at`.
export function blendTexel(
	texels: Span<uint8>,
	at: int32,
	blueFirst: boolean,
	target: GPUColorTargetState,
	color: Readonly<Span<float32>>,
): void {
	const mask = target.writeMask ?? 15;
	const alpha = clamped(color[3]);
	const heldAlpha: float32 = (texels[at + 3] as float32) / 255.0;
	for (let c = 0; c < 4; c++) {
		if ((mask & (1 << c)) == 0) {
			continue;
		}
		const place = at + (blueFirst && c < 3 ? 2 - c : c);
		texels[place] = unorm(
			!target.blendEnabled
				? color[c]
				: mixed(
						c == 3 ? target.blend.alpha : target.blend.color,
						clamped(color[c]),
						alpha,
						(texels[place] as float32) / 255.0,
						heldAlpha,
					),
		);
	}
}
