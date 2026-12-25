import { Scene2D, DrawKind, Content2D, NO_FRAME } from "../node";
import {
	DrawContext2D, currentContext, targetDepth, PaintState, paintStateOf,
} from "../displayList";
import {
	fillQuad, drawSpriteAffine, spriteInstancingAvailable, drawUiInstance, uiInstancingAvailable,
	imageQuad, setEffect, setSampler, setShader, clipIntersectsQuad, currentRenderScale, inScope,
} from "../draw";
import { InstanceMode, uiInstance } from "../instance";
import {
	Vec2, Color, Tile, Transform2D, Bounds2D, vec2, rgba, emptyBounds, STALE_VIEW,
} from "../types";
import { BlendMode } from "../../gpu/state";
import { resolutionScale, targetRect } from "../filterPlan";
import { shaderBlockFloats, shaderTextureCount } from "../programs.ms";
import { NO_BOX_STYLE, boxStyles, paintsAlone } from "../boxStyle";
import { NO_IMAGE_STYLE, imageStyles, fitImage } from "../imageStyle";
import { fmin4, fmax4 } from "./corners";
import { emitTiles } from "./tiles";
import { animFrame, localBounds, boxRenderBounds } from "./extents";
import { renderScaleGrid } from "./scaleGrid";
import { rowUnseen } from "./unseen";
import { sharedGlyphView, emitBox } from "./box";
import { SELECTION_RADIUS } from "./marks";
import { emitLabel } from "./label";
import { emitIcon } from "./mask";
import { emitGraphics } from "./graphics";
import { ImageViewId } from "../../gpu/handles";

function emitStyledImage(
	s: Scene2D,
	i: int32,
	t: Tile,
	world: Transform2D,
	col: Color,
	sizeX: float32,
	sizeY: float32,
	lbMin: Vec2,
): boolean {
	const styleIndex: int32 = s.imageStyleOf(i);
	if (styleIndex == NO_IMAGE_STYLE) { return false; }
	const style = imageStyles[styleIndex];
	const fitted = fitImage(t, sizeX, sizeY, style.fit);
	if (fitted.w <= 0.0 || fitted.h <= 0.0) { return true; }
	const origin = vec2(lbMin.x + fitted.x, lbMin.y + fitted.y) * world;
	drawUiInstance(t.source.view(), s.paints[i].blend, {
		...uiInstance(InstanceMode.Image, world, origin.x, origin.y, fitted.w, fitted.h, col),
		uvRadii: [fitted.u0, fitted.v0, fitted.u1, fitted.v1],
		borders: [
			style.radii.topLeft, style.radii.topRight,
			style.radii.bottomRight, style.radii.bottomLeft,
		],
		params: [t.u0, t.v0, t.u1],
		params1: [style.grayscale ? 1.0 : 0.0, t.alphaPremultiplied ? 1.0 : 0.0, t.v1, 0.0],
	});
	return true;
}

function emitPlainImage(
	s: Scene2D, i: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
	instanced: boolean, tl: Vec2, sizeX: float32, sizeY: float32,
): boolean {
	if (!instanced || s.imageStyleOf(i) != NO_IMAGE_STYLE) { return false; }
	const view: ImageViewId = t.source.currentView();
	if (view == STALE_VIEW) { return false; }
	drawSpriteAffine(
		view, t.alphaPremultiplied, blend, world, tl.x, tl.y, sizeX, sizeY,
		t.u0, t.v0, t.u1, t.v1, col);
	return true;
}

function emitImage(
	s: Scene2D, i: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
	instanced: boolean, tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2,
	sizeX: float32, sizeY: float32, lbMin: Vec2,
): void {
	if (emitStyledImage(s, i, t, world, col, sizeX, sizeY, lbMin)) { return; }
	if (instanced) {
		drawSpriteAffine(
			t.source.view(), t.alphaPremultiplied, blend, world, tl.x, tl.y, sizeX, sizeY,
			t.u0, t.v0, t.u1, t.v1, col);
	} else {
		imageQuad(t, tl, tr, br, bl, col, blend);
	}
}

