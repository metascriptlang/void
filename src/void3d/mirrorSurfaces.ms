// The surfaces a frame's reflections leave: the pbr items smooth enough to reflect, their normals and
// roughness in a target of their own.
import { LoadAction, PixelFormat, endPass } from "../gpu/door";
import { ColorAttachment, DepthAttachment, RenderTarget, beginPass, layoutOf } from "../gpu/target";
import { Vec4 } from "../math/math3d";
import { DrawContext, DrawItem } from "./draw";
import { PBR_ROUGHNESS, ProgramError, ProgramKey } from "./gpu3d";
import { Material } from "./material";
import { SSR_ROUGHEST } from "./post3d/ssr";
import { Renderer } from "./renderer";
import { drawNormals, drawsNormals } from "./surfaceNormals";

// Whether `material` may reflect: a pbr one that writes the depth the rays start from, smoother
// than SSR_ROUGHEST unless a map says how smooth.
export function mirrors(context: DrawContext, material: Readonly<Material>): boolean {
	const key: ProgramKey = material.program;
	if (!key.pbr || !material.pass.depthWrite) {
		return false;
	}
	return (
		key.pbrMaps ||
		context.uniforms.values[material.uniforms.offset + PBR_ROUGHNESS] < SSR_ROUGHEST
	);
}

export interface MirrorSurfaces {
	target: RenderTarget;
	colors: Vec<ColorAttachment>;
	order: Vec<int32>;
}

export function reserve(this typeof MirrorSurfaces): MirrorSurfaces {
	return {
		target: RenderTarget.unallocated(PixelFormat.Rgba16f, true),
		colors: new Array(1),
		order: [],
	};
}

export function refusal(
	context: DrawContext,
	items: Borrow<Vec<DrawItem>>,
): ProgramError | null {
	for (let i = 0; i < items.length; i++) {
		if (!context.hasMaterial(items[i].material)) {
			continue;
		}
		const material: Borrow<Material> = context.materials[items[i].material.index];
		if (!mirrors(context, material)) {
			continue;
		}
		const program: ProgramKey = material.program;
		if (!drawsNormals(program, items[i].morph !== null)) {
			return ProgramError.NotDrawn;
		}
	}
	return null;
}

const NOTHING: Vec4 = { x: 0.5, y: 0.5, z: 0.5, w: 0.0 };

// The opaque list beginFrame left in `core`, where it is what `depth` holds.
export function draw(
	this surfaces: MirrorSurfaces,
	core: Renderer,
	items: Borrow<Vec<DrawItem>>,
	depth: DepthAttachment,
	width: int32,
	height: int32,
): void {
	const context: DrawContext = core.context;
	surfaces.order.shrink(0);
	for (let i = 0; i < core.opaque.count; i++) {
		const at: int32 = core.opaque.indices[i];
		if (mirrors(context, context.materials[items[at].material.index])) {
			surfaces.order.push(at);
		}
	}
	surfaces.target.resize(width, height);
	surfaces.colors[0] = surfaces.target.asColor(LoadAction.Clear, NOTHING);
	beginPass(surfaces.colors, depth, "mirrors");
	drawNormals(
		context,
		items,
		surfaces.order[0 .. surfaces.order.length],
		layoutOf(surfaces.colors, depth),
		[core.cameraBlock, core.frameBlock],
	);
	endPass();
}

export function close(this surfaces: MirrorSurfaces): void {
	surfaces.target.close();
}
