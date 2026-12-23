import { Mat4, Vec3, transformDirection, vec3 } from "../../math/math3d";
import {
	RenderAlignment, RenderMode, RendererModule, SimTarget, SimulationSpace,
	TextureSheetAnimationModule,
} from "../../particles/asset";
import { BATCH, unitDraw } from "../../particles/curve";
import {
	COLOR_A, COLOR_B, COLOR_G, COLOR_R, DRAW_FLIP_U, DRAW_FLIP_V, FRAME, MOVE_X, MOVE_Y, MOVE_Z,
	POS_X, POS_Y, POS_Z, ParticleSystem, ROT_Z, SIZE_X, SIZE_Y,
} from "../../particles/system";
import { VisualRows, visualRows } from "../../particles/visual";
import { drawsVelocity } from "../../particles/simTables";
import { vec4f } from "../../shader/std";
import { AtlasTile } from "../billboard";
import {
	OWN_FLOATS, PARTICLE_INSTANCE_STRIDE, PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriteError,
	finite,
} from "./instance";
import { ParticleWriter3D, drawOrder } from "./order";

// The frames of a texture sheet laid over `t`, left to right then top to bottom.
export function sheetTiles(t: AtlasTile, across: int32, down: int32): Vec<AtlasTile> {
	const du: float32 = (t.u2 - t.u) / (across as float32);
	const dv: float32 = (t.v2 - t.v) / (down as float32);
	let out: Vec<AtlasTile> = [];
	for (let row = 0; row < down; row++) {
		for (let col = 0; col < across; col++) {
			out.push({
				u: t.u + du * (col as float32), v: t.v + dv * (row as float32),
				u2: t.u + du * ((col + 1) as float32), v2: t.v + dv * ((row + 1) as float32),
			});
		}
	}
	return out;
}

export function placed(sys: ParticleSystem, i: int32): Vec3 {
	const cap: int32 = sys.stride;
	const p: Vec3 = vec3(
		sys.data[POS_X * cap + i], sys.data[POS_Y * cap + i], sys.data[POS_Z * cap + i],
	);
	return sys.asset.main.simulationSpace == SimulationSpace.Local ? p * sys.world : p;
}

// Whether `sys` draws at all: false for RenderMode.None, an error for Mesh, and for the point
// program (`visual` false) for anything but a view billboard, which a point cannot orient.
function drawn(sys: ParticleSystem, visual: boolean): Result<boolean, ParticleWriteError> {
	if (sys.simTarget == SimTarget.Gpu) { return Result.err(ParticleWriteError.GpuTarget); }
	return shown(sys, visual);
}

export function shown(sys: ParticleSystem, visual: boolean): Result<boolean, ParticleWriteError> {
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	if (renderer.renderMode == RenderMode.None) { return Result.ok(false); }
	if (renderer.renderMode == RenderMode.Mesh) {
		return Result.err(ParticleWriteError.UnsupportedRenderMode);
	}
	if (!visual
		&& (renderer.renderMode != RenderMode.Billboard
			|| renderer.alignment != RenderAlignment.View)) {
		return Result.err(ParticleWriteError.UnsupportedRenderMode);
	}
	return Result.ok(true);
}

