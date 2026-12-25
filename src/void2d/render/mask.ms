import { pictureTile, pictureBox } from "../picture";
import { MaskBox } from "../pictureMask";
import { Picture } from "../pictureData";
import { Scene2D } from "../node";
import { NO_SHADER } from "../displayList";
import {
	useGlyphRun, originXOffset, originYOffset, uiInstancingAvailable, projecting, setSampler,
	glyphPageView, currentRenderScale,
} from "../draw";
import { glyphPageHandle, markGlyphPageDrawn, PlacedGlyph, glyphAtlas, uvRect } from "../labelText";
import { NO_RUN } from "../textLayout";
import { GlyphTile, PageKind, tile } from "../glyphAtlas";
import { PlacedIcon, placeIcon } from "../icon";
import { Color, Transform2D, Smooth } from "../types";
import { BlendMode } from "../../gpu/state";
import { faded } from "./colours";
import { deviceGrid, GlyphSpace, emitGlyph } from "./label";
import { ImageViewId } from "../../gpu/handles";

export function emitIcon(s: Scene2D, i: int32, world: Transform2D, col: Color): void {
	const scale: float32 = currentRenderScale();
	const placed: PlacedIcon = placeIcon(
		s.payloads[i], s.contents[i].w, s.contents[i].h, world, scale, s.views.length == 0,
	);
	if (placed.refused || placed.settling) { s.retry.push(i); }
	if (!placed.drawn) { return; }
	emitMask(s.paints[i].blend, world, placed.exact, placed.glyph, PageKind.Coverage, col);
}

// Draws the picture from its mask tile, its origin on the nearest device pixel as an icon's is.
export function emitPictureMask(s: Scene2D, i: int32, world: Transform2D, na: float32): boolean {
	const blend: BlendMode = s.paints[i].blend;
	const plain: boolean = blend == BlendMode.Alpha && uiInstancingAvailable() &&
		s.shaderOf(i) == NO_SHADER && !projecting();
	const index: int32 = pictureTile(s, i, world, plain);
	const p: Picture | null = s.meshes[s.payloads[i]].picture;
	if (index < 0 || p == null || p.tint == null) { return false; }
	const tile: GlyphTile = glyphAtlas.tile(index);
	const [u0, v0, u1, v1] = tile.uvRect();
	const box: MaskBox = pictureBox(s, i);
	const scale: float32 = currentRenderScale();
	const left: float32 = Math.floor(world.tx * scale + 0.5) as float32 + (box.x as float32);
	const top: float32 = Math.floor(world.ty * scale + 0.5) as float32 + (box.y as float32);
	const glyph: PlacedGlyph = {
		tile: index, page: tile.page, x: left - (Math.floor(world.tx * scale) as float32),
		y: top - (Math.floor(world.ty * scale) as float32),
		w: box.w as float32, h: box.h as float32, u0: u0, v0: v0, u1: u1, v1: v1, run: NO_RUN,
	};
	emitMask(blend, world, true, glyph, PageKind.Mask, p.tint.faded(na));
	return true;
}

function emitMask(
	blend: BlendMode, world: Transform2D, exact: boolean, glyph: PlacedGlyph, kind: PageKind,
	col: Color,
): void {
	const scale: float32 = currentRenderScale();
	const space: GlyphSpace = {
		world: world,
		affine: exact ? deviceGrid : world,
		exact: exact,
		instanced: uiInstancingAvailable(),
		originX: Math.floor(world.tx * scale) as float32,
		originY: Math.floor(world.ty * scale) as float32,
		scale: scale,
		shiftX: originXOffset(),
		shiftY: originYOffset(),
	};
	setSampler(Smooth.On, false);
	markGlyphPageDrawn(glyph.page);
	const view: ImageViewId = glyphPageView(glyphPageHandle(glyph.page));
	if (space.instanced) { useGlyphRun(view, blend); }
	emitGlyph(space, blend, view, glyph, kind, col);
	setSampler(Smooth.Inherit, false);
}
