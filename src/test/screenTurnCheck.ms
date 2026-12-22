// A swapchain the display turns (Vulkan's preTransform, Android): the door draws the screen pass
// upright at the window's size and the screen hook turns it before the submit; the turn programs
// map each swapchain texel to the upright frame's.

import { Texture2d, Vec4f, vec4f } from "../shader/std";
import { TurnInput, turn180Fs, turn270Fs, turn90Fs } from "../host/screenTurn";

function frame(width: int32, height: int32): Texture2d {
	let texels: float32[] = [];
	for (let y = 0; y < height; y++) {
		for (let x = 0; x < width; x++) {
			texels.push(x as float32);
			texels.push(y as float32);
			texels.push(0.0);
			texels.push(1.0);
		}
	}
	return { width, height, texels };
}

function at(x: int32, y: int32): TurnInput {
	return { position: vec4f((x as float32) + 0.5, (y as float32) + 0.5, 0.5, 1.0) };
}

function texel(x: int32, y: int32): Vec4f { return vec4f(x as float32, y as float32, 0.0, 1.0); }

test "a quarter turn clockwise puts the frame's bottom-left in the swapchain's top-left, as Android's ROT_90" {
	const upright = frame(5, 3);
	const b = { upright };
	assert turn90Fs(at(0, 0), b) == texel(0, 2);
	assert turn90Fs(at(2, 0), b) == texel(0, 0);
	assert turn90Fs(at(0, 4), b) == texel(4, 2);
	assert turn90Fs(at(2, 4), b) == texel(4, 0);
	assert turn180Fs(at(0, 0), b) == texel(4, 2);
	assert turn180Fs(at(4, 2), b) == texel(0, 0);
	assert turn270Fs(at(0, 0), b) == texel(4, 0);
	assert turn270Fs(at(2, 4), b) == texel(0, 2);
}

test "every swapchain texel of a turned frame reads a distinct upright texel" {
	const upright = frame(5, 3);
	const b = { upright };
	let seen: boolean[] = [];
	for (let i = 0; i < 15; i++) { seen.push(false); }
	for (let y = 0; y < 5; y++) {
		for (let x = 0; x < 3; x++) {
			const t = turn90Fs(at(x, y), b);
			const index = (t.y as int32) * 5 + (t.x as int32);
			assert !seen[index];
			seen[index] = true;
		}
	}
}

when (voidDummy) {
	import { gfxSetup } from "../host/gpu";
	import { commit, endPass } from "../gpu/door";
	import { beginScreenPass } from "../gpu/target";
	import { setScreenHook } from "../gpu/frameCommit";
	import { doorBeginTurnPass, doorLiveViews, doorScreenTurn, doorTextureHeight, doorTextureWidth, doorTurnedScreen } from "../gpu/doorGpu";

	@include("../host/bridge.h");
	extern function voidRunConfigured(
		w: int32, h: int32, sampleCount: int32, highDpi: int32,
		init: () => void, frame: () => void,
	): void;
	extern function voidDummySetSwapchainTurn(turn: int32): void;

	let hooked: int32 = 0;
	let hookedTurn: int32 = 0;
	let uprightWidth: int32 = 0;
	let uprightHeight: int32 = 0;

	function recordTurn(): void {
		hooked++;
		hookedTurn = doorScreenTurn();
		uprightWidth = doorTextureWidth(doorTurnedScreen());
		uprightHeight = doorTextureHeight(doorTurnedScreen());
		doorBeginTurnPass();
		endPass();
	}

	function drawScreen(): void {
		beginScreenPass({ x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
		endPass();
		commit();
	}

	function drawFrame(): void {
		gfxSetup();
		drawScreen();
	}

	test "a turned swapchain gets its screen pass drawn upright at the window's size and turned before the submit" {
		setScreenHook(recordTurn);
		voidDummySetSwapchainTurn(90);
		voidRunConfigured(64, 32, 1, 0, () => {}, drawFrame);
		assert hooked == 1 && hookedTurn == 90;
		assert uprightWidth == 64 && uprightHeight == 32;
		voidDummySetSwapchainTurn(0);
		voidRunConfigured(64, 32, 1, 0, () => {}, drawFrame);
		assert hooked == 1;
	}

	test "a turned screen drawn for 100 frames, then upright, keeps no view of a past frame" {
		let live: Vec<int32> = [];
		const drawFrames = (): void => {
			gfxSetup();
			voidDummySetSwapchainTurn(90);
			drawScreen();
			live.push(doorLiveViews());
			for (let i = 0; i < 99; i++) { drawScreen(); }
			live.push(doorLiveViews());
			voidDummySetSwapchainTurn(180);
			drawScreen();
			live.push(doorLiveViews());
			voidDummySetSwapchainTurn(0);
			drawScreen();
			live.push(doorLiveViews());
		};
		setScreenHook(recordTurn);
		voidRunConfigured(64, 32, 1, 0, () => {}, drawFrames);
		assert live[1] == live[0];
		assert live[2] == live[0];
		assert live[3] < live[0];
	}
}
