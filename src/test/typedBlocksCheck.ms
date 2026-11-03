// The typed decal and line blocks Neon writes through writeBlock: each lands the same floats as
// its float-array form, and a typed write between two draws unbinds the block applied before it.

import { vec3 } from "../math/math3d";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";
import { DecalParams, LineParams } from "../void3d/shader3d";
import { DecalOverlay, DecalError, DecalPass, decalParams, decalBlock } from "../void3d/decal";
import { Graphics3D, lineStyle, lineParams, writeLineBlock } from "../void3d/graphics3d";
import { DECAL_UNIFORM_LENGTH, LINE_UNIFORM_LENGTH } from "../void3d/gpu3d";
import { TypedBlock, UniformBlock } from "../void3d/material";
import { Rgba } from "../void3d/meshData";
import { SlotApply, stillBound } from "../void3d/draw";
import {
	UniformPool, UniformError, reserveBlock, writeBlock, uniformWrites,
} from "../void3d/uniformPool";

function decalOf(overlay: DecalOverlay): DecalParams {
	const params: Result<DecalParams, DecalError> = decalParams(overlay, DecalPass.BeforeToneMap);
	if (params.ok) { return params.value; }
	unreachable;
}

function decalBlockIn(pool: UniformPool): TypedBlock<DecalParams> {
	const reserved: Result<TypedBlock<DecalParams>, UniformError> =
		reserveBlock<DecalParams>(pool, 3);
	if (reserved.ok) { return reserved.value; }
	unreachable;
}

function camera(): Camera3D {
	return {
		position: vec3(1.0, 2.0, 3.0),
		yaw: 0.5,
		pitch: -0.25,
		orientation: null,
		nearPlane: 1.0,
		farPlane: 11.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471976 },
	};
}

test "a typed block write between two draws leaves the earlier apply no longer bound" {
	const pool: UniformPool = UniformPool.withCapacity(32);
	const handle: TypedBlock<DecalParams> = decalBlockIn(pool);
	const block: UniformBlock = handle.block;
	assert writeBlock(pool, handle, decalOf(DecalOverlay.defaults())).ok;
	const applied: SlotApply = {
		block: block, declared: block.length, stamp: 5, writes: uniformWrites(),
	};
	assert applied.stillBound(block, block.length, 5, uniformWrites());
	const tinted: DecalOverlay = {
		...DecalOverlay.defaults(), color: { red: 0.5, green: 0.25, blue: 1.0, alpha: 0.75 },
	};
	assert writeBlock(pool, handle, decalOf(tinted)).ok;
	assert !applied.stillBound(block, block.length, 5, uniformWrites());
	assert pool.values[block.offset] == 0.5 && pool.values[block.offset + 3] == 0.75;
}

test "decalParams as a typed block lands decalBlock's floats and refuses what it refuses" {
	const overlay: DecalOverlay = {
		...DecalOverlay.defaults(), fadeStart: 0.25, fadePower: 2.0, emissive: 0.5,
		gammaCorrect: true, normalFade: true, normalFadeStart: 0.125,
	};
	const pool: UniformPool = UniformPool.withCapacity(32);
	const handle: TypedBlock<DecalParams> = decalBlockIn(pool);
	assert handle.block.length == DECAL_UNIFORM_LENGTH;
	assert writeBlock(pool, handle, decalOf(overlay)).ok;
	const floats: Result<Vec<float32>, DecalError> = decalBlock(overlay, DecalPass.BeforeToneMap);
	if (!floats.ok) { unreachable; }
	for (let i = 0; i < DECAL_UNIFORM_LENGTH; i++) {
		assert pool.values[handle.block.offset + i] == floats.value[i];
	}
	const refused: Result<DecalParams, DecalError> =
		decalParams({ ...overlay, fadePower: 0.0 }, DecalPass.AfterToneMap);
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == DecalError.FadePower; }
}

test "lineParams written as a typed block lands the floats of writeLineBlock" {
	let graphics: Graphics3D = Graphics3D.create();
	assert lineStyle(graphics, 4.0, 0xffffff, 1.0).ok;
	const resolved: Result<CameraView, CameraError> = camera().resolve(320, 180);
	if (!resolved.ok) { unreachable; }
	const color: Rgba = { red: 0.5, green: 0.25, blue: 1.0, alpha: 0.75 };
	const params: LineParams = lineParams(graphics, camera(), resolved.value, color);
	assert params.lineShape.x == 4.0 && params.lineDepth.y == 11.0 && params.lineColor.w == 0.75;
	const pool: UniformPool = UniformPool.withCapacity(32);
	const reserved: Result<TypedBlock<LineParams>, UniformError> = reserveBlock<LineParams>(pool, 3);
	if (!reserved.ok) { unreachable; }
	assert reserved.value.block.length == LINE_UNIFORM_LENGTH;
	assert writeBlock(pool, reserved.value, params).ok;
	let floats: Vec<float32> = new Array(LINE_UNIFORM_LENGTH);
	writeLineBlock(graphics, camera(), resolved.value, color, floats);
	for (let i = 0; i < LINE_UNIFORM_LENGTH; i++) {
		assert pool.values[reserved.value.block.offset + i] == floats[i];
	}
}
