// The golden scene table as data: one row per capture, no renderer and no GPU.
//
// Kept apart from tests/golden/scenes.ms, which holds the builders, so the comparator —
// which needs neither a window nor a GPU — can read the table without linking sokol.
// tests/golden/scenes.ms holds one builder per row in this order, and the runner refuses
// to start if the two lengths disagree.
//
// `phase` is the phase whose renderer the row belongs to. Only what today's renderer can
// draw is listed; every other row of the table in docs/TESTING.md is an entry in
// tests/PENDING.md, "scene not renderable until <phase>", and the phase that lands the
// feature adds the row here and deletes the entry in the same commit.
//
// Sizes: the width of every scene is at least 256 device pixels because Windows refuses to
// make a window narrower than about 120 client pixels and silently widens it, which the
// runner's shape check catches as a size mismatch. The narrow scenes just get more
// background. Heights are free.

export interface SceneRow {
	name: string;
	phase: string;
	width: int32;
	height: int32;
	dpi: float32;
	steps: int32;
	demo: boolean;
}

// `prim/aaRotatedBox` as numbers, because it is the one golden a second tier reads back.
// tests/oracle/captureCheck.ms recomputes every pixel of it from GEOMETRY - the rotation and
// the two colours below and nothing else - and says whether the antialiasing in the capture
// is CORRECT, which no golden can: a golden reports that the AA has not changed since last
// week, and that is exactly the check a squared alpha survived a whole phase behind
// (docs/REVIEWS.md, P1).
//
// B6 as well: off the default axis on purpose. A mode whose only golden is axis-aligned at
// alpha 1 is how that squared alpha lived, so the box mode's own scene is rotated AND
// translucent, and either being wrong changes these pixels.
export const AA_BOX_SCENE: string = "prim/aaRotatedBox";
export const AA_GRAPHICS_SCENE: string = "prim/aaGraphics";
export const AA_BOX_W: float32 = 90.0;
export const AA_BOX_H: float32 = 58.0;
export const AA_BOX_X: float32 = 128.0;   // where the node's local (0,0) sits before rotation
export const AA_BOX_Y: float32 = 80.0;
export const AA_BOX_PIVOT_X: float32 = 45.0;
export const AA_BOX_PIVOT_Y: float32 = 29.0;
export const AA_BOX_ROTATION: float32 = 0.6458;   // 37 degrees
export const AA_BOX_ALPHA: float32 = 0.5;
export const AA_BOX_FILL_R: float32 = 0.92;
export const AA_BOX_FILL_G: float32 = 0.52;
export const AA_BOX_FILL_B: float32 = 0.20;
export const AA_BOX_BG_R: float32 = 0.08;
export const AA_BOX_BG_G: float32 = 0.09;
export const AA_BOX_BG_B: float32 = 0.12;

export const AA_NON_UNIFORM_SCENE: string = "prim/aaNonUniformBox";
export const AA_NON_UNIFORM_CORNER_BAND: float32 = 2.0;
export const AA_NON_UNIFORM_EDGE_ABOVE: float32 = 0.02;
export const AA_NON_UNIFORM_EDGE_BELOW: float32 = 0.05;
export const AA_NON_UNIFORM_CORNER_ABOVE: float32 = 0.04;

export interface AaBoxCase {
	label: string;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	scaleX: float32;
	scaleY: float32;
	rotation: float32;
}

export function aaNonUniformCases(): AaBoxCase[] {
	return [
		{ label: "2:1", x: 10.08, y: 12.15, w: 32.0, h: 24.0,
			scaleX: 2.0, scaleY: 1.0, rotation: 0.0 },
		{ label: "3:1", x: 100.08, y: 14.21, w: 28.0, h: 18.0,
			scaleX: 3.0, scaleY: 1.0, rotation: 0.0 },
		{ label: "1:3", x: 200.21, y: 8.08, w: 30.0, h: 12.0,
			scaleX: 1.0, scaleY: 3.0, rotation: 0.0 },
		{ label: "4:1 rotated 20", x: 40.0, y: 90.0, w: 40.0, h: 40.0,
			scaleX: 2.0, scaleY: 0.5, rotation: 0.34906584 },
	];
}

