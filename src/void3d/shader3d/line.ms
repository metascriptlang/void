import {
	Vec2f,
	Vec3f,
	Vec4f,
	binding,
	builtin,
	dot,
	length,
	select,
	upperLeft3x3,
	vec2f,
	vec4f,
} from "../../shader/std";
import { FrameParams, LightParams, VertexParams } from "./sceneBlocks";
import { TexturedAttributes, instanceWorld } from "./vertex";
import { toneMapped } from "./colour";
import { unlitShade } from "./unlitTextured";

// h3d.shader.LineShader, the screen-space line of h3d.scene.Graphics: the unit direction a world
// direction runs on screen. LineShader projects the view-space direction as if it were a point;
// void3d's projections add nothing to x or y from depth or translation, so that is the direction
// along the camera's right and up times projectionX and projectionY (their w).
export function lineScreenDirection(direction: Vec3f, right: Vec4f, up: Vec4f): Vec2f {
	const projected = vec2f(dot(direction, right.xyz) * right.w, dot(direction, up.xyz) * up.w);
	return projected * (1.0 / length(projected));
}

// LineShader.linearize: the view depth of a projected depth that grows away from the eye.
export function lineViewDepth(depth: float32, zNear: float32, zFar: float32): float32 {
	return (2.0 * zNear * zFar) / (zFar + zNear - (2.0 * depth - 1.0) * (zFar - zNear));
}

// LineShader.vertex: what a corner on `side` (its uv.y, 0 or 1) adds to its clip xy, across the
// screen direction by half `width` pixels, scaled by the view depth the clip divide takes off.
export function lineClipOffset(
	screenDirection: Vec2f, side: float32, viewDepth: float32, pixelSize: Vec2f, width: float32,
): Vec2f {
	return vec2f(screenDirection.y, -screenDirection.x) * pixelSize *
		((side - 0.5) * viewDepth * width);
}

// gpu3d.ms LINE_*: width, lengthScale and pixelSize, then the camera's near and far, then the
// material colour. The vertex stage reads the whole block.
export struct LineParams {
	lineShape: Vec4f;
	lineDepth: Vec4f;
	lineColor: Vec4f;
}

export struct LineVertexBindings {
	@binding(0) vertexParams: VertexParams;
	@binding(1) lightParams: LightParams;
	@binding(3) lineParams: LineParams;
}

export struct LineBindings {
	@binding(6) frameParams: FrameParams;
}

export struct LineVaryings {
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LineFragmentInput {
	baseColor: Vec4f;
}

// LineShader over the roots graphics3d.ms writes: the delta in the normal, uv.x 1 at the end and
// uv.y the side. VertexColorAlpha's colour is shaded as unlitShade shades an untextured one.
export function lineVs(input: TexturedAttributes, b: LineVertexBindings): LineVaryings {
	const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	const shape = b.lineParams.lineShape;
	const depthRange = b.lineParams.lineDepth;
	const direction = upperLeft3x3(matrix) * input.normal;
	const root = matrix * vec4f(input.position, 1.0);
	const world = root.xyz + direction * (input.uv.x * shape.y);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	let offset = vec2f(0.0, 0.0);
	// A block with no pixel size is a glTF primitive's (gltfLines.ms): it takes the view's, and a
	// point, which has no way to go, is a square of the line's width.
	if (shape.z == 0.0) {
		const rows = b.lightParams.clusterScreen.y;
		const pixel = vec2f(b.vertexParams.cameraRight.w / b.vertexParams.cameraUp.w, 1.0) *
			(2.0 / (rows > 0.0 ? rows : 1080.0));
		if (dot(direction, direction) == 0.0) {
			offset = (input.uv - vec2f(0.5, 0.5)) * pixel * (clip.w * shape.x);
		} else {
			const across = lineScreenDirection(direction, b.vertexParams.cameraRight,
				b.vertexParams.cameraUp);
			offset = lineClipOffset(across, input.uv.y, clip.w, pixel, shape.x);
		}
	} else {
		const across = lineScreenDirection(direction, b.vertexParams.cameraRight,
			b.vertexParams.cameraUp);
		const stored = clip.z / clip.w;
		const reversed = b.vertexParams.cameraPosition.w < 0.0;
		const depth = lineViewDepth(
			select(stored, 1.0 - stored, reversed), depthRange.x, depthRange.y,
		);
		offset = lineClipOffset(across, input.uv.y, depth, shape.zw, shape.x);
	}
	const color = input.color * input.instanceColor;
	return {
		baseColor: unlitShade(vec4f(1.0, 1.0, 1.0, 1.0), color, b.lineParams.lineColor, 1.0),
		clip: vec4f(clip.xy + offset, clip.z, clip.w),
	};
}

export function lineFs(input: LineFragmentInput, b: LineBindings): Vec4f {
	return vec4f(toneMapped(input.baseColor.rgb, b.frameParams.frame), input.baseColor.a);
}
