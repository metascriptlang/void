import { Vec3, vec3, Vec4, vec4, transformDirection, normalized, Mat4 } from "../../math/math3d";
import {
	LIGHT_UNIFORM_LENGTH,
	LIGHT_DIR_COUNT,
	LIGHT_FILL_LIGHTS,
	LIGHT_FILL_COLORS,
	LIGHT_FILL_MAX,
	LIGHT_RECORD_LENGTH,
	LIGHT_RECORD_SHAPE,
	LIGHT_KIND_POINT,
	LIGHT_KIND_SPOT,
	LIGHT_KIND_RECTANGLE,
	LIGHT_KIND_CAPSULE,
	LIGHT_COOKIE,
	LIGHT_SPOT_CASTERS,
	LIGHT_CUBE_CASTERS,
	SHADOW_CASTERS_MAX,
} from "../gpu3d";
import { TextureId, NO_TEXTURE } from "../texture";
import {
	SpotLightShape,
	RectangleLightShape,
	CapsuleLightShape,
	LightShapeError,
	ConeCosines,
} from "../lightShape";
import { Frustum3D } from "../frustum";
import { recordRange } from "../clusterFrame";
import { CameraView } from "../camera";
import { layersTest } from "../layers";
import { NO_NODE_3D, NodeKind, endsSubtree, emitsSelf } from "./node";
import { LightKind, LightShape, LightInstance } from "./tables";
import { Scene3D, stopOnClosed } from "./state";
import { activeLayers } from "./cameras";
import { syncWorld } from "./world";

export enum LightError {
	TooManyDirectionalLights,
	BadLightShape,
	TooManyShadowedSpots,
	UnshadowableLight,
	TooManyCubeCasters,
	UncookableLight,
	TooManyCookieSpots,
	// The light block carries the cookie's id as floats, exact below 2^24.
	CookieIdPastFloat,
}

// Fills `out` from the visible light nodes: the renderer's light block (ambient, then the one
// directional), then one record per positioned light (gpu3d.ms LIGHT_RECORD_LENGTH; point, spot,
// rectangle and capsule alike), which the renderer clusters. `out` is resized to hold them all.
// A second visible directional is an error rather than a silent drop: the block cannot express
// it. Syncs first, so a light moved this frame is read at its new place whatever called this.
// With a `view`, only the positioned lights whose sphere meets its frustum get a record, as the
// reference extracts only the lights its frustum test found; the result is that count, and the
// block's shadow and cookie ids name records. Without one every positioned light is collected.
export function collectLights(
	scene: Scene3D, ref out: Vec<float32>, view: CameraView | null = null,
): Result<int32, LightError> {
	if (scene.closed) { stopOnClosed("collectLights"); }
	return collectLightsFor(scene, activeLayers(scene), out, view);
}

// The visible light nodes in tree order, whatever their layers: only a structural change moves
// them, so `collectLightsFor` walks the tree once per change rather than once per call.
function keepLightNodes(scene: Scene3D): void {
	scene.lightNodes.shrink(0);
	scene.lightNodesRevision = scene.structureRevision;
	if (scene.root == NO_NODE_3D) { return; }
	let top: int32 = 0;
	scene.stack[top] = scene.root;
	top = top + 1;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		if (scene.flags[index].endsSubtree()) { continue; }
		if (scene.nodes[index].kind == NodeKind.Light && scene.flags[index].emitsSelf()) {
			scene.lightNodes.push(index);
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			scene.stack[top] = scene.nodes[index].children[i];
			top = top + 1;
		}
	}
}

// `fills` holds two quads a light after the first, its direction with its power, then its colour.
struct DirectionalLights {
	seen: boolean;
	toward: Vec3;
	sunPower: float32;
	sunColor: Vec3;
	fills: Vec<Vec4>;
}

const NO_LIGHT: int32 = -1;

// The place in `scene.lightOrder` of the spot with a cookie, NO_LIGHT for none.
struct LightRoles {
	cookieSpot: int32;
	cookie: TextureId;
}

