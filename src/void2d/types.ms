// Void 2D value types — small POD structs (value semantics), MetaScript-side only.
// At the C/FFI boundary the draw wrappers unpack these into flat floats.

import { sinf, cosf } from "../math/mat4";
import { Mat4, identity } from "../math/math3d";
import { KEPT_WHOLE, Texture } from "../gpu/texture";
import { RenderTarget } from "../gpu/target";
import { Color, rgba } from "./color";
import { ImageViewId, NO_VIEW } from "../gpu/handles";
export { Color, rgba } from "./color";

export struct Vec2 {
	x: float32;
	y: float32;
}

export function vec2(x: float32, y: float32): Vec2 {
	return { x: x, y: y };
}

// h2d.Drawable.smooth is `Null<Bool>`: null means "whatever the scene says". There is no
// nullable boolean here, so the third state is named instead of encoded, which also makes
// `node.smooth = Smooth.Inherit` read as the thing it is.
export enum Smooth { Inherit, Off, On }

export enum ScaleMode { Resize, Stretch, LetterBox, Fixed, Zoom, AutoZoom }

export enum FilterKind { None, Blur, Glow, DropShadow, Outline, Mask, Shader, ColorMatrix }

// One step of a node's filter chain. `radius` is how far the effect reaches in logical pixels:
// the blur radius, or the width of an outline. `resolutionScale` is the fraction of the node's
// device pixel size the step renders at, so 0.5 costs a quarter of the pixels. `samples` is the
// number of taps around an outline ring and is 0 for every other kind. A Mask step names the node
// whose subtree is the mask by `mask` (row) and `maskGeneration`, and keeps the filtered pixels
// where that subtree has alpha: all of it with `smoothAlpha`, otherwise any alpha above zero.
export struct Filter {
	kind: FilterKind;
	radius: float32;
	color: Color;
	gain: float32;
	offsetX: float32;
	offsetY: float32;
	resolutionScale: float32;
	samples: int32;
	mask: int32;
	maskGeneration: int32;
	smoothAlpha: boolean;
	shader: int32;
	shaderBlock: Vec<float32>;
	matrix: Mat4;
	shaderViews: Vec<ImageViewId>;
	shaderSamplers: Vec<int32>;
	shaderInput: int32;
	shaderSource: int32;
	reach: float32;
}

// The steps a node applies in order, each reading the previous step's target. Empty is no filter.
export struct FilterChain {
	steps: Vec<Filter>;
}

export function noFilter(): Filter {
	return { kind: FilterKind.None, radius: 0.0, color: rgba(1.0, 1.0, 1.0, 1.0), gain: 1.0,
		offsetX: 0.0, offsetY: 0.0, resolutionScale: 1.0, samples: 0,
		mask: -1, maskGeneration: 0, smoothAlpha: false, shader: 0, shaderBlock: [],
		matrix: identity(), shaderViews: [], shaderSamplers: [], shaderInput: -1,
		shaderSource: -1, reach: 0.0 };
}

export function noFilters(): FilterChain {
	return { steps: [] };
}

export function blurFilter(radius: float32): Filter {
	return { ...noFilter(), kind: FilterKind.Blur, radius: radius };
}

export function glowFilter(color: Color, radius: float32, gain: float32): Filter {
	return { ...noFilter(), kind: FilterKind.Glow, radius: radius, color: color, gain: gain };
}

export function dropShadowFilter(
	color: Color,
	radius: float32,
	offsetX: float32,
	offsetY: float32,
): Filter {
	return { ...noFilter(), kind: FilterKind.DropShadow, radius: radius, color: color,
		offsetX: offsetX, offsetY: offsetY };
}

// A ring of `max(quality * 100, 1)` taps `size` away, in `color`; `color.a` is the outline's
// opacity.
export function outlineFilter(color: Color, size: float32, quality: float32): Filter {
	const taps: int32 = (quality * 100.0) as int32;
	return { ...noFilter(), kind: FilterKind.Outline, radius: size, color: color,
		samples: taps < 1 ? 1 : taps };
}

// h2d.filter.Mask (`h2d/filter/Mask.hx:54`): the filtered pixels are kept where the mask subtree's
// alpha is, `smoothAlpha` false being Heaps' default (`k.a > 0` becomes 1).
export function maskFilter(mask: int32, maskGeneration: int32, smoothAlpha: boolean): Filter {
	return { ...noFilter(), kind: FilterKind.Mask, mask: mask, maskGeneration: maskGeneration,
		smoothAlpha: smoothAlpha };
}

