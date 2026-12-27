import { NO_SHADER, SCOPE_DEEP } from "./commandFields";
import { Clip, CommandKind, DrawCommand, NO_EFFECT, Pipeline, RoundClip } from "./displayList";
import { ScissorRect, scissorRectOf, scopeAt } from "./coverage";
import { BlendMode } from "../gpu/state";
import { floatOfBits } from "./floatBits";
import { InstanceMode } from "./instance";
import {
	UI_WORDS, WORD_UI_AFFINE, WORD_UI_BORDERS, WORD_UI_CLIP_RECT, WORD_UI_COLOR_EXTRA,
	WORD_UI_COLOR_FILL, WORD_UI_ORIGIN_SIZE, WORD_UI_PARAMS0, WORD_UI_PARAMS1, WORD_UI_UV_RADII,
} from "./instanceLayout";
import { Color, rgba } from "./types";

// Device pixels a covering edge may fall short by: under half of one of 255 levels of coverage.
export const EDGE_SLACK: float32 = 1.0 / 1024.0;

export struct FrameSize {
	width: int32;
	height: int32;
	dpi: float32;
}

export struct OpeningFill {
	instances: int32;
	color: Color;
}

export function lane(ui: Readonly<Span<uint32>>, at: int32): float32 { return floatOfBits(ui[at]); }

function zeroLanes(ui: Readonly<Span<uint32>>, from: int32, count: int32): boolean {
	for (let k: int32 = from; k < from + count; k++) {
		if (lane(ui, k) != 0.0) { return false; }
	}
	return true;
}

// A run whose boxes show their own colours, inside a clip that is not turned.
export function plainRun(cmd: DrawCommand): boolean {
	const c: Clip = cmd.clip;
	return cmd.kind == CommandKind.Draw && cmd.pipeline == Pipeline.Ui &&
		cmd.blend == BlendMode.Alpha && cmd.effect == NO_EFFECT && cmd.shader == NO_SHADER &&
		cmd.targetScale == 0.0 && c.ux == 0.0 && c.uy == 0.0 && c.vx == 0.0 && c.vy == 0.0;
}

export function rounded(r: RoundClip): boolean {
	return r.topLeft != 0.0 || r.topRight != 0.0 || r.bottomRight != 0.0 || r.bottomLeft != 0.0;
}

// An upright box of one opaque colour, whatever its corners and borders are.
export function opaqueBox(ui: Readonly<Span<uint32>>, at: int32): boolean {
	return lane(ui, at + WORD_UI_PARAMS0) == ((InstanceMode.Box as int32) as float32) &&
		(ui[at + WORD_UI_COLOR_FILL] >> 24) == 0xFF && (ui[at + WORD_UI_COLOR_EXTRA] >> 24) == 0 &&
		zeroLanes(ui, at + WORD_UI_PARAMS0 + 1, 3) && zeroLanes(ui, at + WORD_UI_PARAMS1, 4) &&
		lane(ui, at + WORD_UI_AFFINE + 1) == 0.0 && lane(ui, at + WORD_UI_AFFINE + 2) == 0.0;
}

function covers(origin: float32, extent: float32, dpi: float32, pixels: int32): boolean {
	return origin * dpi <= EDGE_SLACK &&
		(origin + extent) * dpi >= (pixels as float32) - EDGE_SLACK;
}

function clipKeepsFrame(
	ui: Readonly<Span<uint32>>, clip: int32, shiftX: float32, shiftY: float32, size: FrameSize,
): boolean {
	const left: float32 = lane(ui, clip);
	const top: float32 = lane(ui, clip + 1);
	return covers(left + shiftX, lane(ui, clip + 2) - left, size.dpi, size.width) &&
		covers(top + shiftY, lane(ui, clip + 3) - top, size.dpi, size.height);
}

function hidesFrame(
	ui: Readonly<Span<uint32>>, at: int32, shiftX: float32, shiftY: float32, size: FrameSize,
): boolean {
	const affine: int32 = at + WORD_UI_AFFINE;
	const box: int32 = at + WORD_UI_ORIGIN_SIZE;
	return opaqueBox(ui, at) &&
		zeroLanes(ui, at + WORD_UI_UV_RADII, 4) && zeroLanes(ui, at + WORD_UI_BORDERS, 4) &&
		clipKeepsFrame(ui, at + WORD_UI_CLIP_RECT, shiftX, shiftY, size) &&
		covers(lane(ui, box) + shiftX, lane(ui, box + 2) * lane(ui, affine), size.dpi, size.width) &&
		covers(lane(ui, box + 1) + shiftY, lane(ui, box + 3) * lane(ui, affine + 3), size.dpi,
			size.height);
}

function channel(word: uint32, k: int32): float32 {
	return ((word >> ((k * 8) as uint32)) & 0xFF) as float32 / 255.0;
}

// The opaque plain boxes a recorded list opens with that hide the whole framebuffer, and the last
// one's colour: a pass cleared to it needs none of them drawn. Impeller's AsBackgroundColor
// (canvas.cc:2459-2482 @6c7c938f), for opaque colours alone, so no blend is worked out here.
export function openingFill(
	commands: Readonly<Span<DrawCommand>>, commandCount: int32, scopes: Readonly<Span<float32>>,
	scopeCount: int32, ui: Readonly<Span<uint32>>, size: FrameSize, clear: Color,
): OpeningFill {
	let fill: OpeningFill = { instances: 0, color: clear };
	if (commandCount == 0) { return fill; }
	const cmd: DrawCommand = commands[0];
	if (!plainRun(cmd) || rounded(cmd.clip.round)) { return fill; }
	const scope: int32 = scopeAt(cmd, scopeCount, scopes.length > 0);
	if (scope >= 0 && scopes[scope + SCOPE_DEEP] != 0.0) { return fill; }
	const seen: ScissorRect = scissorRectOf(
		cmd, scopes, scope, size.dpi, (size.width as float32) / size.dpi,
		(size.height as float32) / size.dpi,
	);
	if (seen.x0 > 0 || seen.y0 > 0 || seen.x1 < size.width || seen.y1 < size.height) { return fill; }
	const shiftX: float32 = scope >= 0 ? scopes[scope] : 0.0;
	const shiftY: float32 = scope >= 0 ? scopes[scope + 1] : 0.0;
	for (let i: int32 = 0; i < cmd.count; i++) {
		const at: int32 = (cmd.first + i) * UI_WORDS;
		if (!hidesFrame(ui, at, shiftX, shiftY, size)) { break; }
		const word: uint32 = ui[at + WORD_UI_COLOR_FILL];
		fill = {
			instances: i + 1,
			color: rgba(channel(word, 0), channel(word, 1), channel(word, 2), 1.0),
		};
	}
	return fill;
}
