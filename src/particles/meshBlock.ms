// How a Mesh-mode particle stands in the world (docs/PARTICLES-RENDER.md A.2.1), in the shader
// vocabulary: the CPU writer (void3d/particleMeshWriter.ms) and the GPU target's kernel (gpuDraw.ms)
// both place their instances with it. It works in Unity's left-handed frame, Void's with z negated,
// and gives the rows of the 3x4 affine in Void's.

import { Mat4, Vec3, cross as crossed, normalized, transformDirection, vec3 } from "../math/math3d";
import { MeshDistribution, RenderAlignment, RendererModule } from "./asset";
import { unitDraw } from "./curve";
import { DRAW_FLIP_U, DRAW_FLIP_V } from "./simBlocks";
import { Vec3f, Vec4f, cos, cross, length, normalize, sin, vec3f, vec4f } from "../shader/std";

export const DRAW_MESH: uint32 = 36;
export const DRAW_FLIP_Z: uint32 = 37;

const TINY: float32 = 1e-6;
const ALIGN_VIEW: float32 = 0.0;
const ALIGN_LOCAL: float32 = 2.0;
const ALIGN_FACING: float32 = 3.0;
const ALIGN_VELOCITY: float32 = 4.0;

// What every mesh particle of a system shares, in Unity's frame.
export struct MeshRows {
	// x RenderAlignment's number, y the meshes to draw from, z 1 when they are drawn by weight or 0.
	choice: Vec4f;
	weights: Vec4f;
	eye: Vec4f;
	cameraX: Vec4f;
	cameraY: Vec4f;
	cameraZ: Vec4f;
	emitterX: Vec4f;
	emitterY: Vec4f;
	emitterZ: Vec4f;
	// The proportions of particles mirrored along x, y and z.
	flip: Vec4f;
	pivot: Vec4f;
}

// The affine's rows: (m_i0, m_i1, m_i2, t_i).
export struct MeshPlace {
	x: Vec4f;
	y: Vec4f;
	z: Vec4f;
}

struct Axes {
	x: Vec3f;
	y: Vec3f;
	z: Vec3f;
}

function other(v: Vec3): Vec4f {
	return vec4f(v.x, v.y, -v.z, 0.0);
}

function row3(v: Vec3): Vec4f {
	return vec4f(v.x, v.y, v.z, 0.0);
}

// The camera is at `eye`, looking along `forward` with `up`, in Void's frame.
export function meshRows(
	renderer: Borrow<RendererModule>, world: Mat4, eye: Vec3, forward: Vec3, up: Vec3,
): MeshRows {
	const upU: Vec3 = vec3(up.x, up.y, -up.z);
	const forwardU: Vec3 = vec3(forward.x, forward.y, -forward.z);
	const right: Vec3 = vec3(1.0, 0.0, 0.0).transformDirection(world);
	const above: Vec3 = vec3(0.0, 1.0, 0.0).transformDirection(world);
	const emitterX: Vec3 = normalized(vec3(right.x, right.y, -right.z));
	const emitterY: Vec3 = normalized(vec3(above.x, above.y, -above.z));
	return {
		choice: vec4f(
			(renderer.alignment as int32) as float32, renderer.meshCount as float32,
			(renderer.meshDistribution == MeshDistribution.UniformRandom ? 0 : 1) as float32, 0.0,
		),
		weights: vec4f(renderer.meshWeights[0], renderer.meshWeights[1], renderer.meshWeights[2], renderer.meshWeights[3]),
		eye: other(eye),
		cameraX: row3(crossed(upU, forwardU)), cameraY: row3(upU), cameraZ: row3(forwardU),
		emitterX: row3(emitterX), emitterY: row3(emitterY), emitterZ: row3(crossed(emitterX, emitterY)),
		flip: row3(renderer.flip),
		pivot: row3(renderer.pivot),
	};
}

function weightOf(w: Vec4f, k: int32): float32 {
	if (k == 0) { return w.x; }
	if (k == 1) { return w.y; }
	return k == 2 ? w.z : w.w;
}

// The mesh a particle with `seed` draws: equal odds, or by weight, never a zero weight.
export function meshOf(m: MeshRows, seed: uint32): int32 {
	const meshes: int32 = m.choice.y as int32;
	const u: float32 = unitDraw(seed, DRAW_MESH);
	if (m.choice.z == 0.0) {
		const k: int32 = (u * m.choice.y) as int32;
		return k < meshes ? k : meshes - 1;
	}
	let total: float32 = 0.0;
	for (let k: int32 = 0; k < meshes; k++) { total = total + weightOf(m.weights, k); }
	const target: float32 = u * total;
	let below: float32 = 0.0;
	let drawn: int32 = -1;
	let last: int32 = 0;
	for (let k: int32 = 0; k < meshes; k++) {
		const w: float32 = weightOf(m.weights, k);
		below = below + w;
		if (w > 0.0) {
			last = k;
			if (drawn < 0 && target < below) { drawn = k; }
		}
	}
	return drawn < 0 ? last : drawn;
}