export const SUBPIXEL_FILL_SCENE: string = "prim/subpixelFill";
export const SUBPIXEL_BLOCK: float32 = 40.0;
export const SUBPIXEL_ACROSS_X: float32 = 64.0;
export const SUBPIXEL_ACROSS_Y: float32 = 12.3;
export const SUBPIXEL_DOWN_X: float32 = 12.3;
export const SUBPIXEL_DOWN_Y: float32 = 60.0;
export const SUBPIXEL_LENGTH: float32 = 90.0;
export const SUBPIXEL_STEP: float32 = 10.0;
export const SUBPIXEL_DISC_X: float32 = 140.5;
export const SUBPIXEL_DISC_Y: float32 = 100.5;
export const SUBPIXEL_DISC_STEP: float32 = 20.0;

export function subpixelThicknesses(): float32[] { return [0.25, 0.5, 0.75, 1.0]; }
export function subpixelRadii(): float32[] { return [0.25, 0.375, 0.5, 0.75, 1.0]; }

// text/filteredDpi125 draws one line twice at the same device phase, plain and inside a
// radius-0 blur, a whole number of device pixels apart, so the capture check can compare them.
export const FILTERED_TEXT_SCENE: string = "text/filteredDpi125";
export const FILTERED_TEXT_DPI: float32 = 1.25;
export const FILTERED_TEXT_X: float32 = 10.3;
export const FILTERED_TEXT_Y: float32 = 14.3;
export const FILTERED_TEXT_SHIFT: float32 = 48.0;
export const FILTERED_TEXT_W: float32 = 236.0;
export const FILTERED_TEXT_H: float32 = 22.0;

// text/caretSelection: a ragged selection over three lines and a caret. The invariant check lays
// the same text out again to find where the rows meet.
export const CARET_SCENE: string = "text/caretSelection";
export const CARET_TEXT: string = "const sum = a + b;\nwhile (sum < max) {\n    return sum;\n}";
export const CARET_SIZE: float32 = 14.0;
export const CARET_X: float32 = 10.0;
export const CARET_Y: float32 = 12.0;
export const CARET_DPI: float32 = 1.25;
export const CARET_SELECTION_START: int32 = 6;
export const CARET_SELECTION_LENGTH: int32 = 45;
export const CARET_SELECTION_R: float32 = 0.30;
export const CARET_SELECTION_G: float32 = 0.50;
export const CARET_SELECTION_B: float32 = 0.90;
export const CARET_SELECTION_A: float32 = 0.50;

export const LANES_SCENE: string = "order/noOverlapLanes";
export const LANES_X: float32 = 4.0;
export const LANES_Y: float32 = 6.0;
export const LANES_W: float32 = 120.0;
export const LANES_H: float32 = 140.0;
export const LANES_SHIFT: float32 = 128.0;

export const PREMULTIPLIED_EFFECT_SCENE: string = "image/premultipliedEffect";
export const PREMULTIPLIED_STYLE_SCENE: string = "image/premultipliedStyle";
export const PREMULTIPLIED_X: float32 = 16.0;
export const PREMULTIPLIED_Y: float32 = 16.0;
export const PREMULTIPLIED_SIZE: int32 = 64;
export const PREMULTIPLIED_SHIFT: float32 = 128.0;
export const PREMULTIPLIED_ROW_STEP: float32 = 80.0;

export const MANY_TARGETS_SCENE: string = "filter/manyTargets";
export const MANY_TARGETS_COUNT: int32 = 18;
export const MANY_TARGETS_COLUMNS: int32 = 6;
export const MANY_TARGETS_STEP: float32 = 40.0;
export const MANY_TARGETS_ORIGIN: float32 = 8.0;
export const MANY_TARGETS_EXTENT: int32 = 34;