// Writes `sys`'s particles into `out`, drawn first to last, seen from `eye` looking along
// `forward` and moving at `cameraVelocity` (read by cameraVelocityScale). `frames` holds one tile
// per sheet frame. Returns the instance count.
export function writeParticles(
	ref w: ParticleWriter3D, sys: ParticleSystem, frames: Readonly<Span<AtlasTile>>, eye: Vec3,
	forward: Vec3, cameraVelocity: Vec3, out: Span<float32>,
): Result<int32, ParticleWriteError> {
	const visible = drawn(sys, true);
	if (!visible.ok) { return Result.err(visible.error); }
	if (!visible.value) { return Result.ok(0); }
	const sheet: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const wanted: int32 = sheet.enabled ? sheet.numTilesX * sheet.numTilesY : 1;
	if ((frames.length as int32) != wanted) { return Result.err(ParticleWriteError.FrameCount); }
	const stride: int32 = PARTICLE_VISUAL_INSTANCE_STRIDE;
	const ordered = drawOrder(w, sys, eye, forward, stride, out.length as int32);
	if (!ordered.ok) { return Result.err(ordered.error); }
	const count: int32 = ordered.value;
	const cap: int32 = sys.stride;
	const last: int32 = wanted - 1;
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const world: Mat4 = sys.world;
	const moves: boolean = drawsVelocity(sys.asset.renderer);
	const rows: VisualRows = visualRows(
		sys.asset, sys.world, moves, vec4f(0.0, 0.0, 1.0, 1.0), cameraVelocity,
	);
	const mirrors: boolean = rows.shape.z > 0.0 || rows.shape.w > 0.0;
	const varies: boolean = sheet.enabled || mirrors;
	let tile: AtlasTile = frames[0];
	const shared: float32[PARTICLE_VISUAL_INSTANCE_STRIDE - OWN_FLOATS] = [
		rows.look.x, rows.look.y, rows.look.z, rows.look.w, rows.scale.x, rows.scale.y,
		rows.scale.z, rows.scale.w,
		rows.pull.x, rows.pull.y, rows.pull.z, rows.right.x, rows.right.y, rows.right.z, rows.up.x,
		rows.up.y, rows.up.z,
	];
	const posX = sys.data[POS_X * cap..POS_X * cap + count];
	const posY = sys.data[POS_Y * cap..POS_Y * cap + count];
	const posZ = sys.data[POS_Z * cap..POS_Z * cap + count];
	const moveX = sys.data[MOVE_X * cap..MOVE_X * cap + count];
	const moveY = sys.data[MOVE_Y * cap..MOVE_Y * cap + count];
	const moveZ = sys.data[MOVE_Z * cap..MOVE_Z * cap + count];
	const sizeX = sys.data[SIZE_X * cap..SIZE_X * cap + count];
	const sizeY = sys.data[SIZE_Y * cap..SIZE_Y * cap + count];
	const turns = sys.data[ROT_Z * cap..ROT_Z * cap + count];
	const reds = sys.data[COLOR_R * cap..COLOR_R * cap + count];
	const greens = sys.data[COLOR_G * cap..COLOR_G * cap + count];
	const blues = sys.data[COLOR_B * cap..COLOR_B * cap + count];
	const alphas = sys.data[COLOR_A * cap..COLOR_A * cap + count];
	const picked = sys.data[FRAME * cap..FRAME * cap + count];
	for (let first = 0; first < count; first += BATCH) {
		const n: int32 = count - first < BATCH ? count - first : BATCH;
		const slots = w.order[first..first + n];
		const block = out[first * stride..(first + n) * stride];
		for (let k = 0; k < n; k++) {
			const i: int32 = slots[k];
			const at: int32 = k * stride;
			const row = block[at..at + stride];
			const stood: Vec3 = vec3(posX[i], posY[i], posZ[i]);
			const p: Vec3 = local ? stood * world : stood;
			row[0] = p.x;
			row[1] = p.y;
			row[2] = p.z;
			row[3] = sizeX[i];
			row[4] = sizeY[i];
			row[5] = rows.anchor.x;
			row[6] = rows.anchor.y;
			row[7] = turns[i];
			if (varies) {
				let frame: int32 = sheet.enabled ? picked[i] as int32 : 0;
				if (frame > last) { frame = last; }
				const t: AtlasTile = frames[frame];
				const mirrorU: boolean = mirrors &&
					unitDraw(sys.seeds[i], DRAW_FLIP_U) < rows.shape.z;
				const mirrorV: boolean = mirrors &&
					unitDraw(sys.seeds[i], DRAW_FLIP_V) < rows.shape.w;
				tile = {
					u: mirrorU ? t.u2 : t.u, v: mirrorV ? t.v2 : t.v, u2: mirrorU ? t.u : t.u2,
					v2: mirrorV ? t.v : t.v2,
				};
			}
			row[8] = tile.u;
			row[9] = tile.v;
			row[10] = tile.u2;
			row[11] = tile.v2;
			row[12] = reds[i];
			row[13] = greens[i];
			row[14] = blues[i];
			row[15] = alphas[i];
			const went: Vec3 = moves ? vec3(moveX[i], moveY[i], moveZ[i]) : vec3(0.0, 0.0, 0.0);
			const velocity: Vec3 = moves && local ? went.transformDirection(world) : went;
			row[16] = velocity.x;
			row[17] = velocity.y;
			row[18] = velocity.z;
			for (let c = OWN_FLOATS; c < PARTICLE_VISUAL_INSTANCE_STRIDE; c++) {
				row[c] = shared[c - OWN_FLOATS];
			}
		}
		if (!finite(block)) { return Result.err(ParticleWriteError.NonFinite); }
	}
	return Result.ok(count);
}

// The same particles in the same order as `writeParticles`, as Program.Particle instances:
// position, width and colour, with no uv, height, anchor or rotation.
export function writeParticlePoints(
	ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3, out: Span<float32>,
): Result<int32, ParticleWriteError> {
	const visible = drawn(sys, false);
	if (!visible.ok) { return Result.err(visible.error); }
	if (!visible.value) { return Result.ok(0); }
	const stride: int32 = PARTICLE_INSTANCE_STRIDE;
	const ordered = drawOrder(w, sys, eye, forward, stride, out.length as int32);
	if (!ordered.ok) { return Result.err(ordered.error); }
	const count: int32 = ordered.value;
	const cap: int32 = sys.stride;
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const world: Mat4 = sys.world;
	const posX = sys.data[POS_X * cap..POS_X * cap + count];
	const posY = sys.data[POS_Y * cap..POS_Y * cap + count];
	const posZ = sys.data[POS_Z * cap..POS_Z * cap + count];
	const sizeX = sys.data[SIZE_X * cap..SIZE_X * cap + count];
	const reds = sys.data[COLOR_R * cap..COLOR_R * cap + count];
	const greens = sys.data[COLOR_G * cap..COLOR_G * cap + count];
	const blues = sys.data[COLOR_B * cap..COLOR_B * cap + count];
	const alphas = sys.data[COLOR_A * cap..COLOR_A * cap + count];
	for (let first = 0; first < count; first += BATCH) {
		const n: int32 = count - first < BATCH ? count - first : BATCH;
		const slots = w.order[first..first + n];
		const block = out[first * stride..(first + n) * stride];
		for (let k = 0; k < n; k++) {
			const i: int32 = slots[k];
			const at: int32 = k * stride;
			const row = block[at..at + stride];
			const stood: Vec3 = vec3(posX[i], posY[i], posZ[i]);
			const p: Vec3 = local ? stood * world : stood;
			row[0] = p.x;
			row[1] = p.y;
			row[2] = p.z;
			row[3] = sizeX[i];
			row[4] = reds[i];
			row[5] = greens[i];
			row[6] = blues[i];
			row[7] = alphas[i];
		}
		if (!finite(block)) { return Result.err(ParticleWriteError.NonFinite); }
	}
	return Result.ok(count);
}
