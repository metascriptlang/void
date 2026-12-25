import { Scene2D } from "../node";
import {
	DrawContext2D, currentContext, copyUiInstances, currentSpliceSource, pushGlyphInstance,
	recolourUiInstance, uiInstanceCount, writesLimited, skipUiInstances, refuseWrites,
	uiWritesSpilled, reserveUiInstances, roomForUiInstances,
} from "../displayList";
import {
	useGlyphRun, originXOffset, originYOffset, uiInstancingAvailable, imageQuadUV, setSampler,
	glyphPageView, currentRenderScale,
} from "../draw";
import { InstanceMode, SDF_GLYPH_FLAG, RAW_COVERAGE_FLAG } from "../instance";
import {
	NO_LABEL_TEXT, placeLabel, glyphPageHandle, glyphPageKind, markGlyphPageDrawn, LabelText,
	PlacedGlyph, PlacedLine, LineEmitKey, NO_LINE_EMIT_KEY, NOT_EMITTED, TextRegime,
	translationOnly, CURSOR_WIDTH, NO_CURSOR, cursorShown,
} from "../labelText";
import { LineBox, NO_RUN } from "../textLayout";
import { GlyphPage, NO_GLYPH_PAGE, PageKind } from "../glyphAtlas";
import { Color, Transform2D, Smooth, vec2, rgba, trs2d } from "../types";
import { BlendMode } from "../../gpu/state";
import { axisAligned, snapStroke } from "../snap";
import { faded } from "./colours";
import { segmentBox, emitRunBox, emitDecorations, emitHighlights } from "./marks";
import { stop } from "../stop";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

export const deviceGrid: Transform2D = trs2d(0.0, 0.0, 0.0, 1.0, 1.0);

function tinted(this c: Color, by: Color): Color {
	return rgba(c.r * by.r, c.g * by.g, c.b * by.b, c.a * by.a);
}

export struct GlyphSpace {
	world: Transform2D;
	affine: Transform2D;
	exact: boolean;
	instanced: boolean;
	originX: float32;
	originY: float32;
	scale: float32;
	shiftX: float32;
	shiftY: float32;
}

function glyphFlag(kind: PageKind): float32 {
	if (kind == PageKind.Sdf) { return SDF_GLYPH_FLAG; }
	return kind == PageKind.Mask ? RAW_COVERAGE_FLAG : 0.0;
}

export function emitGlyph(
	space: GlyphSpace,
	blend: BlendMode,
	view: ImageViewId,
	p: PlacedGlyph,
	kind: PageKind,
	fill: Color,
): void {
	let x: float32 = 0.0;
	let y: float32 = 0.0;
	let w: float32 = p.w;
	let h: float32 = p.h;
	if (space.exact) {
		x = (space.originX + p.x) / space.scale;
		y = (space.originY + p.y) / space.scale;
		w = p.w / space.scale;
		h = p.h / space.scale;
	} else {
		x = space.world.a * p.x + space.world.c * p.y + space.world.tx;
		y = space.world.b * p.x + space.world.d * p.y + space.world.ty;
	}
	const affine: Transform2D = space.affine;
	const colour: boolean = kind == PageKind.Rgba;
	if (space.instanced && colour) {
		pushGlyphInstance(
			InstanceMode.Image, 0.0, 1.0, affine, x, y, w, h, p.u0, p.v0, p.u1, p.v1, fill,
			space.shiftX, space.shiftY,
		);
	} else if (space.instanced) {
		pushGlyphInstance(
			InstanceMode.Glyph, glyphFlag(kind), 0.0,
			affine, x, y, w, h, p.u0, p.v0, p.u1, p.v1, fill, space.shiftX, space.shiftY,
		);
	} else {
		const rx: float32 = affine.a * w;
		const ry: float32 = affine.b * w;
		const dx: float32 = affine.c * h;
		const dy: float32 = affine.d * h;
		imageQuadUV(view, colour, p.u0, p.v0, p.u1, p.v1,
			vec2(x, y),
			vec2(x + rx, y + ry),
			vec2(x + rx + dx, y + ry + dy),
			vec2(x + dx, y + dy),
			fill, blend);
	}
}

when (voidTextOutline) {
	function emitOutline(space: GlyphSpace, blend: BlendMode, text: LabelText, na: float32): void {
		if ((text.placedOutline.length as int32) == 0) { return; }
		const ink: Color = text.outlineColor.faded(na);
		let viewPage: GlyphPage = NO_GLYPH_PAGE;
		let kind: PageKind = PageKind.Coverage;
		let view: ImageViewId = NO_VIEW;
		for (const p of text.placedOutline) {
			if (p.w <= 0.0 || p.h <= 0.0) { continue; }
			if (p.page != viewPage) {
				kind = glyphPageKind(p.page);
				view = glyphPageView(glyphPageHandle(p.page));
				viewPage = p.page;
				markGlyphPageDrawn(p.page);
				if (space.instanced) { useGlyphRun(view, blend); }
			}
			emitGlyph(space, blend, view, p, kind, ink);
		}
	}
} else {
	function emitOutline(space: GlyphSpace, blend: BlendMode, text: LabelText, na: float32): void {
	}
}