// h2d.filter.ColorMatrix (`h2d/filter/ColorMatrix.hx`): the subtree's composite through `m` then
// `add`, the node colour pipeline's matrix and add, applied to unpremultiplied colour.
export function colorMatrixFilter(m: Mat4, add: Color = rgba(0.0, 0.0, 0.0, 0.0)): Filter {
	return { ...noFilter(), kind: FilterKind.ColorMatrix, matrix: m, color: add };
}

export function isIdentityStep(this f: Readonly<Filter>): boolean {
	return f.kind === FilterKind.ColorMatrix && f.matrix == identity()
		&& f.color.r == 0.0 && f.color.g == 0.0 && f.color.b == 0.0 && f.color.a == 0.0;
}

export function withResolutionScale(this f: Filter, scale: float32): Filter {
	return { ...f, resolutionScale: scale };
}

// h2d.filter.Filter.boundsExtend: how far past the box, in logical units, the step may draw.
export function withReach(this f: Filter, reach: float32): Filter {
	return { ...f, reach: reach };
}

export struct TextureSource {
	texture: Texture | null;
	target: RenderTarget | null;
	madeView: ImageViewId;
}

export const WHITE_SOURCE: TextureSource = { texture: null, target: null, madeView: NO_VIEW };

export function view(this source: TextureSource): ImageViewId {
	const target: RenderTarget | null = source.target;
	if (target !== null) { return target.asTexture(); }
	const texture: Texture | null = source.texture;
	if (texture !== null) { return texture.asView(); }
	return NO_VIEW;
}

export const STALE_VIEW: ImageViewId = 0xFFFFFFFF as ImageViewId;

export function currentView(this source: TextureSource): ImageViewId {
	const target: RenderTarget | null = source.target;
	if (target !== null) { return target.asTexture(); }
	const texture: Texture | null = source.texture;
	if (texture === null) { return NO_VIEW; }
	texture.seen = KEPT_WHOLE;
	const view: ImageViewId = texture.currentView();
	return view != NO_VIEW ? view : STALE_VIEW;
}

export function sameAs(this source: TextureSource, other: TextureSource): boolean {
	return source.texture === other.texture && source.target === other.target &&
		source.madeView == other.madeView;
}

// h2d.Tile — a texture region (source + UV rect + draw size). texW/texH = backing texture
// pixel size, so `.sub` can turn a pixel sub-rect into UVs.
export struct Tile {
	source: TextureSource;
	u0: float32;
	v0: float32;
	u1: float32;
	v1: float32;
	w: float32;
	h: float32;
	dx: float32;
	dy: float32;
	texW: float32;
	texH: float32;
	alphaPremultiplied: boolean;
}

function sourceTile(
	texture: Texture | null, target: RenderTarget | null, madeView: ImageViewId, w: float32,
	h: float32,
	premultiplied: boolean,
): Tile {
	return {
		source: { texture: texture, target: target, madeView: madeView },
		u0: 0.0, v0: 0.0, u1: 1.0, v1: 1.0,
		w: w, h: h, dx: 0.0, dy: 0.0, texW: w, texH: h, alphaPremultiplied: premultiplied,
	};
}

export function tile(texture: Texture, w: float32, h: float32): Tile {
	return sourceTile(texture, null, texture.view, w, h, false);
}

export function targetTile(target: RenderTarget, w: float32, h: float32): Tile {
	return sourceTile(null, target, target.texture, w, h, false);
}

export function premultipliedTargetTile(target: RenderTarget, w: float32, h: float32): Tile {
	return sourceTile(null, target, target.texture, w, h, true);
}

export function whiteTile(w: float32, h: float32): Tile {
	return sourceTile(null, null, NO_VIEW, w, h, false);
}

export function premultiplied(this t: Tile): Tile {
	return { ...t, alphaPremultiplied: true };
}

// h2d.Tile.sub — a sub-region (pixel coords on the same texture) → new Tile with UVs.
export function sub(this t: Tile, x: float32, y: float32, w: float32, h: float32): Tile {
	return {
		source: t.source,
		u0: x / t.texW, v0: y / t.texH,
		u1: (x + w) / t.texW, v1: (y + h) / t.texH,
		w: w, h: h, dx: 0.0, dy: 0.0, texW: t.texW, texH: t.texH,
		alphaPremultiplied: t.alphaPremultiplied,
	};
}
export function center(this t: Tile): Tile {
	let result = t;
	result.dx = -result.w * 0.5;
	result.dy = -result.h * 0.5;
	return result;
}