export const EFFECT_UI_SCENE: string = "prim/effectOnUi";
export const EFFECT_UI_SHIFT: float32 = 128.0;

// text/ligature: one Cascadia Code line three times, 32 logical units apart (a whole 40 device
// pixels at DPI 1.25, so every line has the same pixel phase). The first has calt on, the second
// calt 0, the third calt on with a one-codepoint colour run on every character, which splits
// every ligature. tests/golden/invariants.ms holds the third to the second and the first off both.
export const LIGATURE_SCENE: string = "text/ligature";
export const LIGATURE_TEXT: string = "-> != == => www";
export const LIGATURE_SIZE: float32 = 16.0;
export const LIGATURE_X: float32 = 10.0;
export const LIGATURE_Y: float32 = 6.0;
export const LIGATURE_STEP: float32 = 32.0;
export const LIGATURE_DPI: float32 = 1.25;
export const LIGATURE_BAND_H: int32 = 32;
export const LIGATURE_BG_X: int32 = 2;
export const LIGATURE_BG_Y: int32 = 2;

// text/colourEmoji: rows 24 logical units apart at DPI 1.25 (a whole 30 device pixels). Row 0 is
// the Noto Color Emoji subset (CBDT) at 13, 16 and 24 px beside the Latin face; row 1 the COLR v0
// and sbix fixtures; row 2 U+2764 with VS15 and with VS16 (the text face and the colour face);
// row 3 a label at alpha 0.5; row 4 text and emoji alternating in one label.
export const COLOUR_EMOJI_SCENE: string = "text/colourEmoji";
export const COLOUR_EMOJI_X: float32 = 10.0;
export const COLOUR_EMOJI_Y: float32 = 6.0;
export const COLOUR_EMOJI_STEP: float32 = 24.0;
export const COLOUR_EMOJI_DPI: float32 = 1.25;

// The text/sdf* scenes as numbers: scenes.ms builds each label from a case and
// tests/oracle/textSdfCheck.ms recomputes its coverage from the same case, so the scene and
// its judge cannot drift apart. A label is placed at (x, y), turned by `rotation` radians
// and scaled by `zoom`, in that order, with its origin at the node's own origin.
export const DESIGN_FOLD_SCENE: string = "text/designFold";
export const DESIGN_FOLD_DPI_SCENE: string = "text/designFoldDpi";
export const SDF_ROTATED_SCENE: string = "text/sdfRotated";
export const SDF_ZOOM_SCENE: string = "text/sdfZoom4";
export const SDF_SCALE_DOWN_SCENE: string = "text/sdfScaleDown";
export const SDF_EFFECT_SCENE: string = "text/sdfColorEffect";
export const SDF_EFFECT_SHIFT: float32 = 160.0;
export const SDF_EFFECT_TEXT: string = "Colour effect";
export const SDF_EFFECT_SIZE: float32 = 18.0;
export const SDF_EFFECT_X: float32 = 16.0;
export const SDF_EFFECT_Y: float32 = 24.0;
export const SDF_EFFECT_ROTATION: float32 = 0.3;
export const SDF_EFFECT_ADD_Y: float32 = 116.0;
export const SDF_TEXT_R: float32 = 0.86;
export const SDF_TEXT_G: float32 = 0.90;
export const SDF_TEXT_B: float32 = 0.98;
export const SDF_BG_X: int32 = 2;
export const SDF_BG_Y: int32 = 2;