// A space is placed and draws nothing.
function inkedGlyphs(this text: LabelText): int32 {
	let count: int32 = 0;
	for (const p of text.placed) { if (p.w > 0.0 && p.h > 0.0) { count = count + 1; } }
	return count;
}

function forgetOverwrittenLines(text: LabelText, from: int32): void {
	const written: int32 = uiInstanceCount();
	for (let li: int32 = from; li < (text.placedLines.length as int32); li++) {
		if (text.placedLines[li].emitAt != NOT_EMITTED && text.placedLines[li].emitAt < written) {
			text.placedLines[li].emitAt = NOT_EMITTED;
		}
	}
}

function sameRunColours(text: LabelText): boolean {
	if (text.runs.length != text.emitRunColours.length) { return false; }
	for (let k: int32 = 0; k < (text.runs.length as int32); k++) {
		if (text.runs[k].color != text.emitRunColours[k]) { return false; }
	}
	return true;
}

function recolourLine(
	text: LabelText, line: PlacedLine, first: int32, col: Color, styled: boolean,
): void {
	let written: int32 = 0;
	for (let k: int32 = line.first; k < line.first + line.count; k++) {
		const p: PlacedGlyph = text.placed[k];
		if (p.w <= 0.0 || p.h <= 0.0) { continue; }
		const run: Color = styled && p.run != NO_RUN ? text.runs[p.run].color.tinted(col) : col;
		recolourUiInstance(first + written, run);
		written++;
	}
	if (written != line.emitCount) {
		stop(`a recoloured line holds ${written} glyph records, not ${line.emitCount}`);
	}
}

// Ghostty's caret (GHOSTTY.md:90): an instance of its own, so a blink rewrites no glyph.
function emitCaret(blend: BlendMode, text: LabelText, world: Transform2D, na: float32): void {
	if (text.cursorIndex == NO_CURSOR || (text.layout.lines.length as int32) == 0) { return; }
	const line: LineBox = text.layout.lineBoxAt(text.cursorIndex, text.cursorAffinity);
	const x: float32 = text.cursorX;
	const scale: float32 = currentRenderScale();
	let box: [float32, float32, float32, float32] = [x, line.top, CURSOR_WIDTH, line.height];
	if (axisAligned(world.a, world.b, world.c, world.d)) {
		const a: float32 = world.a * scale;
		const snapped = segmentBox(x, x + CURSOR_WIDTH, line.top, line.height, false, world, scale);
		box = [snapped[0], snapped[1], snapStroke(CURSOR_WIDTH * a) / a, snapped[3]];
	}
	emitRunBox(blend, world, box, text.cursorColor.faded(cursorShown(text) ? na : 0.0));
}

