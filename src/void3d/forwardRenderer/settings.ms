import { Vec4 } from "../../math/math3d";
import { DrawContext } from "../draw";
import { BloomSettings } from "../bloom";
import { SkyMode } from "../sky";
import {
	ForwardOutlineSettings,
	ForwardOutlinePass,
	FORWARD_OUTLINE_BLOCKS,
} from "../forwardOutline";
import { ToneMapPass } from "../toneMap";
import { ForwardRenderer, stopOnClosed } from "./state";
import { fits } from "../uniformPool";

// The clear colour of the next frame, as `background` at create.
export function setBackground(renderer: ForwardRenderer, background: Vec4): void {
	if (renderer.closed) { stopOnClosed("setBackground"); }
	renderer.background = background;
	renderer.core.changed = true;
}

// Draws the attached environment behind the scene: `mode` names its cube, `blur` in [0, 1] reads
// the specular cube at that roughness instead of the sharp source. A frame showing a sky with no
// environment attached is refused (ForwardError.SkyWithoutEnvironment).
export function setSky(renderer: ForwardRenderer, mode: SkyMode, blur: float32 = 0.0): void {
	if (renderer.closed) { stopOnClosed("setSky"); }
	if (!Number.isFinite(blur) || blur < 0.0 || blur > 1.0) {
		console.log("void3d: setSky needs a finite blur in [0,1]");
		unreachable;
	}
	renderer.sky.mode = mode;
	renderer.sky.blur = blur;
	renderer.core.changed = true;
}

// Bevy's Bloom on an HDR preset's target, before the tone map; null turns it off and releases its
// mips. An LDR preset has no HDR target to bloom.
export function setBloom(renderer: ForwardRenderer, settings: BloomSettings | null): void {
	if (renderer.closed) { stopOnClosed("setBloom"); }
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap !== null) {
		toneMap.bloom.setSettings(renderer.core.context, settings);
		renderer.core.changed = true;
		return;
	}
	console.log("void3d: setBloom on a forward preset made by create; bloom needs createHdr");
	unreachable;
}

// Per-frame scalar, like setExposure. Zero uses the original pass and program keys exactly.
// Enabling reserves CPU holders only; first prepare allocates full-frame GPU targets.
export function setOutlineBlend(renderer: ForwardRenderer, blend: float32): void {
	if (renderer.closed) { stopOnClosed("setOutlineBlend"); }
	if (!Number.isFinite(blend) || blend < 0.0 || blend > 1.0) {
		console.log("void3d: setOutlineBlend needs a finite blend in [0,1]");
		unreachable;
	}
	if (blend > 0.0 && renderer.outline === null) {
		const context: DrawContext = renderer.core.context;
		context.requireOpen("setOutlineBlend");
		if (!context.uniforms.fits(FORWARD_OUTLINE_BLOCKS).ok) {
			console.log("void3d: setOutlineBlend needs FORWARD_OUTLINE_PASS_UNIFORM_LENGTH " +
				"additional uniform floats; FORWARD_OUTLINE_UNIFORM_LENGTH budgets plain create");
			unreachable;
		}
		renderer.outline = ForwardOutlinePass.reserve(context);
	}
	renderer.outlineBlend = blend;
	renderer.core.changed = true;
}

export function setOutlineSettings(
	renderer: ForwardRenderer,
	settings: ForwardOutlineSettings,
): void {
	if (renderer.closed) { stopOnClosed("setOutlineSettings"); }
	if (!settings.valid()) {
		console.log("void3d: setOutlineSettings needs finite straight RGBA [0,1], " +
			"pixelWidth [1,16], depthThreshold (0,1], normalThreshold [-1,1]");
		unreachable;
	}
	renderer.outlineSettings = settings;
	renderer.core.changed = true;
}
