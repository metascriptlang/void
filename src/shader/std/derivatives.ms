import { Vec2f, Vec3f, Vec4f } from "./floatVectors";

// WGSL's derivatives, taken across a fragment quad. Like TypeGPU's, they have no CPU meaning.
export function dpdx(v: float32): float32 { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec2f): Vec2f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec3f): Vec3f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdx(v: Vec4f): Vec4f { unreachable("dpdx: only a GPU fragment has one"); }
export function dpdy(v: float32): float32 { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec2f): Vec2f { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec3f): Vec3f { unreachable("dpdy: only a GPU fragment has one"); }
export function dpdy(v: Vec4f): Vec4f { unreachable("dpdy: only a GPU fragment has one"); }
export function fwidth(v: float32): float32 { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec2f): Vec2f { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec3f): Vec3f { unreachable("fwidth: only a GPU fragment has one"); }
export function fwidth(v: Vec4f): Vec4f { unreachable("fwidth: only a GPU fragment has one"); }

// The coarse and fine derivatives: a fragment quad's too, so they have no CPU meaning either.
export function dpdxCoarse(v: float32): float32 {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec2f): Vec2f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec3f): Vec3f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxCoarse(v: Vec4f): Vec4f {
	unreachable("dpdxCoarse: only a GPU fragment has one");
}
export function dpdxFine(v: float32): float32 {
	unreachable("dpdxFine: only a GPU fragment has one");
}
export function dpdxFine(v: Vec2f): Vec2f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdxFine(v: Vec3f): Vec3f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdxFine(v: Vec4f): Vec4f { unreachable("dpdxFine: only a GPU fragment has one"); }
export function dpdyCoarse(v: float32): float32 {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec2f): Vec2f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec3f): Vec3f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyCoarse(v: Vec4f): Vec4f {
	unreachable("dpdyCoarse: only a GPU fragment has one");
}
export function dpdyFine(v: float32): float32 {
	unreachable("dpdyFine: only a GPU fragment has one");
}
export function dpdyFine(v: Vec2f): Vec2f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function dpdyFine(v: Vec3f): Vec3f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function dpdyFine(v: Vec4f): Vec4f { unreachable("dpdyFine: only a GPU fragment has one"); }
export function fwidthCoarse(v: float32): float32 {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec2f): Vec2f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec3f): Vec3f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthCoarse(v: Vec4f): Vec4f {
	unreachable("fwidthCoarse: only a GPU fragment has one");
}
export function fwidthFine(v: float32): float32 {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec2f): Vec2f {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec3f): Vec3f {
	unreachable("fwidthFine: only a GPU fragment has one");
}
export function fwidthFine(v: Vec4f): Vec4f {
	unreachable("fwidthFine: only a GPU fragment has one");
}
