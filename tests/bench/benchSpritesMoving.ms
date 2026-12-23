// Void's counterpart of Bevy's bevymark `--benchmark --waves 1 --per-wave N` (docs/VOID2D.md
// "Bevy baseline"): N birds of one 256x256 texture drawn at 0.15 scale (38.4 px), thrown from the
// top-left corner with a random horizontal speed in [-375, 375] px/s under gravity 980 px/s^2,
// bouncing off the window's sides and floor (y down, so gravity adds), stepped by a fixed 1/60 s each frame as bevymark does
// in benchmark mode. Window 1800x1080 at scale 1. The birds' positions are written from
// MetaScript every frame, so the frame pays the update, the record and the submit.
//
// BENCH_TEXTURES (default 1) is Bevy's --material-texture-count with --ordered-z: that many 256x256
// textures, the first the image file and the rest solid colours from a seeded generator, each bird
// takes one at random and is added in index order, so the draw order is the bird order as ordered z gives.
//
// BENCH_ORDER=velocity adds the birds from the leftmost speed to the rightmost, the order bevymark draws in without
// --ordered-z: its z and velocity generators share seed 42, so sorting by z sorts by speed and neighbours in the
// draw order overlap on screen. Unset, the speeds are random over the draw order, as bevymark --ordered-z gives.
//
// Built with -d:benchMaterial each bird is a rectangle under the app's own shader, which samples the bird's
// texture: Bevy's `--mode mesh2d`, a quad with a ColorMaterial per texture (docs/VOID2D.md row M1). BENCH_MATERIAL=tile
// keeps the bird a sprite and gives the shader only its colour, the way that needs no texture of the shader's own.
//
// BENCH_COUNT (default 10000), BENCH_BIRD_TENTHS (the sprite's side in tenths of a pixel, 384), BENCH_SECONDS (30), BENCH_SKIP_STEPS (none: steps the birds take before the first frame, so the
// first frames need not draw them all in one corner), BENCH_SAMPLES (1: the macOS window driver refuses more),
// BENCH_IMAGE (the texture file, Bevy's assets/branding/icon.png). bevyBase/probe.m prints the
// per-second CPU and GPU lines; this entry only runs the scene and exits.

import { env, exit } from "std/process";
import { gfxSetup, makeImage, makeView } from "../../src/host/gpu";
import { BlendMode } from "../../src/gpu/state";
import { Texture } from "../../src/gpu/texture";
import { setup2d, preparePipelines } from "../../src/void2d/draw";
import { NodeRef, Scene2D } from "../../src/void2d/node";
import { add, create, present, tick } from "../../src/void2d/scene";
import { rgba, tile, TextureSource } from "../../src/void2d/types";
import { PixelColor } from "../../src/void2d/shader2d";
import { shader2d } from "../../src/void2d/appShader";
import { Sampler, Texture2d, Vec4f, vec4f, textureSample } from "../../src/shader/std";
import { loadImageFile } from "../../src/assets/imageFile";
import { PresentMode, setPresentMode } from "../../src/host/window";
import { FrameTimeLog, positiveEnv, startFrameTimeLog, tick as logFrameTime } from "./frameTimeLog";

@include("../../src/host/bridge.h");

extern function voidRunConfigured(
	w: int32,
	h: int32,
	sampleCount: int32,
	highDpi: int32,
	init: () => void,
	frame: () => void,
): void;

// 1800, not Bevy's 1920: the macOS window driver on m1m clamps a 1920-wide window to 1800 (the
// drawable reads 1800x1080), and the Bevy side is patched to the same size.
const WIDTH: int32 = 1800;
const HEIGHT: int32 = 1080;
let BIRD: float32 = 38.4;
let HALF: float32 = 19.2;
const GRAVITY: float32 = 980.0;
const MAX_VELOCITY: float32 = 750.0;
const DT: float32 = (1.0 / 60.0) as float32;

let scene: Scene2D | null = null;
let birds: Vec<NodeRef> = [];
let xs: Vec<float32> = [];
let ys: Vec<float32> = [];
let vxs: Vec<float32> = [];
let vys: Vec<float32> = [];
let count: int32 = 0;
let frameLog: FrameTimeLog = startFrameTimeLog(1);
let seed: uint32 = 42;
let pickSeed: uint32 = 42;

function unit(): float32 {
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	return ((seed >> 8) as float32) / 16777216.0;
}

function pick(limit: int32): int32 {
	pickSeed = pickSeed ^ (pickSeed << 13);
	pickSeed = pickSeed ^ (pickSeed >> 17);
	pickSeed = pickSeed ^ (pickSeed << 5);
	return (pickSeed % (limit as uint32)) as int32;
}

function solidTexture(side: int32): Texture {
	const colour: uint32 = 0xff000000 | (seed >> 3);
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	let pixels: Vec<uint32> = [];
	for (let k: int32 = 0; k < side * side; k++) { pixels.push(colour); }
	const image: uint32 = makeImage(pixels as Readonly<Span<uint32>>, side, side);
	return Texture.adopt(image, makeView(image), side, side);
}

