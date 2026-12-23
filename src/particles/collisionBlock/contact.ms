import { Vec3f, Vec4f, dot, length, vec3f } from "../../shader/std";
import { scaled } from "../shapeBlock";
import { SimParticle } from "../simBlocks";

export const DRAW_COLLISION: uint32 = 28;

// Contact.surface when it names no plane or collider.
export const SURFACE_NONE: int32 = -1;
export const SURFACE_SDF: int32 = -2;
export const SURFACE_DEPTH: int32 = -3;

// The particle's step: where it starts, how far it goes, and its radius.
export struct SweepPath {
	start: Vec3f;
	displacement: Vec3f;
	radius: float32;
}

export struct Contact {
	normal: Vec3f;
	// Share of the displacement before contact.
	fraction: float32;
	// From the path at `fraction` to the surface, for a particle that began the step behind it.
	offset: Vec3f;
	// A place in the table until landed() names the plane or collider.
	surface: int32;
	// Whether the velocity responds: a particle on its way out only moves to the surface.
	meets: boolean;
}

export function noContact(): Contact {
	return {
		normal: vec3f(0.0, 1.0, 0.0), fraction: 1.0, offset: vec3f(0.0, 0.0, 0.0),
		surface: SURFACE_NONE, meets: false,
	};
}

// The axis and side the k-th of six central-difference reads takes: +x, -x, +y, -y, +z, -z.
export function differenceAxis(k: int32): Vec3f {
	const side: float32 = k == 0 || k == 2 || k == 4 ? 1.0 : -1.0;
	return vec3f(k < 2 ? side : 0.0, k == 2 || k == 3 ? side : 0.0, k > 3 ? side : 0.0);
}

// The first of two contacts; one the velocity does not respond to gives way to one it does.
export function nearer(a: Contact, b: Contact): Contact {
	if (b.surface == SURFACE_NONE) { return a; }
	if (a.surface == SURFACE_NONE) { return b; }
	if (a.meets != b.meets) {
		if (b.meets) { return b; }
		return a;
	}
	if (b.fraction < a.fraction) { return b; }
	return a;
}

export function contactPoint(path: SweepPath, c: Contact): Vec3f {
	return path.start + scaled(path.displacement, c.fraction) + c.offset;
}

// Unity's response of the Shuriken Collision module: the normal part scaled by bounce, all of it by
// 1 - dampen, and the rest of the step spent at the new velocity
// (tests/unity/goldens/collision_plane_*). `values` is bounce, dampen and lifetimeLoss, `seconds`
// the step times speedModifier. A kill ends the lifetime: the particle leaves on the next update.
export function collided(
	moved: SimParticle, animated: Vec3f, path: SweepPath, c: Contact, seconds: float32,
	values: Vec3f, response: Vec4f,
): SimParticle {
	let velocity: Vec3f = moved.velocity;
	let age: float32 = moved.age;
	if (c.meets) {
		const speed: float32 = length(velocity);
		const across: Vec3f = scaled(c.normal, dot(velocity, c.normal));
		velocity = scaled((velocity - across) - scaled(across, values.x), 1.0 - values.y);
		if (response.z == 1.0) { velocity = vec3f(velocity.x, velocity.y, 0.0); }
		age = age + values.z * moved.lifetime;
		if (speed < response.x || speed > response.y || age > moved.lifetime) {
			age = moved.lifetime;
		}
	}
	const move: Vec3f = velocity + animated;
	return {
		position: contactPoint(path, c) + scaled(move, seconds * (1.0 - c.fraction)),
		velocity, move, age, lifetime: moved.lifetime, pending: moved.pending,
	};
}
