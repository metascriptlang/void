import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	cross,
	dot,
	dpdx,
	dpdy,
	inverseSqrt,
	max,
	normalize,
} from "../../shader/std";
import { LitBindings, faceOf, unpackedNormal } from "../shader3d";
import { PhysicalFragmentInput } from "./vertex";
import { uvAt } from "./maps";

export struct TangentFrame {
	along: Vec3f;
	across: Vec3f;
}

// normal_pars_fragment.glsl.js getTangentFrame, which a mesh with no TANGENT takes: the directions
// `uv` grows in over the surface. The screen's y runs up on GL and down elsewhere, which turns both
// derivatives' cross product, so its side of `normal` says which way they run. glTF's v runs down
// the image, so the bitangent is turned as GLTFLoader.js assignFinalMaterial turns normalScale.y.
function derivedFrame(position: Vec3f, normal: Vec3f, uv: Vec2f): TangentFrame {
	const q0 = dpdx(position);
	const q1 = dpdy(position);
	const st0 = dpdx(uv);
	const st1 = dpdy(uv);
	const q1perp = cross(q1, normal);
	const q0perp = cross(normal, q0);
	const t = q1perp * st0.x + q0perp * st1.x;
	const s = q1perp * st0.y + q0perp * st1.y;
	const longest = max(dot(t, t), dot(s, s));
	const side: float32 = dot(cross(q0, q1), normal) < 0.0 ? -1.0 : 1.0;
	const scale: float32 = longest == 0.0 ? 0.0 : side * inverseSqrt(max(longest, 1.0e-30));
	return { along: t * scale, across: s * -scale };
}

// The mesh's own tangents when it has them (their w is never 0), and on a flipped back face the
// whole frame turned, as normal_fragment_begin.glsl.js turns it.
export function frameOf(
	derived: TangentFrame, normal: Vec3f, tangent: Vec4f, face: float32,
): TangentFrame {
	let along = derived.along;
	let across = derived.across;
	if (tangent.w != 0.0) {
		along = normalize(tangent.xyz);
		across = normalize(cross(normal, along)) * (tangent.w < 0.0 ? -face : face);
	}
	return { along: along * face, across: across * face };
}

export function bentNormal(
	frame: TangentFrame, normal: Vec3f, texel: Vec3f, scale: float32,
): Vec3f {
	const mapped = unpackedNormal(texel);
	return normalize(frame.along * (mapped.x * scale) + frame.across * (mapped.y * scale) +
		normal * mapped.z);
}

// What a fragment reads off its neighbours: the frames of a mesh with no tangents, and how fast the
// normal turns (lights_physical_fragment.glsl.js geometryRoughness).
export struct PhysicalSlopes {
	along: Vec3f;
	across: Vec3f;
	coatAlong: Vec3f;
	coatAcross: Vec3f;
	curved: float32;
}

export function slopesOf(input: PhysicalFragmentInput, b: LitBindings): PhysicalSlopes {
	const roles0 = b.physicalParams.roles0;
	const roles1 = b.physicalParams.roles1;
	const roles4 = b.physicalParams.roles4;
	const uvs = input.surfaceUvs;
	const outward = normalize(input.worldNormal);
	const facing = outward * faceOf(b.physicalParams.physGrain.w, input.frontFacing);
	const normalUv = uvAt(b, uvs,
		roles0.z > 0.5 ? roles0.z : (roles1.w > 0.5 ? roles1.w : roles4.x));
	const derived = derivedFrame(input.worldPosition, facing, normalUv);
	const coatDerived = derivedFrame(input.worldPosition, facing, uvAt(b, uvs, roles1.w));
	const slope = max(abs(dpdx(outward)), abs(dpdy(outward)));
	return {
		along: derived.along, across: derived.across,
		coatAlong: coatDerived.along, coatAcross: coatDerived.across,
		curved: max(slope.x, max(slope.y, slope.z)),
	};
}
