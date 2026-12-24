import { Vec3, Vec4 } from "../../math/math3d";
import { TextureId } from "../texture";
import { SkinGeometry } from "../skinGeometry";
import { MorphGeometry } from "../morphGeometry";
import { MorphInstance } from "../draw/meshTargets";
import { MeshId, MaterialId } from "../draw/handles";
import { DrawRange, InstanceRun } from "../draw/item";
import { MeshLodPick } from "../meshLod";
import { Bounds3D } from "../bounds";
import { Camera3D } from "../camera";
import { NodeId3D } from "./node";

export enum ItemWrite {
	None,
	World,
	Whole,
}

export enum LightKind {
	Directional,
	Point,
	Spot,
	Rectangle,
	Capsule,
}

// What a shaped light adds to `radius` (its range) and `power`, in radians as camera.ms is.
// Spot: `angle` is SpotLight.angle and `falloff` SpotLight.fallOff, the inner half angle
// (SpotLight.hx:7-9, 113-114). Rectangle: `angle` and `verticalAngle` are
// RectangleLight.horizontalAngle and verticalAngle, `falloff` the shared fallOff, `width` and
// `height` its sizes (RectangleLight.hx:9-14, 76-90). Capsule: `length` and `capsuleRadius`
// (CapsuleLight.hx:6-7, 68-69). The node's +Z is Heaps' front(), +X its right and +Y its up.
// A field the kind does not read is ignored; one it reads and finds out of range is
// LightError.BadLightShape at collectLights.
export struct LightShape {
	angle: float32;
	verticalAngle: float32;
	falloff: float32;
	width: float32;
	height: float32;
	length: float32;
	capsuleRadius: float32;
}

// What h3d.scene.fwd.Light carries beyond an Object, cut for the toon shader: color and
// priority are Heaps'; `radius` and `power` stand where Heaps' fwd PointLight has `params`
// (constant, linear, quadratic attenuation) and where its DirLight folds intensity into
// color, because the pixel-art preset quantizes a point light's energy before it multiplies
// color, and folding power in would quantize at a different place. The core's are continuous.
// PENDING3D: light-params-divergence
export struct LightInstance {
	kind: LightKind;
	color: Vec3;
	radius: float32;
	// Its light falls with the square of the distance, `power` in candela, and ends at `radius`,
	// as a glTF light does (KHR_lights_punctual); without it the light is `power` at its node and
	// fades to nothing at `radius`. The records keep it as a negative range. A pixel-art renderer
	// reads no flag.
	inverseSquare: boolean;
	power: float32;
	priority: int32;
	shape: LightShape;
	// A positioned light's shadows.enabled (LightBuffer.hx:180-186): a spot casts the spot map,
	// a point, rectangle or capsule the cube map, beside the sun's (spotShadow.ms, cubeShadow.ms).
	// A directional with it set is LightError.UnshadowableLight, and one caster of a map more than
	// SHADOW_CASTERS_MAX LightError.TooManyShadowedSpots or TooManyCubeCasters.
	shadows: boolean;
	// SpotLight.cookie (SpotLight.hx:10, 119-126): a texture whose colour times its alpha the spot
	// projects in place of its cone's falloff (shader3d.ms cookieAt). One spot of a frame has one;
	// a cookie on another kind is LightError.UncookableLight. The scene does not hold the texture:
	// a frame whose cookie was released is RendererError.StaleCookie.
	cookie: TextureId;
}

// The Mesh side table: what h3d.scene.Mesh carries beyond an Object. Both are ids into the
// DrawContext, so a draw item built from one is a plain value, and the node pins both
// (draw.ms pinMesh) from addMeshNode until remove, as h3d.scene.Mesh increfs its primitive.
export struct MeshInstance {
	mesh: MeshId;
	material: MaterialId;
	skinGeometry: SkinGeometry | null;
	skinPalette: int32;
	range: DrawRange | null;
	morph: SceneMorph | null;
	morphPrimitive: int32;
	morphRevision: uint64;
	// The mesh the node was given and pins: `mesh` itself, but for a morph node the CPU deforms,
	// which draws a mesh of its own while `ownMesh`.
	morphBase: MeshId;
	ownMesh: boolean;
	// Set while the GPU morphs the node.
	morphed: MorphInstance | null;
	lod: MeshLodPick | null;
	// h3d.scene.MeshBatch's instanced primitive: rows of a MeshInstances stream the node pins and
	// draws its mesh at, each row a world matrix, in place of the node's own world.
	instances: InstanceRun | null;
	// Instanced.addInstanceBounds over the run's rows: the mesh bounds `instanceLocal` placed at
	// each row, as of the stream revision `instanceRevision`, -1 before it is first counted.
	instanceBounds: Bounds3D;
	instanceLocal: Bounds3D;
	instanceRevision: int32;
	notShadowCaster: boolean;
	notShadowReceiver: boolean;
	color: Vec4 | null;
	// The item this mesh fills in the kept list, -1 when it has none, and what the next refresh
	// writes of it: any but None waits in `dirtySlots`.
	drawSlot: int32;
	itemWrite: ItemWrite;
}

// One `setFollow`: `node` takes `target`'s world as its parent's each sync. `pass` is the sync
// that last placed it and `visiting` is set while its targets are placed first.
export struct FollowLink {
	node: int32;
	target: int32;
	pass: uint64;
	visiting: boolean;
}

// The morph state of one glTF node instance, shared by the mesh nodes of its primitives: weights
// are set here once, and each node draws its primitive by them from storage, or mirrors the
// primitive's deformed mesh into its own (morphPath.ms, `syncSceneMorphGeometry`).
export interface SceneMorph {
	geometry: MorphGeometry;
	// The nodes on each path, and where the weights of the stored ones begin, as of which revision.
	storedNodes: int32;
	deformedNodes: int32;
	firstWeight: int32;
	storedRevision: uint64;
}

export struct SceneCamera {
	node: NodeId3D;
	camera: Camera3D;
	layers: uint32;
}
