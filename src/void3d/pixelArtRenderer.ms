// A renderer preset for low-resolution pixel art, built on the core (renderer.ms) the way
// h3d.scene.fwd.Renderer and pbr.Renderer are built on h3d.scene.Renderer. It is the
// "t3ssel8r" pipeline of Hibernal's RENDERER-BRIEF §3.2, but nothing in it is Hibernal's:
// palettes, look and settings come from the caller.
//
//   Scene  low-res MRT: color + normal (depth packed in its alpha) + depth attachment,
//          drawing the core's opaque list with the preset's own programs (pixelArt3d.ms) in
//          place of the ones materials name: the toon ramp and the normal target are its look;
//          then the alpha and additive lists into color + depth alone, as fwd.Renderer draws
//          them into its default pass while depth and normal maps come from their own passes
//   Post   ScreenFx: outline from depth + normal edges, fog, palette LUT; one pass, since the
//          palette only reads the pixel it quantizes (docs/VOID3D.md, Open questions)
//   Blit   ScreenFx to the swapchain: integer scale, nearest, centering + sub-pixel offset
//
// Every GPU object it holds is rebuilt from CPU data when the core reports a new context.

export {
	Stage,
	DepthSource,
	PixelArtSettings,
	full,
	preview,
	planStages,
} from "./pixelArtRenderer/settings";
export { OutlineStyle, Fog, PixelArtLook, writePostParams } from "./pixelArtRenderer/look";
export {
	POST_UNIFORM_SLOT,
	POST_UNIFORM_LENGTH,
	BLIT_UNIFORM_SLOT,
	BLIT_UNIFORM_LENGTH,
	PixelArtError,
	PixelArtRenderer,
	PIXEL_ART_UNIFORM_LENGTH,
	PIXEL_ART_HDR_UNIFORM_LENGTH,
	SCENE_LAYOUT,
	TRANSLUCENT_LAYOUT,
	HDR_SCENE_LAYOUT,
	HDR_TRANSLUCENT_LAYOUT,
	POST_LAYOUT,
	sceneLayout,
	isClosed,
} from "./pixelArtRenderer/state";
export { create, createHdr, createHdrWhere, closePixelArt } from "./pixelArtRenderer/lifetime";
export {
	RAMP_LEVELS,
	BILLBOARD_RAMP_LEVELS,
	BILLBOARD_LIGHT_HEIGHT,
} from "./pixelArtRenderer/fits";
export { drawToScreen, drawOverScreen } from "./pixelArtRenderer/passes";
export {
	setSettings,
	setLook,
	setPalette,
	needsFrame,
	viewFor,
	prepareFrame,
	endPrepared,
	renderFrame,
	setBloom,
} from "./pixelArtRenderer/frame";