export function emitLabel(s: Scene2D, i: int32, world: Transform2D, col: Color, na: float32): void {
	const payload: int32 = s.payloads[i];
	if (payload == NO_LABEL_TEXT) { return; }
	const blend: BlendMode = s.paints[i].blend;
	const scale: float32 = currentRenderScale();
	const fold: float32 = s.view.viewFold;
	const designWorld: Transform2D = {
		a: world.a / fold, b: world.b / fold, c: world.c / fold, d: world.d / fold,
		tx: world.tx / fold, ty: world.ty / fold,
	};
	const text = placeLabel(payload, designWorld, scale * fold);
	if (text.placementRetryable) { s.retry.push(i); }
	const editing: boolean = (text.runs.length as int32) > 0 || text.highlighted() ||
		text.cursorIndex != NO_CURSOR;
	const instanced: boolean = uiInstancingAvailable() || editing;
	const styled: boolean = (text.runs.length as int32) > 0;
	if (styled) { emitDecorations(blend, text, world, na, true); }
	if (text.highlighted()) { emitHighlights(blend, text, world, na); }
	const originX: float32 = Math.floor(world.tx * scale) as float32;
	const originY: float32 = Math.floor(world.ty * scale) as float32;
	const exact: boolean = text.regime == TextRegime.PixelExact;
	const space: GlyphSpace = {
		world: world,
		affine: exact ? deviceGrid : world,
		exact: exact,
		instanced: instanced,
		originX: originX,
		originY: originY,
		scale: scale,
		shiftX: originXOffset(),
		shiftY: originYOffset(),
	};
	if (text.regime == TextRegime.Sdf) { setSampler(Smooth.On, false); }
	emitOutline(space, blend, text, na);
	const passes: int32 = text.colourGlyphs > 0 ? 2 : 1;
	const scaled: boolean = !translationOnly(world);
	const lineEmits: boolean = instanced && passes == 1 && (s.lanes.length as int32) == 0;
	const key: LineEmitKey = {
		world: world, col: col, scale: scale, shiftX: space.shiftX, shiftY: space.shiftY,
		context: currentContext().id,
		serial: currentContext().resetSerial,
		clip: currentContext().clip,
	};
	const keyed: boolean = lineEmits && writesLimited() && text.emitKey == key;
	const sameColours: boolean = sameRunColours(text);
	const recolours: boolean = keyed && !sameColours;
	const source: DrawContext2D | null = currentSpliceSource();
	let copies: boolean = false;
	if (lineEmits && source !== null && sameColours) {
		const sourceKey: LineEmitKey = {
			world: world, col: col, scale: scale, shiftX: space.shiftX, shiftY: space.shiftY,
			context: key.context, serial: (source as DrawContext2D).resetSerial, clip: key.clip,
		};
		copies = text.emitKey == sourceKey;
	}
	const lineCount: int32 = text.placedLines.length as int32;
	const placedEnd: int32 = lineCount > 0
		? text.placedLines[lineCount - 1].first + text.placedLines[lineCount - 1].count
		: 0;
	if (placedEnd != (text.placed.length as int32)) {
		stop(`a label's lines hold ${placedEnd} of its ${text.placed.length} glyphs`);
	}
	if (instanced && !writesLimited() && !roomForUiInstances(text.placed.length as int32)) {
		reserveUiInstances(text.inkedGlyphs());
	}
	for (let pass: int32 = 0; pass < passes; pass++) {
		if (pass == 1 && scaled) { setSampler(Smooth.On, false); }
		let seenPage: GlyphPage = NO_GLYPH_PAGE;
		let kind: PageKind = PageKind.Coverage;
		let viewPage: GlyphPage = NO_GLYPH_PAGE;
		let view: ImageViewId = NO_VIEW;
		for (let li: int32 = 0; li < lineCount; li++) {
			const line: PlacedLine = text.placedLines[li];
			const kept: boolean = line.emitAt != NOT_EMITTED &&
				(line.emitCount == 0 || line.emitPage != NO_GLYPH_PAGE);
			const skipped: boolean = kept && keyed && line.emitAt == uiInstanceCount();
			if (kept && keyed && !skipped) {
				forgetOverwrittenLines(text, li);
				refuseWrites();
				return;
			}
			if (skipped || (kept && copies)) {
				if (line.emitCount > 0 && line.emitPage != viewPage) {
					kind = glyphPageKind(line.emitPage);
					seenPage = line.emitPage;
					view = glyphPageView(glyphPageHandle(line.emitPage));
					viewPage = line.emitPage;
					markGlyphPageDrawn(line.emitPage);
					useGlyphRun(view, blend);
				}
				if (skipped) {
					const first: int32 = uiInstanceCount();
					skipUiInstances(line.emitCount);
					if (recolours) { recolourLine(text, line, first, col, styled); }
				} else {
					const at: int32 = uiInstanceCount();
					copyUiInstances(source as DrawContext2D, line.emitAt, line.emitCount);
					text.placedLines[li].emitAt = at;
				}
				continue;
			}
			const at: int32 = uiInstanceCount();
			let linePage: GlyphPage = NO_GLYPH_PAGE;
			let mixed: boolean = false;
			for (let k: int32 = line.first; k < line.first + line.count; k++) {
				const p: PlacedGlyph = text.placed[k];
				if (p.w <= 0.0 || p.h <= 0.0) { continue; }
				if (p.page != seenPage) {
					kind = glyphPageKind(p.page);
					seenPage = p.page;
				}
				if (passes == 2 && (kind == PageKind.Rgba) != (pass == 1)) { continue; }
				if (p.page != viewPage) {
					view = glyphPageView(glyphPageHandle(p.page));
					viewPage = p.page;
					markGlyphPageDrawn(p.page);
					if (space.instanced) { useGlyphRun(view, blend); }
				}
				if (linePage == NO_GLYPH_PAGE) { linePage = p.page; }
				if (p.page != linePage) { mixed = true; }
				const run: Color =
					styled && p.run != NO_RUN ? text.runs[p.run].color.tinted(col) : col;
				const fill: Color = kind == PageKind.Rgba ? rgba(1.0, 1.0, 1.0, run.a) : run;
				emitGlyph(space, blend, view, p, kind, fill);
			}
			text.placedLines[li].emitAt = lineEmits && !uiWritesSpilled() ? at : NOT_EMITTED;
			text.placedLines[li].emitCount = uiInstanceCount() - at;
			text.placedLines[li].emitPage = mixed ? NO_GLYPH_PAGE : linePage;
		}
	}
	text.emitKey = lineEmits ? key : NO_LINE_EMIT_KEY;
	text.linesEmitted = lineEmits;
	if (lineEmits && !sameColours) {
		text.emitRunColours.length = 0;
		for (const r of text.runs) { text.emitRunColours.push(r.color); }
	}
	if (styled) { emitDecorations(blend, text, world, na, false); }
	if (instanced) { emitCaret(blend, text, world, na); }
}
