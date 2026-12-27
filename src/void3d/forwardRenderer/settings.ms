import { Vec4 } from "../../math/math3d";
import { stop } from "../stop";
import { DrawContext } from "../draw";
import { BloomSettings } from "../bloom";
import { SkyMode } from "../sky";
import { FxaaPass } from "../fxaa";
import { AMBIENT_OCCLUSION_BLOCKS, AmbientOcclusion } from "../ambientOcclusion";
import { ScalableAoSettings, setSettings } from "../sao";
import { DepthFirst, create } from "../depthFirst";
import { releaseRuns } from "../occlusion";
import { EffectStep, ScreenEffect, effectRefusal, isBloom, isOwnPass } from "../screenEffect";
import { PixelFormat } from "../../gpu/door";
import { RenderTarget } from "../../gpu/target";
import {
	ForwardOutlineSettings,
	ForwardOutlinePass,
	FORWARD_OUTLINE_BLOCKS,
} from "../forwardOutline";
import { setPresetBloom } from "../toneMap";
import { ForwardRenderer, effectsAt, shownPasses, stopOnClosed } from "./state";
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
		stop("setSky needs a finite blur in [0,1]");
	}
	renderer.sky.mode = mode;
	renderer.sky.blur = blur;
	renderer.core.changed = true;
}

// Bevy's Bloom on an HDR preset's target, before the tone map; null turns it off and releases its
// mips. An LDR preset has no HDR target to bloom.
export function setBloom(renderer: ForwardRenderer, settings: BloomSettings | null): void {
	if (renderer.closed) { stopOnClosed("setBloom"); }
	setPresetBloom(renderer.core, renderer.toneMap, settings, "forward");
}

// Smooths the edges of the finished frame, the overlay's too, h3d.scene.pbr.Renderer's enableFXAA;
// off as made. It takes a colour target of the frame's size, released when it is turned off. An edge
// against a transparent background keeps its own alpha.
// PENDING3D: fxaa-off-as-made
export function setFxaa(renderer: ForwardRenderer, on: boolean): void {
	if (renderer.closed) { stopOnClosed("setFxaa"); }
	const context: DrawContext = renderer.core.context;
	const pass: FxaaPass | null = renderer.fxaa;
	if (on == (pass !== null)) { return; }
	context.requireOpen("setFxaa");
	if (pass === null) {
		renderer.fxaa = FxaaPass.reserve(context);
	} else {
		pass.close(context, "setFxaa");
		renderer.fxaa = null;
		releaseSpares(renderer);
	}
	renderer.core.changed = true;
}

// Stores the scene's depth from 1 at the camera's near plane to 0 at its far one, h3d.Camera's
// reverseDepth: two surfaces far away keep their order where the depth as made ties them, at 100
// units with planes at 0.05 and 4000 those a centimetre apart. Off as made, because a shader of the
// app's that reads the scene depth (an effect, a depthSeen of its own) then takes 0 for the far
// plane. The camera the app passes, its materials' states and the screen's own depth stay as they
// are. GL and WebGL2, whose clip space starts at -1, gain about six times there and the others two
// thousand.
export function setReverseDepth(renderer: ForwardRenderer, on: boolean): void {
	if (renderer.closed) { stopOnClosed("setReverseDepth"); }
	renderer.core.reversedDepth = on;
	renderer.depthTarget.reversed = on;
	renderer.core.changed = true;
}

// Leaves out what stands wholly behind something opaque, tested on the GPU against the depth of
// this frame, so nothing that shows is missing even in the frame it comes into view; the picture
// stays. Off as made, because it costs a second draw of the opaque depth and two compute passes:
// turn it on where much is hidden and measure. Skinned and morphed meshes are drawn untested, and
// so is every mesh, as with it off, on a device without Feature.Compute or Feature.VertexStorage
// (WebGL2, GLES 3.0), in a frame given no `culls`, and in one with the outline.
export function setOcclusionCulling(renderer: ForwardRenderer, on: boolean): void {
	if (renderer.closed) { stopOnClosed("setOcclusionCulling"); }
	const made: DepthFirst | null = renderer.depthFirst;
	if (on == (made !== null)) { return; }
	if (made !== null) { releaseRuns(made.runs); }
	renderer.depthFirst = on ? DepthFirst.create() : null;
	renderer.core.changed = true;
}

