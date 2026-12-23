import { Vec3, Vec4 } from "../../math/math3d";
import { DrawContext, MeshId, drawGpuStream, gpuStreamBuffers, reserveStream } from "../draw";
import { ParticleSystem } from "../../particles/system";
import { vec4f } from "../../shader/std";
import { AtlasTile } from "../billboard";
import { Frustum3D } from "../frustum";
import { ParticleWriteError } from "./instance";

export function planesOf(view: Frustum3D | null): Vec<Vec4> {
	return view === null ? [] : [view.left, view.right, view.bottom, view.top, view.nearPlane, view.farPlane];
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	import {
		gpuTrailSegments, writeGpuTargetPoints, writeGpuTargetTrails, writeGpuTargetVisuals,
	} from "../../particles/system";

	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3, tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		const segments: int32 = gpuTrailSegments(sys);
		if (segments > 0) {
			if (!reserveStream(context, mesh, segments).ok) { return Result.err(ParticleWriteError.StreamRefused); }
			const buffers = gpuStreamBuffers(context, mesh);
			if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
			writeGpuTargetTrails(
				sys, right, up, vec4f(tile.u, tile.v, tile.u2, tile.v2),
				{ instances: buffers.value.instances, record: buffers.value.record },
			);
		}
		const drawn = drawGpuStream(context, mesh, segments > 0);
		return drawn.ok ? Result.ok(drawn.value) : Result.err(ParticleWriteError.StreamRefused);
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean, eye: Vec3, forward: Vec3,
		tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		const buffers = gpuStreamBuffers(context, mesh);
		if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		const stream = { instances: buffers.value.instances, record: buffers.value.record };
		if (visible && visual) {
			writeGpuTargetVisuals(
				sys, eye, forward, vec4f(tile.u, tile.v, tile.u2, tile.v2), cameraVelocity, stream, planesOf(view),
			);
		} else if (visible) {
			writeGpuTargetPoints(sys, eye, forward, stream, planesOf(view));
		}
		const drawn = drawGpuStream(context, mesh, visible);
		if (!drawn.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		return Result.ok(drawn.value);
	}
} else when (webgl2 && !js) {
	import { writeCaptured } from "../../particles/system";

	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3, tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean, eye: Vec3, forward: Vec3,
		tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		const buffers = gpuStreamBuffers(context, mesh);
		if (!buffers.ok) { return Result.err(ParticleWriteError.StreamRefused); }
		if (visible) {
			writeCaptured(sys, visual, vec4f(tile.u, tile.v, tile.u2, tile.v2), cameraVelocity, buffers.value.instances);
		}
		const drawn = drawGpuStream(context, mesh, visible);
		return drawn.ok ? Result.ok(drawn.value) : Result.err(ParticleWriteError.StreamRefused);
	}
} else {
	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3, tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean, eye: Vec3, forward: Vec3,
		tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}
}
