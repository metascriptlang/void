import {
	BILLBOARD_COLOR,
	BILLBOARD_LIGHT,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	Program,
	ProgramKey,
	makeVertexBuffer,
	makeImage,
	destroyBuffer,
	destroyImage,
} from "../../void3d/gpu3d";
import { makeTextureView, destroyView } from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import { Material, Phase, UniformBlock, NO_UNIFORMS } from "../../void3d/material";
import { Sampler } from "../../gpu/target";
import { GpuMesh, MeshId, MaterialId, NO_MATERIAL, addMesh, addMaterial } from "../../void3d/draw";
import { BILLBOARD_RAMP_LEVELS, BILLBOARD_LIGHT_HEIGHT } from "../../void3d/pixelArtRenderer";
import { vec3 } from "../../math/math3d";
import { Rgba } from "../../void3d/meshData";
import {
	AtlasTile,
	AtlasTileError,
	BillboardInstance,
	BILLBOARD_INSTANCE_STRIDE,
	Anchor,
	ANCHOR_BOTTOM_CENTER,
} from "../../void3d/billboard";
import { NodeId3D, Transform3D, addMeshNode, setName } from "../../void3d/scene";
import { CampfireError, bailedAt, context, tree } from "./stage";
import { nextRandom } from "./random";
import { LIGHT_LEVELS, UNCULLED, toonBlock } from "./materials";
import { insideStone } from "./pieces";
import {
	ATLAS_CELLS,
	TUFT_CELL,
	FLAME_FRAMES,
	FLAME_CELL_WIDTH,
	Atlas,
	tuftAtlas,
	flameAtlas,
} from "./atlases";
import { BufferId, ImageId, ImageViewId, NO_IMAGE, NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

const GRASS_RADIUS: float32 = 22.0;
const GRASS_SPACING: float32 = 0.42;
const FIRE_CLEARING_RADIUS: float32 = 0.75;
const SPROUT_CHANCE: float32 = 0.04;
const SPROUT_TINT: float32 = 2.3;
const BILLBOARD_LIGHT_AT: float32 = 0.25;
const GRASS: Rgba = { red: 0.2, green: 0.26, blue: 0.5, alpha: 1.0 };
const UNTINTED: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

// `instances` and `atlas` are the CPU copies a lost context rebuilds the handles from.
struct Billboards {
	instances: Vec<float32>;
	perMesh: int32;
	atlas: Atlas;
	buffers: Vec<BufferId>;
	image: ImageId;
	view: ImageViewId;
	block: UniformBlock;
	material: MaterialId;
	meshes: Vec<MeshId>;
}

let flameAnchor: Anchor = ANCHOR_BOTTOM_CENTER;
let pointSampler: Sampler = { filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: NO_SAMPLER };
let grass: Billboards = Billboards.unmade();
let flame: Billboards = Billboards.unmade();

export function configureCampfireFlameAnchor(anchor: Anchor): void {
	flameAnchor = anchor;
}

function unmade(this typeof Billboards): Billboards {
	return {
		instances: [],
		perMesh: 0,
		atlas: { pixels: [], width: 0, height: 0 },
		buffers: [],
		image: NO_IMAGE,
		view: NO_VIEW,
		block: NO_UNIFORMS,
		material: NO_MATERIAL,
		meshes: [],
	};
}

function create(
	this typeof Billboards,
	sink instances: Vec<float32>,
	perMesh: int32,
	sink atlas: Atlas,
): Billboards {
	let made: Billboards = {
		...Billboards.unmade(), instances: instances, perMesh: perMesh, atlas: atlas,
	};
	made.makeHandles();
	return made;
}

function makeHandles(this ref quads: Billboards): void {
	const floats: int32 = quads.perMesh * BILLBOARD_INSTANCE_STRIDE;
	const meshes: int32 = (quads.instances.length as int32) / floats;
	quads.buffers = [];
	for (let mesh = 0; mesh < meshes; mesh++) {
		const at: int32 = mesh * floats;
		quads.buffers.push(makeVertexBuffer(quads.instances[at..at + floats]));
	}
	quads.image = makeImage(quads.atlas.pixels, quads.atlas.width, quads.atlas.height);
	quads.view = makeTextureView(quads.image);
}

function destroyHandles(this quads: Billboards): void {
	for (const buffer of quads.buffers) { destroyBuffer(buffer); }
	destroyView(quads.view);
	destroyImage(quads.image);
}

function rebind(this quads: Billboards): void {
	const material: int32 = quads.material.index;
	context.materials[material].texture0 = quads.view;
	context.materials[material].sampler0 = pointSampler.asHandle();
	for (let i = 0; i < (quads.meshes.length as int32); i++) {
		context.meshes[quads.meshes[i].index].instanceBuffer = quads.buffers[i];
	}
}

function addOwnMaterial(this ref quads: Billboards): Result<void, CampfireError> {
	const key = ProgramKey.of(Program.Billboard).withCutout();
	const added = addMaterial(context, {
		...Material.keyed(key, UNCULLED, Phase.Opaque),
		texture0: quads.view,
		sampler0: pointSampler.asHandle(),
		uniforms: quads.block,
	});
	if (!added.ok) { return Result.err(bailedAt("the billboard materials")); }
	quads.material = added.value;
	return Result.ok(null);
}

// The billboard programs ignore the model matrix — their roots are already world-space
// instance data — so the node sits at the identity and only carries draw order.
function place(this ref quads: Billboards, root: NodeId3D): Result<NodeId3D, CampfireError> {
	for (const buffer of quads.buffers) {
		const added = addMesh(context, GpuMesh.billboards(buffer, quads.perMesh));
		if (!added.ok) { return Result.err(bailedAt("a billboard mesh")); }
		quads.meshes.push(added.value);
	}
	const at = Transform3D.identity();
	const placed = addMeshNode(tree, root, at, quads.meshes[0], quads.material);
	if (!placed.ok) { return Result.err(bailedAt("a billboard node")); }
	return Result.ok(placed.value);
}

function grassInstances(): Result<Vec<float32>, AtlasTileError> {
	const tiles = try AtlasTile.split(TUFT_CELL * ATLAS_CELLS, ATLAS_CELLS);
	let instances: Vec<float32> = [];
	const steps: int32 = ((GRASS_RADIUS * 2.0) / GRASS_SPACING) as int32;
	for (let row = 0; row <= steps; row++) {
		for (let column = 0; column <= steps; column++) {
			const x: float32 = -GRASS_RADIUS + (column as float32) * GRASS_SPACING
				+ (nextRandom() - 0.5) * GRASS_SPACING;
			const z: float32 = -GRASS_RADIUS + (row as float32) * GRASS_SPACING
				+ (nextRandom() - 0.5) * GRASS_SPACING;
			const distanceSquared: float32 = x * x + z * z;
			if (distanceSquared > GRASS_RADIUS * GRASS_RADIUS) { continue; }
			if (distanceSquared < FIRE_CLEARING_RADIUS * FIRE_CLEARING_RADIUS) { continue; }
			if (insideStone(x, z)) { continue; }
			const variant: int32 = (nextRandom() * (ATLAS_CELLS as float32)) as int32;
			const size: float32 = 0.9 * (0.8 + nextRandom() * 0.35);
			const tint: float32 =
				nextRandom() < SPROUT_CHANCE ? SPROUT_TINT : 0.8 + nextRandom() * 0.3;
			const tuft: BillboardInstance = {
				position: vec3(x, 0.0, z),
				width: size,
				height: size,
				anchor: ANCHOR_BOTTOM_CENTER,
				tile: tiles[variant],
				color: { red: tint, green: tint, blue: tint, alpha: 1.0 },
			};
			tuft.pushTo(instances);
		}
	}
	return Result.ok(instances);
}

function flameInstances(): Result<Vec<float32>, AtlasTileError> {
	const tiles = try AtlasTile.split(FLAME_CELL_WIDTH * FLAME_FRAMES, FLAME_FRAMES);
	let instances: Vec<float32> = [];
	for (const tile of tiles) {
		const quad: BillboardInstance = {
			position: vec3(0.0, 0.05, 0.0),
			width: 0.95,
			height: 1.2,
			anchor: flameAnchor,
			tile: tile,
			color: UNTINTED,
		};
		quad.pushTo(instances);
	}
	return Result.ok(instances);
}

export function makeBillboards(): Result<void, CampfireError> {
	const tufts = grassInstances();
	if (!tufts.ok) {
		return Result.err(bailedAt(`the tuft atlas, ${tufts.error.toString()}`));
	}
	const tuftCount: int32 = (tufts.value.length as int32) / BILLBOARD_INSTANCE_STRIDE;
	grass = Billboards.create(tufts.value, tuftCount, tuftAtlas());
	const frames = flameInstances();
	if (!frames.ok) {
		return Result.err(bailedAt(`the flame atlas, ${frames.error.toString()}`));
	}
	flame = Billboards.create(frames.value, 1, flameAtlas());
	return Result.ok(null);
}

function billboardValues(color: Rgba, lit: boolean): Vec<float32> {
	let values: Vec<float32> = new Array(BILLBOARD_UNIFORM_LENGTH);
	values[BILLBOARD_COLOR] = color.red;
	values[BILLBOARD_COLOR + 1] = color.green;
	values[BILLBOARD_COLOR + 2] = color.blue;
	values[BILLBOARD_COLOR + 3] = color.alpha;
	values[BILLBOARD_RAMP_LEVELS] = LIGHT_LEVELS;
	if (lit) { values[BILLBOARD_LIGHT] = 1.0; }
	values[BILLBOARD_LIGHT_HEIGHT] = BILLBOARD_LIGHT_AT;
	return values;
}

export function reserveBillboardBlocks(): Result<void, CampfireError> {
	grass.block = try toonBlock(BILLBOARD_UNIFORM_SLOT, billboardValues(GRASS, true));
	flame.block = try toonBlock(BILLBOARD_UNIFORM_SLOT, billboardValues(UNTINTED, false));
	return Result.ok(null);
}

export function addBillboardMaterials(): Result<void, CampfireError> {
	pointSampler = Sampler.create(FilterMode.Nearest, Wrap.Clamp);
	try grass.addOwnMaterial();
	return flame.addOwnMaterial();
}

export function placeBillboards(root: NodeId3D): Result<void, CampfireError> {
	const _grass = try grass.place(root);
	const flameNode = try flame.place(root);
	setName(tree, flameNode, "flame");
	return Result.ok(null);
}

export function flameFrameMeshes(): Vec<MeshId> { return flame.meshes; }

// The billboards are re-made from their CPU copies — instances back into buffers, the kept
// pixels back into textures, the sampler afresh — and the re-made handles are written back into
// the external meshes and materials that hold them. Nothing re-rolls the RNG: the grass and the
// textures were generated once, and a rebuild replays data, not chance.
export function rebuildBillboards(): void {
	grass.destroyHandles();
	flame.destroyHandles();
	pointSampler = pointSampler.released();
	grass.makeHandles();
	flame.makeHandles();
	pointSampler = Sampler.create(FilterMode.Nearest, Wrap.Clamp);
	grass.rebind();
	flame.rebind();
}