// Darkens the ambient and environment light where the opaque scene crowds a surface, and leaves the
// sun and the lights alone; null turns it off, as made. A frame with it on draws its opaque list
// once more, for the depth alone, and needs the camera view of setCameraView
// (ForwardError.ClusterViewUnset). The context needs AMBIENT_OCCLUSION_UNIFORM_LENGTH more floats.
export function setScalableAo(renderer: ForwardRenderer, settings: ScalableAoSettings | null): void {
	if (renderer.closed) { stopOnClosed("setScalableAo"); }
	const context: DrawContext = renderer.core.context;
	context.requireOpen("setScalableAo");
	const made: AmbientOcclusion | null = renderer.ambientOcclusion;
	renderer.core.changed = true;
	if (settings === null) {
		if (made !== null) { made.close(context, "setScalableAo"); }
		renderer.ambientOcclusion = null;
		return;
	}
	if (made === null && !context.uniforms.fits(AMBIENT_OCCLUSION_BLOCKS).ok) {
		stop("setScalableAo needs AMBIENT_OCCLUSION_UNIFORM_LENGTH more uniform floats in " +
			"its context");
	}
	const pass: AmbientOcclusion = made ?? AmbientOcclusion.reserve(context);
	pass.sao.setSettings(settings);
	renderer.ambientOcclusion = pass;
}

function releaseSpares(renderer: ForwardRenderer): void {
	if (renderer.shownPasses(false) == 0) {
		renderer.spare.close();
		renderer.spare = RenderTarget.unallocated(PixelFormat.Rgba8, true);
	}
	if (renderer.toneMap === null || renderer.effectsAt(EffectStep.BeforeToneMap) == 0) {
		renderer.hdrSpare.close();
		renderer.hdrSpare = RenderTarget.unallocated(PixelFormat.Rgba16f, true);
	}
}

function ownPassRefusal(
	renderer: ForwardRenderer, effect: Readonly<ScreenEffect>, before: Readonly<Span<ScreenEffect>>,
): string | null {
	const name: string = effect.isBloom() ? "is the bloom" : "is the outline";
	for (const other of before) { if (other.program == effect.program) { return `${name}, which the list holds already`; } }
	if (!effect.isBloom()) {
		return effect.step == EffectStep.AfterToneMap ? null : `${name}, which draws over the encoded colour`;
	}
	if (renderer.toneMap === null) { return `${name}, which needs createHdr`; }
	return effect.step == EffectStep.BeforeToneMap ? null : `${name}, which draws over the linear colour`;
}

function stopOnEffect(at: int32, why: string): void {
	stop(`effect ${at}'s program ${why} (src/void3d/screenEffect.ms)`);
}

// The app's own full-screen passes, each step's in the order given, in place of those set before;
// `[]` draws none and releases their targets.
export function setEffects(renderer: ForwardRenderer, effects: Readonly<Span<ScreenEffect>>): void {
	if (renderer.closed) { stopOnClosed("setEffects"); }
	let kept: Vec<ScreenEffect> = [];
	for (let i = 0; i < effects.length; i++) {
		const why = effects[i].isOwnPass() ? ownPassRefusal(renderer, effects[i], kept)
			: effectRefusal(effects[i].program, effects[i].params.length as int32);
		if (why !== null) { stopOnEffect(i, why); }
		kept.push({ ...effects[i], params: [...effects[i].params] });
	}
	renderer.effects = move kept;
	releaseSpares(renderer);
	renderer.core.changed = true;
}

// The parameters of effect `at` of those setEffects was given, for one that changes every frame.
export function writeEffect(
	renderer: ForwardRenderer, at: int32, params: Readonly<Span<float32>>,
): void {
	if (renderer.closed) { stopOnClosed("writeEffect"); }
	if (at < 0 || at >= renderer.effects.length) {
		stop(`writeEffect ${at} of ${renderer.effects.length} effects`);
	}
	if (params.length != renderer.effects[at].params.length) {
		stopOnEffect(at, `takes ${renderer.effects[at].params.length} floats and is given ${params.length}`);
	}
	for (let i = 0; i < params.length; i++) { renderer.effects[at].params[i] = params[i]; }
	renderer.core.changed = true;
}

// Per-frame scalar, like setExposure. Zero uses the original pass and program keys exactly.
// Enabling reserves CPU holders only; first prepare allocates full-frame GPU targets.
export function setOutlineBlend(renderer: ForwardRenderer, blend: float32): void {
	if (renderer.closed) { stopOnClosed("setOutlineBlend"); }
	if (!Number.isFinite(blend) || blend < 0.0 || blend > 1.0) {
		stop("setOutlineBlend needs a finite blend in [0,1]");
	}
	if (blend > 0.0 && renderer.outline === null) {
		const context: DrawContext = renderer.core.context;
		context.requireOpen("setOutlineBlend");
		if (!context.uniforms.fits(FORWARD_OUTLINE_BLOCKS).ok) {
			stop("setOutlineBlend needs FORWARD_OUTLINE_PASS_UNIFORM_LENGTH " +
				"additional uniform floats; FORWARD_OUTLINE_UNIFORM_LENGTH budgets plain create");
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
		stop("setOutlineSettings needs finite straight RGBA [0,1], " +
			"pixelWidth [1,16], depthThreshold (0,1], normalThreshold [-1,1]");
	}
	renderer.outlineSettings = settings;
	renderer.core.changed = true;
}
