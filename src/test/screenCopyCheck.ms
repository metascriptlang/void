import { Vec4 } from "../math/math3d";
import { Wrap } from "../gpu/state";
import { contextGeneration } from "../gpu/door";
import { Sampler, Texture2d, Vec4f, vec4f } from "../shader/std";
import { copyFs } from "../void3d/shader3d";
import { ScaledCopyBindings, scaledCopyFs } from "../void3d/screenFx";
import { markChanged } from "../void3d/renderer";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
	closeForward,
	endPrepared,
	recompose,
	setBackground,
} from "../void3d/forwardRenderer";
import { DrawContext, closeContext } from "../void3d/draw";
import { ImageId, NO_IMAGE } from "../gpu/handles";

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

// A 2x2 target whose texel (x, y) holds x + 10 * y in red.
function quarter(): Texture2d {
	const texels: float32[] = [];
	for (let i = 0; i < 4; i++) {
		texels.push(((i % 2) + 10 * (i / 2 as int32)) as float32);
		texels.push(0.0);
		texels.push(0.0);
		texels.push(1.0);
	}
	return { width: 2, height: 2, texels };
}

function scaled(
	source: Texture2d, nearest: boolean, width: int32, height: int32,
): ScaledCopyBindings {
	const sampler: Sampler = { nearest: nearest, wrap: Wrap.Clamp };
	return {
		scaledSource: source,
		scaledSampler: sampler,
		scaledCopyParams: {
			scaledCopySize: vec4f(width as float32, height as float32, 0.0, 0.0),
		},
	};
}

function pixel(x: int32, y: int32): Vec4f {
	return vec4f((x as float32) + 0.5, (y as float32) + 0.5, 0.5, 1.0);
}

test "a scaled copy into a pass of the target's own size is the one-to-one copy" {
	const source = quarter();
	for (let y = 0; y < 2; y++) {
		for (let x = 0; x < 2; x++) {
			const one = copyFs({ position: pixel(x, y) }, { sourceTexture: source });
			const stretched = scaledCopyFs({ position: pixel(x, y) }, scaled(source, true, 2, 2));
			assert one.x == stretched.x;
		}
	}
}

test "a half-size target fills a pass twice its size, not its top-left quarter" {
	const source = quarter();
	for (let y = 0; y < 4; y++) {
		for (let x = 0; x < 4; x++) {
			const out = scaledCopyFs({ position: pixel(x, y) }, scaled(source, true, 4, 4));
			assert out.x == ((x / 2 as int32) + 10 * (y / 2 as int32)) as float32;
		}
	}
	const corner = copyFs({ position: pixel(3, 3) }, { sourceTexture: source });
	const centre = copyFs({ position: pixel(1, 1) }, { sourceTexture: source });
	assert corner.x == centre.x;
}

test "a linear scaled copy blends neighbouring texels between their centres" {
	const out = scaledCopyFs({ position: vec4f(2.0, 0.5, 0.5, 1.0) }, scaled(quarter(), false, 4, 1));
	assert Math.abs(out.x - 5.5) < 0.0001;
}

function heldFrame(renderer: ForwardRenderer, width: int32, height: int32): void {
	renderer.colorTarget.image = 1 as ImageId;
	renderer.colorTarget.generation = contextGeneration();
	renderer.colorTarget.width = width;
	renderer.colorTarget.height = height;
	renderer.core.generation = contextGeneration();
	renderer.core.changed = false;
	renderer.core.kept = true;
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";

	test "recompose draws the kept frame again only while its size and inputs are unchanged" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH);
		const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR);
		if (!made.ok) { unreachable; }
		const renderer: ForwardRenderer = made.value;
		assert !recompose(renderer, 64, 48);
		heldFrame(renderer, 64, 48);
		assert recompose(renderer, 64, 48) && renderer.core.prepared;
		endPrepared(renderer);
		assert recompose(renderer, 64, 48);
		endPrepared(renderer);
		assert !recompose(renderer, 32, 24) && !renderer.core.prepared;
		markChanged(renderer.core);
		assert !recompose(renderer, 64, 48);
		heldFrame(renderer, 64, 48);
		setBackground(renderer, { x: 0.2, y: 0.0, z: 0.0, w: 1.0 });
		assert !recompose(renderer, 64, 48) && renderer.background.x == 0.2;
		heldFrame(renderer, 64, 48);
		renderer.core.kept = false;
		assert !recompose(renderer, 64, 48);
		renderer.colorTarget.image = NO_IMAGE;
		closeForward(renderer);
		closeContext(context);
	}
}