export function setCenterRatio(ref t: Tile, px: float32, py: float32): void {
	t.dx = -px * t.w;
	t.dy = -py * t.h;
}

// h2d.Tile.flipX / flipY — mirror UVs and the visual offset.
export function flipX(this t: Tile): Tile {
	return {
		source: t.source, u0: t.u1, v0: t.v0, u1: t.u0, v1: t.v1,
		w: t.w, h: t.h, dx: -t.dx - t.w, dy: t.dy, texW: t.texW, texH: t.texH,
		alphaPremultiplied: t.alphaPremultiplied,
	};
}
export function flipY(this t: Tile): Tile {
	return {
		source: t.source, u0: t.u0, v0: t.v1, u1: t.u1, v1: t.v0,
		w: t.w, h: t.h, dx: t.dx, dy: -t.dy - t.h, texW: t.texW, texH: t.texH,
		alphaPremultiplied: t.alphaPremultiplied,
	};
}

// 2D affine transform [a c tx ; b d ty] — point (x,y) → (a·x + c·y + tx, b·x + d·y + ty).
export struct Transform2D {
	a: float32;
	b: float32;
	c: float32;
	d: float32;
	tx: float32;
	ty: float32;
}

export function identity2d(): Transform2D {
	return { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };
}

export function inverse2d(m: Transform2D): Transform2D {
	const det: float32 = m.a * m.d - m.b * m.c;
	if (det == 0.0) { return identity2d(); }
	const invDet: float32 = 1.0 / det;
	const ia: float32 = m.d * invDet;
	const ib: float32 = -m.b * invDet;
	const ic: float32 = -m.c * invDet;
	const id: float32 = m.a * invDet;
	return { a: ia, b: ib, c: ic, d: id, tx: -(ia * m.tx + ic * m.ty), ty: -(ib * m.tx + id * m.ty) };
}

// compose: parent ∘ local (apply n first, then m). `world = parent * local`
export function `*`(this m: Transform2D, n: Transform2D): Transform2D {
	return {
		a: m.a * n.a + m.c * n.b,
		b: m.b * n.a + m.d * n.b,
		c: m.a * n.c + m.c * n.d,
		d: m.b * n.c + m.d * n.d,
		tx: m.a * n.tx + m.c * n.ty + m.tx,
		ty: m.b * n.tx + m.d * n.ty + m.ty,
	};
}

// apply: transform a point. `corner = vec2(x, y) * world`  (point on the left → no clash with
// compose)
export function `*`(this p: Vec2, m: Transform2D): Vec2 {
	return vec2(m.a * p.x + m.c * p.y + m.tx, m.b * p.x + m.d * p.y + m.ty);
}

// translate(x,y) ∘ rotate(rot) ∘ scale(sx,sy)
export function trs2d(x: float32, y: float32, rot: float32, sx: float32, sy: float32): Transform2D {
	const co: float32 = cosf(rot);
	const si: float32 = sinf(rot);
	return { a: co * sx, b: si * sx, c: -si * sy, d: co * sy, tx: x, ty: y };
}

// h2d.Camera — a view transform over the whole scene. (x,y) is the world point shown at
// the viewport anchor (anchorX/Y as 0..1 of framebuffer); zoom + rotation around it.
// Defaults (x=y=0, zoom=1, anchor=0) → identity, so a scene with no camera move is unchanged.
export struct Camera {
	x: float32;
	y: float32;
	zoom: float32;
	rotation: float32;
	anchorX: float32;
	anchorY: float32;
}

export function camera(): Camera {
	return { x: 0.0, y: 0.0, zoom: 1.0, rotation: 0.0, anchorX: 0.0, anchorY: 0.0 };
}

// world → screen: translate(anchor px) ∘ rotate ∘ zoom ∘ translate(-x,-y)
export function viewMatrix(this c: Camera, fbW: float32, fbH: float32): Transform2D {
	return trs2d(c.anchorX * fbW, c.anchorY * fbH, c.rotation, c.zoom, c.zoom) *
		trs2d(-c.x, -c.y, 0.0, 1.0, 1.0);
}

export struct Bounds2D {
	xMin: float32;
	yMin: float32;
	xMax: float32;
	yMax: float32;
}

export function emptyBounds(): Bounds2D {
	return { xMin: 1e30, yMin: 1e30, xMax: -1e30, yMax: -1e30 };
}