function emitNode(
	s: Scene2D, i: int32, world: Transform2D, na: float32, col: Color,
	tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2, sizeX: float32, sizeY: float32, lbMin: Vec2,
	boxBounds: Bounds2D,
): void {
	const blend: BlendMode = s.paints[i].blend;
	const payload: int32 = s.payloads[i];
	// A shape of operations sets an effect for each; one here would part it from an equal gradient
	// before it.
	const ownEffects: boolean = s.kinds[i] === DrawKind.Graphics &&
		s.meshes[payload].picture == null && (s.meshes[payload].records.length as int32) > 0;
	if (!ownEffects) { setEffect(s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey); }
	const shader: int32 = s.shaderOf(i);
	const blockAt: int32 = s.shaderBlockAt(i);
	const block = s.shaderBlocks[blockAt..blockAt + shaderBlockFloats(shader)];
	if (shaderTextureCount(shader) == 0) {
		setShader(shader, block);
	} else {
		setShader(shader, block, s.shaderTexturesAt(i));
	}
	setSampler(s.paints[i].smooth, s.paints[i].tileWrap);
	// P2: a flat quad becomes one instance instead of six transformed vertices, whenever the
	// program can express it. `tl` is the origin because it is what the node's local
	// (xMin,yMin) maps to, and the shader rebuilds the other three corners from the same
	// affine - so a rotated quad is the same pixels by construction and not by a second code
	// path.
	//
	// A Rect goes to the UNIFIED UI pipeline and a Sprite or an Anim to the flat sprite one,
	// and that is the line guardrail 8 draws: a box is a UI primitive whose edges are covered
	// analytically, a sheet quad is a sprite that never runs SDF maths. benchSprites is the
	// scene that measures the second half of that sentence.
	const instanced: boolean = spriteInstancingAvailable();
	match (s.kinds[i]) {
		DrawKind.Rect => {
			if (uiInstancingAvailable() || payload != NO_BOX_STYLE) {
				emitBox(s, i, world, na, col, blend, boxBounds);
			} else {
				fillQuad(tl, tr, br, bl, col, blend);
			}
		},
		DrawKind.Sprite => {
			if (!emitPlainImage(s, i, s.contents[i].tile, world, col, blend, instanced,
				tl, sizeX, sizeY)) {
				emitImage(s, i, s.contents[i].tile, world, col, blend, instanced,
					tl, tr, br, bl, sizeX, sizeY, lbMin);
			}
		},
		DrawKind.Anim => {
			const frame: int32 = animFrame(s, i);
			if (frame != NO_FRAME && !emitPlainImage(s, i, s.anims[payload].frames[frame], world,
				col, blend, instanced, tl, sizeX, sizeY)) {
				emitImage(s, i, s.anims[payload].frames[frame], world, col, blend, instanced,
					tl, tr, br, bl, sizeX, sizeY, lbMin);
			}
		},
		DrawKind.Underline => {
			drawUiInstance(sharedGlyphView(), blend, {
				...uiInstance(InstanceMode.Underline, world, tl.x, tl.y, sizeX, sizeY, col),
				borders: [s.contents[i].borderL, s.contents[i].borderT, 0.0, s.contents[i].borderL],
			});
		},
		DrawKind.Selection => {
			const band: Content2D = s.contents[i];
			drawUiInstance(sharedGlyphView(), blend, {
				...uiInstance(InstanceMode.Selection, world, tl.x, tl.y, sizeX, sizeY, col),
				borders: [band.w * 0.5, band.h * 0.5, SELECTION_RADIUS, 0.0],
				params1: [band.borderL, band.borderT, band.borderR, band.borderB],
			});
		},
		DrawKind.Label => {
			emitLabel(s, i, world, col, na);
		},
		DrawKind.Icon => {
			emitIcon(s, i, world, col);
		},
		DrawKind.Graphics => {
			emitGraphics(s, i, world, na, blend);
		},
		DrawKind.ScaleGrid => {
			renderScaleGrid(s, i, world, col);
		},
		DrawKind.TileGroup => {
			emitTiles(s, i, world, col, blend, instanced);
		},
		DrawKind.Group | DrawKind.Mask => {},
	}
}