// The text/outline* scenes. Every colour is a number so a judge can name the fill and the
// outline of a pixel; the colour effect row puts the same neutral labels twice, the second a
// grayscale matrix over the first, so the vertex program has to answer the instanced one.
export const OUTLINE_SCENE: string = "text/outline";
export const OUTLINE_DPI125_SCENE: string = "text/outlineDpi125";
export const OUTLINE_TIGHT_SCENE: string = "text/outlineTight";
export const OUTLINE_ALPHA_SCENE: string = "text/outlineAlpha";
export const OUTLINE_RUNS_SCENE: string = "text/outlineRuns";
export const OUTLINE_EFFECT_SCENE: string = "text/outlineColorEffect";
export const OUTLINE_SDF_ROTATED_SCENE: string = "text/outlineSdfRotated";
export const OUTLINE_SDF_ZOOM_SCENE: string = "text/outlineSdfZoom4";
export const OUTLINE_SDF_SCALE_DOWN_SCENE: string = "text/outlineSdfScaleDown";
export const OUTLINE_SDF_SEAM_SCENE: string = "text/outlineSdfSeam";
export const OUTLINE_EFFECT_SHIFT: float32 = 160.0;
export const OUTLINE_EFFECT_H: int32 = 100;
export const OUTLINE_EFFECT_TOLERANCE: int32 = 1;
export const OUTLINE_BG_X: int32 = 2;
export const OUTLINE_BG_Y: int32 = 2;
export const OUTLINE_BG_R: float32 = 0.08;
export const OUTLINE_BG_G: float32 = 0.09;
export const OUTLINE_BG_B: float32 = 0.12;
export const OUTLINE_INK_R: float32 = 0.95;
export const OUTLINE_INK_G: float32 = 0.55;
export const OUTLINE_INK_B: float32 = 0.10;
export const OUTLINE_SDF_WIDTH: float32 = 1.5;

export interface SdfLabelCase {
	scene: string;
	text: string;
	size: float32;
	x: float32;
	y: float32;
	rotation: float32;
	zoom: float32;
}

export function sdfLabelCases(): SdfLabelCase[] {
	return [
		{ scene: SDF_ROTATED_SCENE, text: "Rotated 13 px", size: 13.0, x: 16.0, y: 28.0,
			rotation: 0.29671, zoom: 1.0 },
		{ scene: SDF_ROTATED_SCENE, text: "Rotated 26 px", size: 26.0, x: 16.0, y: 84.0,
			rotation: 0.29671, zoom: 1.0 },
		{ scene: SDF_ROTATED_SCENE, text: "Rotated 13 px", size: 13.0, x: 190.0, y: 20.0,
			rotation: 0.7854, zoom: 1.0 },
		{ scene: SDF_ROTATED_SCENE, text: "Rotated 26", size: 26.0, x: 176.0, y: 84.0,
			rotation: 0.7854, zoom: 1.0 },
		{ scene: SDF_ZOOM_SCENE, text: "fn main()", size: 13.0, x: 10.0, y: 8.0,
			rotation: 0.0, zoom: 1.0 },
		{ scene: SDF_ZOOM_SCENE, text: "fn main()", size: 13.0, x: 10.0, y: 32.0,
			rotation: 0.0, zoom: 2.0 },
		{ scene: SDF_ZOOM_SCENE, text: "fn main()", size: 13.0, x: 10.0, y: 80.0,
			rotation: 0.0, zoom: 4.0 },
		{ scene: SDF_SCALE_DOWN_SCENE, text: "Scale down 26", size: 26.0, x: 10.0, y: 8.0,
			rotation: 0.0, zoom: 0.5 },
		{ scene: SDF_SCALE_DOWN_SCENE, text: "Scale down 26", size: 26.0, x: 10.0, y: 40.0,
			rotation: 0.0, zoom: 0.75 },
	];
}