export function collectLightsFor(
	scene: Scene3D, layers: uint32, ref out: Vec<float32>, view: CameraView | null = null,
): Result<int32, LightError> {
	if (scene.closed) { stopOnClosed("collectLightsFor"); }
	const _synced: int32 = syncWorld(scene);
	out.length = 0;
	if (scene.lightNodesRevision != scene.structureRevision) { keepLightNodes(scene); }
	let directional: DirectionalLights = {
		seen: false, toward: vec3(0.0, 0.0, 0.0), sunPower: 0.0, sunColor: vec3(0.0, 0.0, 0.0),
		fills: [],
	};
	const _sorted = try sortLights(scene, layers, directional);
	const roles: LightRoles = try lightRoles(scene);
	writeLightBlock(out, scene.ambientLight, directional, roles.cookie);
	return writeLightRecords(scene, roles, out, view);
}

function sortLights(
	scene: Scene3D, layers: uint32, ref directional: DirectionalLights,
): Result<void, LightError> {
	scene.lightOrder.shrink(0);
	const visible: int32 = scene.lightNodes.length as int32;
	for (let at = 0; at < visible; at++) {
		const index: int32 = scene.lightNodes[at];
		if (!layersTest(scene.nodes[index].layers, layers)) { continue; }
		const light: LightInstance = scene.lights[scene.nodes[index].payload];
		if (light.kind != LightKind.Directional) {
			scene.lightOrder.push(index);
			continue;
		}
		const _added = try addDirectional(directional, light, scene.worlds[index]);
	}
	return Result.ok(null);
}

function addDirectional(
	ref lights: DirectionalLights, light: LightInstance, world: Mat4,
): Result<void, LightError> {
	if (light.shadows) { return Result.err(LightError.UnshadowableLight); }
	if (light.cookie.isTexture()) { return Result.err(LightError.UncookableLight); }
	// fwd.DirLight.emit reads absPos.front() normalized; the shader wants the vector
	// pointing at the light, which is the front vector negated.
	const front: Vec3 = transformDirection(vec3(0.0, 0.0, 1.0), world);
	const toward: Vec3 = front.scaled(-1.0).normalized();
	// The first directional in scene order is the sun the attached map shadows, as Heaps'
	// default shadowLight (h3d/scene/LightSystem.hx:18-27); the rest are unshadowed fills,
	// up to Godot's eight directional lights (renderer_scene_render.h:48).
	if (!lights.seen) {
		lights.seen = true;
		lights.toward = toward;
		lights.sunPower = light.power;
		lights.sunColor = light.color;
		return Result.ok(null);
	}
	if (lights.fills.length as int32 >= LIGHT_FILL_MAX * 2) {
		return Result.err(LightError.TooManyDirectionalLights);
	}
	lights.fills.push(vec4(toward.x, toward.y, toward.z, light.power));
	lights.fills.push(vec4(light.color.x, light.color.y, light.color.z, 0.0));
	return Result.ok(null);
}

function lightRoles(scene: Scene3D): Result<LightRoles, LightError> {
	let roles: LightRoles = { cookieSpot: NO_LIGHT, cookie: NO_TEXTURE };
	let spots: int32 = 0;
	let cubes: int32 = 0;
	const found: int32 = scene.lightOrder.length as int32;
	for (let i = 0; i < found; i++) {
		const light: LightInstance = scene.lights[scene.nodes[scene.lightOrder[i]].payload];
		if (light.cookie.isTexture()) {
			if (light.kind != LightKind.Spot) { return Result.err(LightError.UncookableLight); }
			if (roles.cookieSpot != NO_LIGHT) { return Result.err(LightError.TooManyCookieSpots); }
			if (!floatExact(light.cookie.store) || !floatExact(light.cookie.index) ||
				!floatExact(light.cookie.generation)) {
				return Result.err(LightError.CookieIdPastFloat);
			}
			roles.cookieSpot = i;
			roles.cookie = light.cookie;
		}
		if (!light.shadows) { continue; }
		if (light.kind == LightKind.Spot) {
			spots += 1;
		} else {
			cubes += 1;
		}
		if (spots > SHADOW_CASTERS_MAX) { return Result.err(LightError.TooManyShadowedSpots); }
		if (cubes > SHADOW_CASTERS_MAX) { return Result.err(LightError.TooManyCubeCasters); }
	}
	return Result.ok(roles);
}

