import { GPUBlendComponent, GPUBlendFactor, GPUColor, GPUColorTargetState } from "../types.ms";
import { stopOnMember } from "../dummy/stop";
import { TexelLayout, isNormalised, readTexel, writeTexel } from "./format";

let constant: float32[] = [0.0, 0.0, 0.0, 0.0];

export function setBlendConstant(color: GPUColor): void {
	constant = [color.r as float32, color.g as float32, color.b as float32, color.a as float32];
}

function factorOf(
	factor: GPUBlendFactor,
	source: float32,
	sourceAlpha: float32,
	held: float32,
	heldAlpha: float32,
	constant: float32,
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
		"constant" => constant,
		"one-minus-constant" => 1.0 - constant,
		_ => stopOnMember("blend factor", factor),
	};
}

function mixed(
	part: GPUBlendComponent,
	source: float32,
	sourceAlpha: float32,
	held: float32,
	heldAlpha: float32,
	constant: float32,
): float32 {
	const from: float32 =
		source * factorOf(part.srcFactor ?? "one", source, sourceAlpha, held, heldAlpha, constant);
	const kept: float32 =
		held * factorOf(part.dstFactor ?? "zero", source, sourceAlpha, held, heldAlpha, constant);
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

const held: float32[] = [0.0, 0.0, 0.0, 0.0];
const mixedColor: float32[] = [0.0, 0.0, 0.0, 0.0];

// Writes one shaded colour, four floats at `from`, over the texel at `at`.
export function blendTexel(
	texels: Span<uint8>,
	at: int32,
	layout: TexelLayout,
	target: GPUColorTargetState,
	color: Readonly<Span<float32>>,
	from: int32,
): void {
	const mask = target.writeMask ?? 15;
	if (!target.blendEnabled) {
		writeTexel(texels, at, layout, color[from .. from + 4], mask);
		return;
	}
	readTexel(held, texels, at, layout);
	const holds = isNormalised(layout.texels);
	const alpha: float32 = holds ? clamped(color[from + 3]) : color[from + 3];
	for (let c = 0; c < 4; c++) {
		const source: float32 = holds ? clamped(color[from + c]) : color[from + c];
		const part = c == 3 ? target.blend.alpha : target.blend.color;
		mixedColor[c] = mixed(part, source, alpha, held[c], held[3], constant[c]);
	}
	writeTexel(texels, at, layout, mixedColor, mask);
}