export function outlineSdfLabelCases(): SdfLabelCase[] {
	let cases: SdfLabelCase[] = [];
	for (const c of sdfLabelCases()) {
		let scene: string = "";
		if (c.scene == SDF_ROTATED_SCENE) {
			scene = OUTLINE_SDF_ROTATED_SCENE;
		} else if (c.scene == SDF_ZOOM_SCENE) {
			scene = OUTLINE_SDF_ZOOM_SCENE;
		} else if (c.scene == SDF_SCALE_DOWN_SCENE) {
			scene = OUTLINE_SDF_SCALE_DOWN_SCENE;
		} else {
			console.log(`outline SDF case has an unknown source scene: ${c.scene}`);
			unreachable;
		}
		cases.push({ ...c, scene: scene });
	}
	cases.push({
		scene: OUTLINE_SDF_SEAM_SCENE, text: "Seam 20", size: 20.0, x: 12.0, y: 8.0,
		rotation: 0.0, zoom: 1.0,
	});
	cases.push({
		scene: OUTLINE_SDF_SEAM_SCENE, text: "Seam 20", size: 20.0, x: 12.0, y: 52.0,
		rotation: 0.0, zoom: 1.001,
	});
	return cases;
}

export function sceneRows(): SceneRow[] {
	return [
		{ name: "harness/solid", phase: "P0", width: 256, height: 128, dpi: 1.0, steps: 0, demo: false },
		{ name: "harness/mustFail", phase: "P0", width: 256, height: 128, dpi: 1.0,
			steps: 0, demo: false },

		{ name: "prim/roundedRect", phase: "P0", width: 256, height: 156, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/strokeRect", phase: "P0", width: 256, height: 156, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/ellipsePieRing", phase: "P0", width: 256, height: 176, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/polygonBezier", phase: "P0", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/gradientLinear", phase: "P0", width: 256, height: 156, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/gradientRadial", phase: "P0", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/gradientOklab", phase: "P2", width: 320, height: 220, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/gradientMultiStop", phase: "P2", width: 320, height: 220, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/ditherBand", phase: "P2", width: 320, height: 206, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/patterns", phase: "P2", width: 320, height: 216, dpi: 1.0, steps: 0, demo: false },
		{ name: "prim/textModes", phase: "P2", width: 320, height: 220, dpi: 1.0, steps: 0, demo: false },

		{ name: "prim/aaRotatedBox", phase: "P2", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/aaGraphics", phase: "P6", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/aaNonUniformBox", phase: "P6", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/subpixelFill", phase: "P6", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/perCornerRadii", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/perSideBorders", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/dashedBorder", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/cardWithLabel", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/dropShadow", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/insetShadow", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/aaShadow", phase: "P2", width: 256, height: 200, dpi: 1.0, steps: 0, demo: false },
		{ name: "prim/cardOneInstance", phase: "P2", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/boxFills", phase: "P8", width: 416, height: 320, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/shadowStack", phase: "P8", width: 416, height: 260, dpi: 1.25,
			steps: 0, demo: false },

		{ name: "xform/rotate", phase: "P0", width: 256, height: 160, dpi: 1.0, steps: 0, demo: false },
		{ name: "xform/scale", phase: "P0", width: 256, height: 160, dpi: 1.0, steps: 0, demo: false },
		{ name: "xform/pivot", phase: "P0", width: 256, height: 128, dpi: 1.0, steps: 0, demo: false },
		{ name: "xform/tilePivot", phase: "P2", width: 320, height: 180, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "xform/nonUniform", phase: "P0", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },

		{ name: "snap/hairlineDpi100", phase: "P0", width: 256, height: 100, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "snap/hairlineDpi125", phase: "P0", width: 320, height: 125, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "snap/hairlineDpi150", phase: "P0", width: 384, height: 150, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "snap/fractionalSplit", phase: "P0", width: 256, height: 100, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "snap/fractionalOrigin", phase: "P0", width: 256, height: 96, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "snap/zeroBorder", phase: "P2", width: 320, height: 125, dpi: 1.25,
			steps: 0, demo: false },

		{ name: "clip/nestedMasks", phase: "P0", width: 256, height: 156, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "clip/rotatedMask", phase: "P0", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "clip/scrolledList", phase: "P0", width: 256, height: 150, dpi: 1.0,
			steps: 0, demo: false },

		{ name: "text/code13Dpi100", phase: "P0", width: 256, height: 120, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/code13Dpi125", phase: "P0", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/code13Dpi150", phase: "P0", width: 384, height: 180, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "text/wrapped", phase: "P0", width: 256, height: 120, dpi: 1.0, steps: 0, demo: false },
		{ name: "text/multilineAlign", phase: "P0", width: 384, height: 96, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/cjkFallback", phase: "P3", width: 320, height: 120, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/fontStyles", phase: "P3", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/filteredDpi125", phase: "P4", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/decorations", phase: "P4", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/underlineStyles", phase: "P4", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/caretSelection", phase: "P4", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/ligature", phase: "P6", width: 320, height: 150, dpi: 1.25, steps: 0, demo: false },
		{ name: "text/colourEmoji", phase: "P6", width: 320, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/spriteGlyphsDpi100", phase: "P6", width: 400, height: 208, dpi: 1.0, steps: 0,
			demo: false },
		{ name: "text/spriteGlyphs", phase: "P6", width: 500, height: 260, dpi: 1.25, steps: 0,
			demo: false },
		{ name: "text/spriteGlyphsDpi150", phase: "P6", width: 600, height: 312, dpi: 1.5, steps: 0,
			demo: false },

		{ name: "image/nearestLinear", phase: "P0", width: 256, height: 136, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/tileWrap", phase: "P1", width: 256, height: 136, dpi: 1.0, steps: 0, demo: false },
		{ name: "image/sceneSmooth", phase: "P1", width: 256, height: 136, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/subFlip", phase: "P0", width: 256, height: 176, dpi: 1.0, steps: 0, demo: false },
		{ name: "image/colorPipeline", phase: "P0", width: 256, height: 170, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/objectFit", phase: "P2", width: 320, height: 214, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/cornerRadii", phase: "P2", width: 320, height: 220, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "image/grayscale", phase: "P2", width: 320, height: 188, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/scaleGrid", phase: "P0", width: 256, height: 148, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/tileGroup", phase: "P5", width: 256, height: 136, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/animatedFrames", phase: "P6", width: 256, height: 136, dpi: 1.0, steps: 0,
			demo: false },

		// Turned on at P1, once the per-target command lists were hoisted out of the swapchain
		// list: a filter no longer opens a pass during the walk, it brackets a region of the
		// display list that the replay runs as its own pass beforehand.
		{ name: "filter/blur", phase: "P1", width: 256, height: 160, dpi: 1.0, steps: 0, demo: false },
		{ name: "filter/glow", phase: "P1", width: 256, height: 160, dpi: 1.0, steps: 0, demo: false },
		{ name: "filter/dropShadow", phase: "P1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "filter/afterTintedSibling", phase: "P1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "filter/maskAtDpi150", phase: "P1", width: 256, height: 160, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "filter/dropShadowAlpha", phase: "P1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "filter/groupOpacity", phase: "P1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },

		// Turned on at P1: FONS_ATLAS_FULL grows the atlas and lets fontstash retry, so every
		// glyph is placed and the scene is the same every run. Before that it had no row,
		// because which glyphs survived varied between runs of the same binary - three
		// distinct outputs in ten runs, worst pair 28 740 of 80 000 pixels (35.9%) at max
		// delta 207. That was the defect, not a tolerance. P3 removed the class with fontstash.
		{ name: "regress/atlasFull", phase: "P1", width: 320, height: 250, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "regress/nodeCap", phase: "P0", width: 528, height: 168, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "regress/dpiTruncation", phase: "P0", width: 256, height: 170, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "regress/samplerRepeat", phase: "P0", width: 256, height: 152, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "regress/vertexCap", phase: "P0", width: 256, height: 168, dpi: 1.0,
			steps: 0, demo: false },
		// The siblings drawn before and after a filtered node used to disappear with it, because
		// the nested begin2d reset the list the frame was being recorded into. P1.
		{ name: "regress/filterNestedPass", phase: "P1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },

		{ name: "demo/frame001", phase: "P0", width: 800, height: 600, dpi: 1.0, steps: 1, demo: true },
		{ name: "demo/frame030", phase: "P0", width: 800, height: 600, dpi: 1.0, steps: 30, demo: true },
		{ name: "demo/frame090", phase: "P0", width: 800, height: 600, dpi: 1.0, steps: 90, demo: true },
		{ name: "demo/frame200", phase: "P0", width: 800, height: 600, dpi: 1.0, steps: 200, demo: true },
		{ name: "clip/maskScroll", phase: "P5", width: 256, height: 150, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "clip/cameraPan", phase: "P5", width: 256, height: 160, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "order/noOverlapLanes", phase: "P5", width: 256, height: 152, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "mixed/void3dTarget", phase: "D1", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "mixed/void3dTranslucentTarget", phase: "D1", width: 256, height: 160, dpi: 1.0, steps: 0,
			demo: false },
		{ name: "image/premultipliedEffect", phase: "D1", width: 256, height: 176, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/premultipliedStyle", phase: "D1", width: 256, height: 96, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "filter/manyTargets", phase: "D1", width: 256, height: 128, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/effectOnUi", phase: "D1", width: 256, height: 128, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/sdfRotated", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/sdfZoom4", phase: "P6", width: 384, height: 144, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/sdfScaleDown", phase: "P6", width: 256, height: 80, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/sdfColorEffect", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "icon/tinted", phase: "P6", width: 256, height: 144, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "icon/tintedDpi150", phase: "P6", width: 384, height: 216, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "ui/profilerOverlayFull", phase: "P6", width: 384, height: 280, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "ui/profilerOverlayMinimal", phase: "P6", width: 384, height: 216, dpi: 1.5,
			steps: 0, demo: false },
		{ name: "text/designFold", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/designFoldDpi", phase: "P6", width: 320, height: 200, dpi: 1.6,
			steps: 0, demo: false },
		{ name: "text/bidiHebrew", phase: "P7", width: 400, height: 140, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiHebrewWrap", phase: "P7", width: 400, height: 140, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiMixedLatinHebrew", phase: "P7", width: 400, height: 140, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiArabic", phase: "P7", width: 400, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiArabicMixed", phase: "P7", width: 400, height: 150, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiSelection", phase: "P7", width: 400, height: 125, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/bidiDecorations", phase: "P7", width: 400, height: 125, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/outline", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineDpi125", phase: "P6", width: 400, height: 250, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/outlineTight", phase: "P6", width: 320, height: 120, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineAlpha", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineRuns", phase: "P6", width: 320, height: 120, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineColorEffect", phase: "P6", width: 320, height: 100, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineSdfRotated", phase: "P6", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineSdfZoom4", phase: "P6", width: 384, height: 144, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineSdfScaleDown", phase: "P6", width: 256, height: 80, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "text/outlineSdfSeam", phase: "P6", width: 320, height: 96, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "clip/roundedMask", phase: "P8", width: 320, height: 200, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "filter/mask", phase: "P8", width: 320, height: 200, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "shader/drawable", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "shader/filter", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "prim/perspectiveCard", phase: "8b", width: 320, height: 180, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/pictureGradient", phase: "8c", width: 320, height: 220, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "views/minimapHud", phase: "9b", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "shader/filterOffsets", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "shader/texture", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "image/scaleGridRepeat", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "shader/filterReach", phase: "9a", width: 256, height: 160, dpi: 1.0,
			steps: 0, demo: false },
		{ name: "order/openingFill", phase: "P5", width: 320, height: 200, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "text/runSizes", phase: "9d", width: 320, height: 180, dpi: 1.25,
			steps: 0, demo: false },
		{ name: "prim/outlines", phase: "9d", width: 320, height: 250, dpi: 1.25,
			steps: 0, demo: false },
	];
}

export function sceneCount(): int32 { return sceneRows().length as int32; }

// Deterministic renderer counters captured beside the pixel goldens, in sceneRows order.
// A pixel-identical change that multiplies draw calls or leaks a pooled target is still a
// regression. The runner refuses to start unless both vectors cover every row.
export function sceneDrawCounts(): int32[] {
	return [
		1, 1, 1, 1, 1, 1, 3, 2, 2, 2, 1, 2, 1, 1, 1, 1, 1, 1,
		1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1, 1, 11, 1,
		1, 1, 2, 2, 2, 1, 6, 2, 1, 1, 1, 1, 3, 1, 2, 2, 2,
		1, 2, 2, 1, 1, 1, 1, 1, 3, 30, 30, 30, 30, 1, 5, 17, 1,
		2, 4, 2, 18, 4, 1, 2, 1, 3, 1, 1, 2, 2, 1, 1,
		1, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 2, 1, 2, 1, 2, 1, 2,
		8, 6,
		5, 2,
		3, 4, 4, 2, 5, 1, 2, 2, 1, 1,
	];
}

export function sceneRenderTargetCounts(): int32[] {
	return [
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5, 5, 5, 5,
		4, 4, 1, 0, 0, 0, 0, 0, 5, 5, 5, 5, 5, 0, 5, 0, 0,
		0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 0, 0, 0, 0,
		0, 0, 0, 1, 0, 0, 0, 0, 0, 0,
		0, 19,
		0, 8,
		6, 0, 0, 2, 0, 0, 12, 0, 0, 0,
	];
}

// The one row whose golden is deliberately wrong, so that a comparator which cannot fail is
// itself a failure (docs/TESTING.md, "A scene that must fail").
export const MUST_FAIL_SCENE: string = "harness/mustFail";

// The row whose expected pixels are arithmetic rather than a capture. Its clear colour and
// its rect are exact 8-bit values, so a UNORM swapchain returns them unchanged and the
// comparator can predict every byte — which is what checks the hand-written BGRA -> RGBA
// swizzle in tests/capture/capture.c.
export const HAND_COMPUTED_SCENE: string = "harness/solid";
export const HARNESS_CLEAR_R: int32 = 0;
export const HARNESS_CLEAR_G: int32 = 128;
export const HARNESS_CLEAR_B: int32 = 255;
export const HARNESS_FILL_R: int32 = 255;
export const HARNESS_FILL_G: int32 = 64;
export const HARNESS_FILL_B: int32 = 0;
export const HARNESS_RECT_X: int32 = 10;
export const HARNESS_RECT_Y: int32 = 20;
export const HARNESS_RECT_W: int32 = 30;
export const HARNESS_RECT_H: int32 = 24;

// Why a row cannot be captured on a backend, or "" when it can. The runner prints it and the
// comparator leaves the row out of the pass rate, so an excluded row is named and never missing.
export function sceneExclusion(directory: string, name: string): string {
	if (directory != "cpu" && directory != "scenekit") { return ""; }
	if (name.startsWith("shader/")) { return "a CPU build runs no app shader"; }
	if (name.startsWith("mixed/")) { return "a CPU build has no void3d"; }
	return "";
}

// SceneKit draws each run of a joined sprite batch by itself.
export function drawsOn(directory: string, name: string, joined: int32): int32 {
	if (directory != "scenekit") { return joined; }
	if (name == "image/tileGroup") { return 5; }
	return name.startsWith("demo/") ? joined + 1 : joined;
}

export function backendDirectory(backend: int32): string {
	if (backend == 2) { return "gles3"; }
	if (backend == 3) { return "webgl2"; }
	if (backend == 4) { return "gl430"; }
	if (backend == 5) { return "metal"; }
	if (backend == 6) { return "vulkan"; }
	if (backend == 7) { return "d3d12"; }
	if (backend == 8) { return "webgpu"; }
	if (backend == 9) { return "cpu"; }
	if (backend == 10) { return "scenekit"; }
	return "none";
}