function writeLightBlock(
	ref out: Vec<float32>, ambient: Vec3, directional: DirectionalLights, cookie: TextureId,
): void {
	growZeroed(out, LIGHT_UNIFORM_LENGTH);
	const toward: Vec3 = directional.toward;
	const sunColor: Vec3 = directional.sunColor;
	putQuad(out, 0, vec4(ambient.x, ambient.y, ambient.z, 0.0));
	putQuad(out, 4, vec4(toward.x, toward.y, toward.z, directional.sunPower));
	putQuad(out, 8, vec4(sunColor.x, sunColor.y, sunColor.z, 0.0));
	const fillCount: int32 = (directional.fills.length as int32) / 2;
	out[LIGHT_DIR_COUNT] = fillCount as float32;
	for (let k = 0; k < fillCount; k++) {
		putQuad(out, LIGHT_FILL_LIGHTS + k * 4, directional.fills[k * 2]);
		putQuad(out, LIGHT_FILL_COLORS + k * 4, directional.fills[k * 2 + 1]);
	}
	out[LIGHT_COOKIE + 1] = cookie.store as float32;
	out[LIGHT_COOKIE + 2] = cookie.index as float32;
	out[LIGHT_COOKIE + 3] = cookie.generation as float32;
}

function writeLightRecords(
	scene: Scene3D, roles: LightRoles, ref out: Vec<float32>, view: CameraView | null,
): Result<int32, LightError> {
	const frustum: Frustum3D | null = view === null ? null : Frustum3D.fromMatrix(view.viewProj);
	const found: int32 = scene.lightOrder.length as int32;
	let written: int32 = 0;
	let spots: int32 = 0;
	let cubes: int32 = 0;
	for (let i = 0; i < found; i++) {
		const index: int32 = scene.lightOrder[i];
		const light: LightInstance = scene.lights[scene.nodes[index].payload];
		const world: Mat4 = scene.worlds[index];
		const position: Vec3 = vec3(world.m41, world.m42, world.m43);
		const point: boolean = light.kind == LightKind.Point;
		if (point && frustum !== null && !frustum.intersectsSphere(position, light.radius)) {
			continue;
		}
		const at: int32 = out.length as int32;
		growZeroed(out, at + LIGHT_RECORD_LENGTH);
		putQuad(out, at, vec4(position.x, position.y, position.z, light.power));
		putQuad(out, at + 4, vec4(light.color.x, light.color.y, light.color.z,
			light.inverseSquare ? -light.radius : light.radius));
		if (point) {
			out[at + LIGHT_RECORD_SHAPE + 3] = LIGHT_KIND_POINT;
		} else {
			if (!packShape(out, at + LIGHT_RECORD_SHAPE, light, world).ok) {
				return Result.err(LightError.BadLightShape);
			}
			if (frustum !== null && !frustum.intersectsSphere(position, recordRange(out, at))) {
				out.length = at;
				continue;
			}
		}
		written = written + 1;
		if (light.shadows) {
			const spot: boolean = light.kind == LightKind.Spot;
			out[spot ? LIGHT_SPOT_CASTERS + spots : LIGHT_CUBE_CASTERS + cubes] = written as float32;
			if (spot) { spots += 1; } else { cubes += 1; }
		}
		if (i == roles.cookieSpot) { out[LIGHT_COOKIE] = written as float32; }
	}
	return Result.ok(written);
}