export function drawOwn(s: Scene2D, i: int32, na: float32, vw: float32, vh: float32): void {
	if (rowUnseen(s, i, na)) {
		s.culls[i] = emptyBounds();
		return;
	}
	const world = s.worlds[i];
	const color: Color = s.paints[i].color;
	const col = rgba(color.r, color.g, color.b, color.a * na);
	const lb = localBounds(s, i, false);
	const tl = vec2(lb.xMin, lb.yMin) * world;
	const tr = vec2(lb.xMax, lb.yMin) * world;
	const br = vec2(lb.xMax, lb.yMax) * world;
	const bl = vec2(lb.xMin, lb.yMax) * world;
	const vb = boxRenderBounds(s, i, world, lb);
	const reshaped: boolean = vb != lb;
	const vtl = reshaped ? vec2(vb.xMin, vb.yMin) * world : tl;
	const vtr = reshaped ? vec2(vb.xMax, vb.yMin) * world : tr;
	const vbr = reshaped ? vec2(vb.xMax, vb.yMax) * world : br;
	const vbl = reshaped ? vec2(vb.xMin, vb.yMax) * world : bl;
	const reach: Bounds2D = {
		xMin: fmin4(vtl.x, vtr.x, vbr.x, vbl.x), yMin: fmin4(vtl.y, vtr.y, vbr.y, vbl.y),
		xMax: fmax4(vtl.x, vtr.x, vbr.x, vbl.x), yMax: fmax4(vtl.y, vtr.y, vbr.y, vbl.y),
	};
	const scoped: boolean = inScope();
	const clipped: boolean = clipIntersectsQuad(vtl, vtr, vbr, vbl);
	const unpainted: boolean = s.kinds[i] === DrawKind.Rect
		&& s.paints[i].color.a <= 0.0
		&& (s.payloads[i] == NO_BOX_STYLE
			|| (rowUnseen(s, i, 0.0) && !boxStyles[s.payloads[i]].paintsAlone()));
	const blank: boolean = s.kinds[i] === DrawKind.Group || s.kinds[i] === DrawKind.Mask
		|| unpainted;
	s.culls[i] = scoped || !clipped || blank ? emptyBounds() : reach;
	const onscreen: boolean = (scoped || seenInPass(s, reach, vw, vh)) && clipped;
	if (onscreen && !blank) {
		emitNode(
			s, i, world, na, col, tl, tr, br, bl,
			lb.xMax - lb.xMin, lb.yMax - lb.yMin, vec2(lb.xMin, lb.yMin), vb,
		);
	}
}

// Inside a target the pass is the target's rect, which for a node with a 3D transform or in a
// scroll scope is its whole plane, not the window: cc culls a render surface's layers against the
// surface's content rect.
export function seenInPass(s: Scene2D, b: Bounds2D, vw: float32, vh: float32): boolean {
	if (targetDepth() > 0) {
		const ctx: DrawContext2D = currentContext();
		return b.xMax >= ctx.originX && b.xMin <= ctx.originX + ctx.fbW
			&& b.yMax >= ctx.originY && b.yMin <= ctx.originY + ctx.fbH;
	}
	return seenAt(b, s.view.viewShift, vw, vh);
}

function seenAt(b: Bounds2D, shift: Vec2, vw: float32, vh: float32): boolean {
	return b.xMax >= 0.0 - shift.x && b.xMin <= vw - shift.x
		&& b.yMax >= 0.0 - shift.y && b.yMin <= vh - shift.y;
}

export function panOrder(s: Scene2D, vw: float32, vh: float32): void {
	const was: Vec2 = s.view.culledShift;
	const now: Vec2 = s.view.viewShift;
	const dpi: float32 = currentRenderScale();
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		const i: int32 = s.order[p];
		const reach: Bounds2D = s.culls[i];
		if (reach.xMin > reach.xMax) { continue; }
		const state: PaintState = paintStateOf(i);
		if (state == PaintState.InTarget) {
			if (s.filters[i].steps.length > 0 && !s.projected(i) &&
				targetRect(reach, was, vw, vh, dpi * s.filters[i].resolutionScale(), false) !=
					targetRect(reach, now, vw, vh, dpi * s.filters[i].resolutionScale(), false)) {
				s.scanNeeded = true;
			}
		} else if (state == PaintState.InLanes) {
			if (seenAt(reach, was, vw, vh) != seenAt(reach, now, vw, vh)) { s.scanNeeded = true; }
		} else if (state == PaintState.Painted && s.queued[i] != s.patchSerial
			&& seenAt(reach, was, vw, vh) != seenAt(reach, now, vw, vh)) {
			s.queued[i] = s.patchSerial;
			s.repaint.push(i);
		}
	}
}
