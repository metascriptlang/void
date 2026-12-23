// The preset's passes, in the order a frame runs them.
export enum Stage {
	Scene,
	ToneMap,
	Post,
	Blit,
}

// Where the post pass reads depth for edges and fog. NormalAlpha is an 8-bit copy the scene
// programs pack into the normal target; DepthTexture samples the depth attachment (32-bit
// float on every backend), which is finer and frees that alpha. Which one a device should use
// is measured there (docs/VOID3D.md, Open questions).
export enum DepthSource {
	NormalAlpha,
	DepthTexture,
}

export struct PixelArtSettings {
	// Low-res texels across the framebuffer's short side.
	lowResShortSide: int32;
	// Shrinks the low-res target by this factor; the image covers the same view.
	resolutionDivisor: int32;
	// Texels added on every side of the low-res target, for the sub-pixel shift (M4 sets 1).
	margin: int32;
	// false: the blit reads the scene color, with no outline, fog or palette.
	postPass: boolean;
	outline: boolean;
	palette: boolean;
	depthSource: DepthSource;
}

// Hibernal's numbers are the defaults: 360 texels across the short side (360x800 at 3x on
// 1080x2400), outline on, palette off until one is set.
export function full(this typeof PixelArtSettings): PixelArtSettings {
	return {
		lowResShortSide: 360,
		resolutionDivisor: 1,
		margin: 0,
		postPass: true,
		outline: true,
		palette: false,
		depthSource: DepthSource.NormalAlpha,
	};
}

// A cheaper path for thumbnails and pickers (a live wallpaper's isPreview()): half the
// resolution, no outline, same palette and pipelines. The frame rate is the host's to lower.
export function preview(this typeof PixelArtSettings): PixelArtSettings {
	return { ...PixelArtSettings.full(), resolutionDivisor: 2, outline: false };
}

// The stages a frame runs, in order; an HDR preset tone maps the scene before post reads it.
// Allocates: called when the settings change.
export function planStages(settings: PixelArtSettings, hdr: boolean): Vec<Stage> {
	let stages: Vec<Stage> = [Stage.Scene];
	if (hdr) { stages.push(Stage.ToneMap); }
	if (settings.postPass) { stages.push(Stage.Post); }
	stages.push(Stage.Blit);
	return stages;
}

export function postReadsDepth(this settings: PixelArtSettings): boolean {
	return settings.postPass && settings.depthSource == DepthSource.DepthTexture;
}