function floatExact(value: int32): boolean {
	return value >= 0 && value <= 16777216;
}

function growZeroed(ref out: Vec<float32>, length: int32): void {
	const from: int32 = out.length as int32;
	out.length = length;
	for (let i = from; i < length; i++) { out[i] = 0.0; }
}

function putQuad(ref out: Vec<float32>, at: int32, v: Vec4): void {
	out[at] = v.x;
	out[at + 1] = v.y;
	out[at + 2] = v.z;
	out[at + 3] = v.w;
}

// One record's shapes, written into `out` at `at` (gpu3d.ms LIGHT_RECORD_SHAPE): shapeA the
// forward or axis and the kind, B, C and D what shader3d.ms's samplers read. The cosines are
// lightShape.ms's, so a shape it refuses is refused here, and the node's own axes must stay
// orthogonal (a shear is BadAxes). The half sizes take the node's scale as RectangleLight.hx:81
// does; a capsule's length does not (CapsuleLight.hx:69).
function packShape(
	ref out: Vec<float32>, at: int32, light: LightInstance, world: Mat4,
): Result<void, LightShapeError> {
	const position: Vec3 = vec3(world.m41, world.m42, world.m43);
	const zAxis: Vec3 = transformDirection(vec3(0.0, 0.0, 1.0), world);
	const forward: Vec3 = zAxis.normalized();
	const shape: LightShape = light.shape;
	let kind: float32 = LIGHT_KIND_SPOT;
	let b: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	let c: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	let d: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	match (light.kind) {
		LightKind.Spot => {
			const spot: SpotLightShape = {
				position: position, forward: forward, range: light.radius,
				cone: { fullAngleRadians: shape.angle, falloffRadians: shape.falloff },
			};
			const cosines: ConeCosines = try spot.validateSpot();
			b = vec4(cosines.outer, cosines.inner, 0.0, shape.angle);
		},
		LightKind.Rectangle => {
			kind = LIGHT_KIND_RECTANGLE;
			const xAxis: Vec3 = transformDirection(vec3(1.0, 0.0, 0.0), world);
			const yAxis: Vec3 = transformDirection(vec3(0.0, 1.0, 0.0), world);
			const rectangle: RectangleLightShape = {
				position: position, forward: forward,
				right: xAxis.normalized(), up: yAxis.normalized(),
				halfWidth: shape.width * 0.5 * xAxis.length(),
				halfHeight: shape.height * 0.5 * yAxis.length(),
				horizontal: { fullAngleRadians: shape.angle, falloffRadians: shape.falloff },
				vertical: { fullAngleRadians: shape.verticalAngle, falloffRadians: shape.falloff },
				range: light.radius,
			};
			const _valid = try rectangle.validateRectangle();
			const horizontal: ConeCosines = try rectangle.horizontal.coneCosines();
			const vertical: ConeCosines = try rectangle.vertical.coneCosines();
			b = vec4(rectangle.right.x, rectangle.right.y, rectangle.right.z, rectangle.halfWidth);
			c = vec4(rectangle.up.x, rectangle.up.y, rectangle.up.z, rectangle.halfHeight);
			d = vec4(horizontal.outer, horizontal.inner, vertical.outer, vertical.inner);
		},
		_ => {
			kind = LIGHT_KIND_CAPSULE;
			const capsule: CapsuleLightShape = {
				position: position, axis: forward, halfLength: shape.length * 0.5,
				radius: shape.capsuleRadius, range: light.radius,
			};
			const _valid = try capsule.validateCapsule();
			const reach: float32 = Math.min(capsule.radius, capsule.range) as float32;
			b = vec4(capsule.halfLength, reach, 0.0, 0.0);
		},
	};
	putQuad(out, at, vec4(forward.x, forward.y, forward.z, kind));
	putQuad(out, at + 4, b);
	putQuad(out, at + 8, c);
	putQuad(out, at + 12, d);
	return Result.ok(null);
}