// View is the camera's axes, World the world's, Local the emitter's, Facing looks along the
// camera-to-particle ray with the camera's up, and Velocity looks along the velocity with the world z
// axis as its reference; velocity along world up has no measurement and takes z too.
function alignmentAxes(m: MeshRows, toParticle: Vec3f, velocity: Vec3f): Axes {
	let axes: Axes = { x: vec3f(1.0, 0.0, 0.0), y: vec3f(0.0, 1.0, 0.0), z: vec3f(0.0, 0.0, 1.0) };
	if (m.choice.x == ALIGN_VIEW) { axes = { x: m.cameraX.xyz, y: m.cameraY.xyz, z: m.cameraZ.xyz }; }
	if (m.choice.x == ALIGN_LOCAL) { axes = { x: m.emitterX.xyz, y: m.emitterY.xyz, z: m.emitterZ.xyz }; }
	let f: Vec3f = vec3f(0.0, 0.0, 0.0);
	let r: Vec3f = vec3f(0.0, 0.0, 0.0);
	if (m.choice.x == ALIGN_FACING && length(toParticle) > TINY) {
		f = normalize(toParticle);
		r = cross(m.cameraY.xyz, f);
	}
	if (m.choice.x == ALIGN_VELOCITY && length(velocity) > TINY) {
		f = normalize(velocity);
		r = cross(vec3f(0.0, 1.0, 0.0), f);
		if (length(r) < TINY) { r = cross(vec3f(0.0, 0.0, 1.0), f); }
	}
	if (length(f) > 0.0) {
		r = normalize(r);
		axes = { x: r, y: cross(f, r), z: f };
	}
	return axes;
}

function along(a: Axes, x: float32, y: float32, z: float32): Vec3f {
	return vec3f(
		a.x.x * x + a.y.x * y + a.z.x * z, a.x.y * x + a.y.y * y + a.z.y * z, a.x.z * x + a.y.z * y + a.z.z * z,
	);
}

// The instance of a particle at `p` moving at `velocity`, both in Void's world, turned by Unity's
// Euler `rotation` (z, then x, then y), `size` along its axes, about the pivot of a mesh whose
// vertices span `bounds`.
export function meshPlace(
	m: MeshRows, p: Vec3f, velocity: Vec3f, rotation: Vec3f, size: Vec3f, bounds: Vec3f, seed: uint32,
): MeshPlace {
	const at: Vec3f = vec3f(p.x, p.y, -p.z);
	const axes: Axes = alignmentAxes(m, at - m.eye.xyz, vec3f(velocity.x, velocity.y, -velocity.z));
	const c: Vec3f = vec3f(cos(rotation.x), cos(rotation.y), cos(rotation.z));
	const s: Vec3f = vec3f(sin(rotation.x), sin(rotation.y), sin(rotation.z));
	const qx: Vec3f = along(axes, c.y * c.z + s.y * s.x * s.z, c.x * s.z, -s.y * c.z + c.y * s.x * s.z);
	const qy: Vec3f = along(axes, -c.y * s.z + s.y * s.x * c.z, c.x * c.z, s.y * s.z + c.y * s.x * c.z);
	const qz: Vec3f = along(axes, s.y * c.x, -s.x, c.y * c.x);
	const px: float32 = size.x * m.pivot.x * bounds.x;
	const py: float32 = size.y * m.pivot.y * bounds.y;
	const pz: float32 = size.z * m.pivot.z * bounds.z;
	const t: Vec3f = vec3f(
		at.x + qx.x * px + qy.x * py - qz.x * pz, at.y + qx.y * px + qy.y * py - qz.y * pz,
		at.z + qx.z * px + qy.z * py - qz.z * pz,
	);
	const mx: float32 = unitDraw(seed, DRAW_FLIP_U) < m.flip.x ? -size.x : size.x;
	const my: float32 = unitDraw(seed, DRAW_FLIP_V) < m.flip.y ? -size.y : size.y;
	const mz: float32 = unitDraw(seed, DRAW_FLIP_Z) < m.flip.z ? -size.z : size.z;
	return {
		x: vec4f(qx.x * mx, qy.x * my, -qz.x * mz, t.x),
		y: vec4f(qx.y * mx, qy.y * my, -qz.y * mz, t.y),
		z: vec4f(-qx.z * mx, -qy.z * my, qz.z * mz, -t.z),
	};
}
