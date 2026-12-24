// Void 2D Graphics — h2d.Graphics-style vector drawing as a retained local-space mesh.
// Each vertex is x/y, u/v and rgba and is stored once; an operation list preserves fill order while
// selecting texture, gradient or pattern state for contiguous ranges of the triangles' indices.
// fillPolygon fills any outline under a fill rule (lyon sweep); strokePoly uses miter joins with a
// bevel-style clamp at sharp angles (correct for any alpha — no overlapping geometry).

export {
	GraphicsOpKind, GRAPHICS_OP_FLOATS, GFX_OP_KIND, GFX_OP_INDEX_OFFSET, GFX_OP_INDEX_COUNT,
	GFX_OP_SPACE, GFX_OP_DITHER, GFX_OP_MIDDLE, GFX_OP_COLOR0, GFX_OP_COLOR1, GFX_OP_COLOR2,
	GFX_OP_PARAMS, RoundShape, roundAt,
} from "./graphics/records";
export { UvMap, setAntialias } from "./graphics/mesh";
export { quadBezier, cubicBezier } from "./graphics/points";
export { ResolvedFill, fillBoundary } from "./graphics/boundary";
export {
	fillTriangle, fillRect, fillConvex, fillPolygon, fillContours, fillContoursInto, fillCircle,
	fillRoundedRect, fillEllipse, fillPie, fillRing,
} from "./graphics/shape";
export {
	fillContoursRampInto, fillGradientPolygonStops, fillGradientPolygon, fillGradientPolygonOklab,
	fillGradientRect, fillGradientRectOklab, fillGradientRectStops, fillRadialGradientStops,
	fillRadialGradient, fillRadialGradientOklab, fillSlashRect, fillCheckerRect,
} from "./graphics/gradient";
export { fillTexRect, fillTexPolygon, fillTexTriangles } from "./graphics/texture";
export { strokeLine, strokePoly, strokeRect } from "./graphics/stroke";
