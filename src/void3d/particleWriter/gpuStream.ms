import { Vec3, Vec4 } from "../../math/math3d";
import { DrawContext, MeshId, drawGpuStream, gpuStreamBuffers, reserveStream } from "../draw";
import { ParticleSystem } from "../../particles/system";
import { AtlasTile } from "../billboard";
import { Frustum3D } from "../frustum";
import { ParticleWriteError, streamed, uvRect } from "./instance";

export function planesOf(view: Frustum3D | null): Vec<Vec4> {
	return view === null ? [] : [
		view.left, view.right, view.bottom, view.top, view.nearPlane, view.farPlane,
	];
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser)) {
	import {
		gpuTrailSegments, writeGpuTargetPoints, writeGpuTargetTrails, writeGpuTargetVisuals,
	} from "../../particles/system";

	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3,
		tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		const segments: int32 = gpuTrailSegments(sys);
		if (segments > 0) {
			const _reserved = try streamed(reserveStream(context, mesh, segments));
			const buffers = try streamed(gpuStreamBuffers(context, mesh));
			writeGpuTargetTrails(
				sys, right, up, tile.uvRect(),
				{ instances: buffers.instances, record: buffers.record },
			);
		}
		return streamed(drawGpuStream(context, mesh, segments > 0));
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean,
		eye: Vec3, forward: Vec3, tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		const buffers = try streamed(gpuStreamBuffers(context, mesh));
		const stream = { instances: buffers.instances, record: buffers.record };
		if (visible && visual) {
			writeGpuTargetVisuals(
				sys, eye, forward, tile.uvRect(), cameraVelocity, stream, planesOf(view),
			);
		} else if (visible) {
			writeGpuTargetPoints(sys, eye, forward, stream, planesOf(view));
		}
		return streamed(drawGpuStream(context, mesh, visible));
	}
} else when (webgl2 && !js) {
	import { writeCaptured } from "../../particles/system";

	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3,
		tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean,
		eye: Vec3, forward: Vec3, tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		const buffers = try streamed(gpuStreamBuffers(context, mesh));
		if (visible) {
			writeCaptured(sys, visual, tile.uvRect(), cameraVelocity, buffers.instances);
		}
		return streamed(drawGpuStream(context, mesh, visible));
	}
} else {
	export function writeGpuTrails(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, right: Vec3, up: Vec3,
		tile: AtlasTile,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}

	export function writeGpuStream(
		context: DrawContext, mesh: MeshId, sys: ParticleSystem, visual: boolean, visible: boolean,
		eye: Vec3, forward: Vec3, tile: AtlasTile, cameraVelocity: Vec3, view: Frustum3D | null,
	): Result<int32, ParticleWriteError> {
		return Result.err(ParticleWriteError.GpuTarget);
	}
}