when (benchMaterial) {
	struct BirdBindings {
		birdTex: Texture2d;
		birdSmp: Sampler;
	}

	function textured(pixel: PixelColor, b: BirdBindings): PixelColor {
		const texel: Vec4f = textureSample(b.birdTex, b.birdSmp, pixel.uv);
		return { color: vec4f(texel.xyz * texel.w, texel.w) * pixel.color.w, uv: pixel.uv };
	}

	function tinted(pixel: PixelColor): PixelColor {
		return { color: pixel.color * vec4f(1.0, 0.9, 1.0, 1.0), uv: pixel.uv };
	}

	shader2d(birdMaterial, textured);
	shader2d(birdTint, tinted);

	function birdOf(s: Scene2D, texture: Texture): NodeRef {
		if (env.get("BENCH_MATERIAL") == "tile") { return s.sprite(tile(texture, BIRD, BIRD)).setShader(birdTint, []); }
		const source: TextureSource = { texture: texture, target: null, madeView: 0 };
		return s.rect(BIRD, BIRD, rgba(1.0, 1.0, 1.0, 1.0)).setShader(birdMaterial, [], [source]);
	}
} else {
	function birdOf(s: Scene2D, texture: Texture): NodeRef {
		return s.sprite(tile(texture, BIRD, BIRD));
	}
}

function init(): void {
	gfxSetup();
	setup2d();
	const prepared: Vec<BlendMode> = [BlendMode.Alpha];
	preparePipelines(prepared);
	const s = Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0));
	let path: string = env.get("BENCH_IMAGE");
	if (path == "") { path = "assets/test.png"; }
	const sheet = loadImageFile(path);
	const image: uint32 = makeImage(sheet.pixels as Readonly<Span<uint32>>, sheet.width, sheet.height);
	const view: Texture = Texture.adopt(image, makeView(image), sheet.width, sheet.height);
	let textures: Vec<Texture> = [view];
	const textureCount: int32 = positiveEnv("BENCH_TEXTURES", 1);
	for (let k: int32 = 1; k < textureCount; k++) { textures.push(solidTexture(sheet.width)); }
	count = positiveEnv("BENCH_COUNT", 10000);
	BIRD = (positiveEnv("BENCH_BIRD_TENTHS", 384) as float32) / 10.0;
	HALF = BIRD / 2.0;
	const byVelocity: boolean = env.get("BENCH_ORDER") == "velocity";
	for (let k: int32 = 0; k < count; k++) {
		const bird = s.add(birdOf(s, textures[textureCount == 1 ? 0 : pick(textureCount)]).at(0.0, 0.0));
		birds.push(bird);
		xs.push(HALF);
		ys.push(HALF);
		const speed: float32 = byVelocity ? ((k as float32) + 0.5) / (count as float32) : unit();
		vxs.push(MAX_VELOCITY * (speed - 0.5));
		vys.push(0.0);
	}
	console.log(`bench: ${count} birds, ${sheet.width}x${sheet.height} texture, ${textureCount} textures`);
	scene = s;
	const skipped: string = env.get("BENCH_SKIP_STEPS");
	if (skipped != "") {
		const steps: int32 = positiveEnv("BENCH_SKIP_STEPS", 1);
		for (let k: int32 = 0; k < steps; k++) { stepBirds(); }
	}
	frameLog = startFrameTimeLog(positiveEnv("BENCH_SECONDS", 30));
}

function stepBirds(): void {
	const w: float32 = WIDTH as float32;
	const h: float32 = HEIGHT as float32;
	for (let k: int32 = 0; k < count; k++) {
		let x: float32 = xs[k];
		let y: float32 = ys[k];
		let vx: float32 = vxs[k];
		let vy: float32 = vys[k];
		x = x + vx * DT;
		y = y + vy * DT;
		vy = vy + GRAVITY * DT;
		const top: float32 = y - HALF;
		if ((vx > 0.0 && x + HALF > w) || (vx <= 0.0 && x - HALF < 0.0)) { vx = -vx; }
		if (vy > 0.0 && y + HALF > h) { vy = -vy; }
		if (top < 0.0 && vy < 0.0) { vy = 0.0; }
		xs[k] = x;
		ys[k] = y;
		vxs[k] = vx;
		vys[k] = vy;
		birds[k].setPosition(x - HALF, y - HALF);
	}
}

function frame(): void {
	if (scene === null) { return; }
	const done: boolean = logFrameTime(frameLog, performance.now());
	stepBirds();
	scene.tick(DT);
	scene.present();
	if (done) { exit(0); }
}

setPresentMode(PresentMode.AutoNoVsync);
voidRunConfigured(WIDTH, HEIGHT, positiveEnv("BENCH_SAMPLES", 1), 0, init, frame);
