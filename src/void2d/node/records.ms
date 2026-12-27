import {
	Color, Tile, Bounds2D, Filter, Smooth, TextureSource, Transform2D, identity2d,
} from "../types";
import { BlendMode } from "../../gpu/state";
import { FlexStyle, YGNode } from "../../../../yoga/src/index";
import { CornerRadii } from "../boxStyle";
import { Picture } from "../pictureData";

export enum DrawKind {
	Group,
	Rect,
	Sprite,
	Label,
	Anim,
	Graphics,
	Mask,
	ScaleGrid,
	Underline,
	Selection,
	TileGroup,
	Icon,
}

export enum Changed {
	Local,
	Paint,
	Content,
	Text,
	Filter,
	Order,
	Tree,
	Scroll,
	Depth,
}

export const NO_COLOR_MATRIX_ROW: int32 = -1;
export const NO_SHADER_ROW: int32 = -1;
export const NO_FRAME: int32 = -1;
export const ALL_TILES: int32 = 2147483647;

export struct Local2D {
	x: float32;
	y: float32;
	scaleX: float32;
	scaleY: float32;
	rotation: float32;
	pivotX: float32;
	pivotY: float32;
}

export struct Paint2D {
	color: Color;
	alpha: float32;
	colorAdd: Color;
	colorKey: Color;
	colorMatrixRow: int32;
	shaderRow: int32;
	blend: BlendMode;
	// h2d.Drawable.smooth / .tileWrap. `Smooth.Inherit` takes the scene's default, so a node
	// that says nothing follows the scene and a node that says something wins over it.
	// `tileWrap` is false by default: a Tile is a sub-rect of an atlas page, and REPEAT on a
	// sub-rect wraps a neighbour's pixels in at the seam rather than repeating the tile.
	smooth: Smooth;
	tileWrap: boolean;
}

export struct Content2D {
	w: float32;
	h: float32;
	tile: Tile;
	borderL: float32;
	borderT: float32;
	borderR: float32;
	borderB: float32;
}

export struct Order2D {
	zIndex: int32;
	visible: boolean;
	name: string;
	noOverlap: boolean;
	layerSlot: boolean;
}

export struct Layout2D {
	style: FlexStyle | null;
	lastStyle: FlexStyle | null;
	yg: Ptr<YGNode> | null;
}

export struct Scroll2D {
	x: float32;
	y: float32;
	bounded: boolean;
	bounds: Bounds2D;
	radii: CornerRadii;
}

export struct AnimFrames {
	frames: Tile[];
	fps: float32;
	clock: float32;
	imageStyle: int32;
	delaysMs: Vec<int32>;
	speed: float32;
	looping: boolean;
	paused: boolean;
	current: int32;
	carryMs: float32;
	cycles: int32;
	ended: boolean;
}

// A mesh's records under the map, scale and alpha it was last drawn with, but for the map's move. They
// are kept from the second draw that asks for the same, so a Graphics that only moves is not placed again.
export struct PlacedMesh {
	records: float32[];
	under: Transform2D;
	scale: float32;
	alpha: float32;
}

export function notPlaced(): PlacedMesh {
	return { records: [], under: identity2d(), scale: -1.0, alpha: 0.0 };
}

// `mesh` holds x y u v r g b a and `edges` EDGE_FLOATS for each vertex, stored where a triangle
// first names it; `indices` names three a triangle, as h2d.Graphics keeps its content.
export interface GraphicsMesh {
	mesh: float32[];
	edges: float32[];
	indices: int32[];
	antialias: boolean;
	fringed: boolean;
	vertexCount: int32;
	records: float32[];
	ramps: float32[];
	source: TextureSource;
	alphaPremultiplied: boolean;
	stale: boolean;
	picture: Picture | null;
	pictureWidth: float32;
	pictureHeight: float32;
	flatScale: float32;
	meshed: boolean;
	drawnFrame: int32;
	stillFrames: int32;
	maskTile: int32;
	placed: PlacedMesh;
}

export struct TileCell {
	x: float32;
	y: float32;
	tile: Tile;
	color: Color;
	scaleX: float32;
	scaleY: float32;
	rotation: float32;
	// The shear after the scale and before the rotation: a point at local y moves by skew * y
	// along x.
	skew: float32;
}

export struct TileGroupRow {
	first: int32;
	count: int32;
	boundsStale: boolean;
	reshaped: boolean;
	retileSerial: int32;
}
