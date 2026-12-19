import { shaderProgram } from "../shader/program";
import { Texture2d, Vec2f, Vec4f, binding, builtin, textureDimensions, textureLoad, vec2i, vec4f } from "../shader/std";
import { PipelineCache, pipelineFor } from "../gpu/pipeline";
import { contextGeneration, environmentColorFormat, programLayout } from "../gpu/door";
import { Compare, Face, RenderState } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import {
	BINDING_LENGTH,
	BINDING_VERTEX_BUFFER,
	BINDING_VIEW,
	applyBindings,
	applyPipeline,
	draw,
	makeVertexBuffer,
} from "../gpu/draw";
import { setScreenHook } from "../gpu/frameCommit";
import {
	PixelFormat,
	doorBeginTurnPass,
	doorEndPass,
	doorMakeTextureView,
	doorScreenTurn,
	doorTurnedScreen,
} from "../gpu/doorGpu";

export struct TurnAttributes {
	position: Vec2f;
}

export struct TurnVaryings {
	@builtin(position) clip: Vec4f;
}

export struct TurnInput {
	@builtin(position) position: Vec4f;
}

export struct TurnBindings {
	@binding(0) upright: Texture2d;
}

export function turnVs(input: TurnAttributes): TurnVaryings {
	return { clip: vec4f(input.position, 0.5, 1.0) };
}

// Android's HAL_TRANSFORM_ROT_90 turns the source clockwise, so the swapchain texel (x, y) of an
// upright W x H frame turned a quarter clockwise is the frame's (y, H - 1 - x).
export function turn90Fs(input: TurnInput, b: TurnBindings): Vec4f {
	const p = vec2i(input.position.xy);
	const size = textureDimensions(b.upright, 0);
	const w = size.x as int32;
	const h = size.y as int32;
	return textureLoad(b.upright, vec2i(p.y, h - 1 - p.x), 0);
}

export function turn180Fs(input: TurnInput, b: TurnBindings): Vec4f {
	const p = vec2i(input.position.xy);
	const size = textureDimensions(b.upright, 0);
	const w = size.x as int32;
	const h = size.y as int32;
	return textureLoad(b.upright, vec2i(w - 1 - p.x, h - 1 - p.y), 0);
}

export function turn270Fs(input: TurnInput, b: TurnBindings): Vec4f {
	const p = vec2i(input.position.xy);
	const size = textureDimensions(b.upright, 0);
	const w = size.x as int32;
	const h = size.y as int32;
	return textureLoad(b.upright, vec2i(w - 1 - p.y, p.x), 0);
}

shaderProgram(turn90Program, turnVs, turn90Fs);
shaderProgram(turn180Program, turnVs, turn180Fs);
shaderProgram(turn270Program, turnVs, turn270Fs);

const SCREEN_TRIANGLE: Vec<float32> = [-1.0, -1.0, 3.0, -1.0, -1.0, 3.0];

let pipelines: PipelineCache = PipelineCache.empty();
let bindings: Vec<uint32> = new Array(BINDING_LENGTH);
let triangle: uint32 = 0;
let generation: int32 = 0;
let uprightTexture: uint32 = 0;
let uprightView: uint32 = 0;

function turnProgram(turn: int32): int32 {
	if (turn == 90) { return turn90Program; }
	if (turn == 180) { return turn180Program; }
	if (turn == 270) { return turn270Program; }
	console.log(`void host: the swapchain is turned ${turn} degrees, which is no quarter turn`);
	unreachable;
}

function turnLayout(): TargetLayout {
	return {
		color0: environmentColorFormat(),
		color1: PixelFormat.None,
		color2: PixelFormat.None,
		color3: PixelFormat.None,
		depth: PixelFormat.None,
		sampleCount: 1,
	};
}

function turnScreen(): void {
	const program = turnProgram(doorScreenTurn());
	if (triangle == 0 || generation != contextGeneration()) {
		triangle = makeVertexBuffer(SCREEN_TRIANGLE);
		generation = contextGeneration();
		uprightTexture = 0;
	}
	const upright = doorTurnedScreen();
	if (upright != uprightTexture) {
		uprightView = doorMakeTextureView(upright);
		uprightTexture = upright;
	}
	doorBeginTurnPass();
	const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
	applyPipeline(pipelineFor(pipelines, program, programLayout(program), false, state, turnLayout()));
	for (let i = 0; i < BINDING_LENGTH; i++) { bindings[i] = 0; }
	bindings[BINDING_VERTEX_BUFFER] = triangle;
	bindings[BINDING_VIEW] = uprightView;
	applyBindings(bindings);
	draw(0, 3, 1);
	doorEndPass();
}

setScreenHook(turnScreen);
