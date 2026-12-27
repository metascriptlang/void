import { Mat4, vec3 } from "../math/math3d";
import { Mat4x4f, Vec4f, mat4x4f, vec4f } from "../shader/std";
import { Camera3D, ProjectionKind } from "../void3d/camera";
import {
	ChooseBindings, DrawRun, InstanceRow, OcclusionParams, PHASE_EARLY, PHASE_LATE, PYRAMID_LEVELS,
	PyramidCell, PyramidFirstBindings, PyramidNextBindings, RunItem, RunRecord, chooseCs, pyramidFirstCs, pyramidNextCs,
} from "../void3d/occlusion/kernels";
import { firstParams, pyramidLevels, written } from "../void3d/occlusion/levels";

const ZERO: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
const UNIT: Vec4f = vec4f(0.5, 0.5, 0.5, 0.0);
const AWAY: float32 = -99.0;

function noise(i: int32): float32 {
	const n: float64 = Math.sin((i as float64) * 12.9898) * 43758.5453;
	return (n - Math.floor(n)) as float32;
}

function built(depth: Vec<float32>, width: int32, height: int32, sign: float32): PyramidCell[] {
	const levels: Vec<Vec4f> = pyramidLevels(width, height);
	let texels: float32[] = [];
	for (const d of depth) {
		texels.push(d);
		for (let lane = 0; lane < 3; lane++) { texels.push(0.0); }
	}
	let cells: PyramidCell[] = [];
	const last: Vec4f = levels[levels.length - 1];
	for (let i = 0; i <= (last.z as int32); i++) { cells.push({ v: AWAY }); }
	let first: PyramidFirstBindings = {
		params: firstParams(width, height, levels[0], sign),
		depth: { width: width, height: height, texels: texels }, cells: cells,
	};
	for (let y = 0; y < (levels[0].y as int32); y++) {
		for (let x = 0; x < (levels[0].x as int32); x++) {
			pyramidFirstCs({ id: { x: x as uint32, y: y as uint32, z: 0 } }, first);
		}
	}
	let made: PyramidCell[] = first.cells;
	for (let k = 1; k < levels.length; k++) {
		let next: PyramidNextBindings = {
			params: { read: levels[k - 1], write: written(levels[k], sign) }, cells: made,
		};
		for (let y = 0; y < (levels[k].y as int32); y++) {
			for (let x = 0; x < (levels[k].x as int32); x++) {
				pyramidNextCs({ id: { x: x as uint32, y: y as uint32, z: 0 } }, next);
			}
		}
		made = next.cells;
	}
	return made;
}

// The farthest of the texels a cell of a `cells` long side touches, along both sides.
function farthest(
	depth: Vec<float32>, width: int32, height: int32, level: Vec4f, x: int32, y: int32, sign: float32,
): float32 {
	const across: int32 = level.x as int32;
	const down: int32 = level.y as int32;
	let far: float32 = -2.0;
	for (let v = 0; v < height; v++) {
		if ((v + 1) * down <= y * height || v * down >= (y + 1) * height) { continue; }
		for (let u = 0; u < width; u++) {
			if ((u + 1) * across <= x * width || u * across >= (x + 1) * width) { continue; }
			far = Math.max(far, depth[v * width + u] * sign);
		}
	}
	return far;
}

test "every cell of every level holds the farthest depth it touches, whatever the size and either way round" {
	const sizes: Vec<int32> = [1, 1, 7, 5, 64, 64, 100, 33, 129, 1, 3, 90];
	for (let s = 0; s < sizes.length; s += 2) {
		const width: int32 = sizes[s];
		const height: int32 = sizes[s + 1];
		let depth: Vec<float32> = [];
		for (let i = 0; i < width * height; i++) { depth.push(noise(i + s * 1000)); }
		for (const sign of [1.0 as float32, -1.0 as float32]) {
			const cells: PyramidCell[] = built(depth, width, height, sign);
			const levels: Vec<Vec4f> = pyramidLevels(width, height);
			for (const level of levels) {
				for (let y = 0; y < (level.y as int32); y++) {
					for (let x = 0; x < (level.x as int32); x++) {
						const got: float32 = cells[(level.z as int32) + y * (level.x as int32) + x].v;
						assert got == farthest(depth, width, height, level, x, y, sign), `${width} by ${height}, level of ${level.x}, cell ${x},${y}`;
					}
				}
			}
			assert levels[levels.length - 1].x == 1.0 && levels[levels.length - 1].y == 1.0;
		}
	}
}

const WIDTH: int32 = 100;
const HEIGHT: int32 = 60;

function clipOf(m: Mat4): Mat4x4f {
	return mat4x4f(
		vec4f(m.m11, m.m12, m.m13, m.m14), vec4f(m.m21, m.m22, m.m23, m.m24),
		vec4f(m.m31, m.m32, m.m33, m.m34), vec4f(m.m41, m.m42, m.m43, m.m44),
	);
}

function rowAt(x: float32, y: float32, z: float32, size: float32): InstanceRow {
	return {
		a: vec4f(size, 0.0, 0.0, x), b: vec4f(0.0, size, 0.0, y), c: vec4f(0.0, 0.0, size, z),
		d: vec4f(x, y, z, size),
	};
}

function matrixOf(orthographic: boolean, reversed: boolean): Mat4 {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 10.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 40.0,
		projection: orthographic
			? { kind: ProjectionKind.Orthographic, worldPerTexel: 0.14, snap: false }
			: { kind: ProjectionKind.Perspective, fovY: 0.8 },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (!view.ok) { unreachable; }
	return reversed ? view.value.viewProj.withReversedDepth() : view.value.viewProj;
}

// The depth of a wall over the left of the view at z = 0, and nothing right of it or below it.
function wall(m: Mat4, reversed: boolean): Vec<float32> {
	const depth: float32 = m.m43 / m.m44;
	let out: Vec<float32> = [];
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) { out.push(x < WIDTH / 2 && y < HEIGHT * 3 / 4 ? depth : reversed ? 0.0 : 1.0); }
	}
	return out;
}

function choice(rows: InstanceRow[], m: Mat4, depth: Vec<float32>, sign: float32): ChooseBindings {
	const pyramid: Vec<Vec4f> = pyramidLevels(WIDTH, HEIGHT);
	let levels: Vec4f[PYRAMID_LEVELS] = [ZERO];
	for (let k = 0; k < pyramid.length; k++) { levels[k] = pyramid[k]; }
	let items: RunItem[] = [];
	let rejected: RunItem[] = [];
	let output: InstanceRow[] = [];
	const count: int32 = rows.length as int32;
	for (let i = 0; i < count; i++) {
		items.push({ slot: i as uint32, run: 0 });
		rejected.push({ slot: 999, run: 0 });
	}
	for (let i = 0; i < count * 2; i++) { output.push(rowAt(AWAY, AWAY, AWAY, 0.0)); }
	const run: DrawRun = { center: ZERO, half: UNIT, first: 0, count: count as uint32, spareX: 0, spareY: 0 };
	const none: RunRecord =
		{ indexCount: 36, instances: { value: 0 }, firstIndex: 0, baseVertex: 0, firstInstance: 0 };
	const params: OcclusionParams = {
		counts: vec4f(count as float32, 1.0, PHASE_EARLY, 0.0),
		depth: vec4f(sign, pyramid.length as float32, 0.0, 0.0), toClip: clipOf(m), levels: levels,
	};
	return {
		params: params, items: items, rows: rows, runs: [run], output: output,
		cells: built(depth, WIDTH, HEIGHT, sign), rejected: rejected, tally: [{ v: { value: 0 } }],
		records: [none, none],
	};
}

function dispatch(ref b: ChooseBindings, count: int32): void {
	for (let i = 0; i < (count + 63) / 64 * 64; i++) {
		chooseCs({ id: { x: i as uint32, y: 0, z: 0 } }, b);
	}
}

// Whether each pixel the box may touch shows something nearer than all of the box: sampled at its
// corners, whose hull holds it, and widened to whole pixels. With `room`, whether so does each pixel
// of the cells the kernel reads for it, two a side and none twice as long as the box, which must show
// in the view: one that does not is the frustum's to leave out.
function covered(
	row: InstanceRow, m: Mat4, depth: Vec<float32>, sign: float32, reversed: boolean, room: boolean,
): boolean {
	let left: float32 = 9.0e9;
	let right: float32 = -9.0e9;
	let top: float32 = 9.0e9;
	let bottom: float32 = -9.0e9;
	let near: float32 = 9.0e9;
	const s: float32 = row.d.w * 0.5;
	for (let i = 0; i < 8; i++) {
		const x: float32 = row.d.x + ((i & 1) == 0 ? -s : s);
		const y: float32 = row.d.y + ((i & 2) == 0 ? -s : s);
		const z: float32 = row.d.z + ((i & 4) == 0 ? -s : s);
		const w: float32 = x * m.m14 + y * m.m24 + z * m.m34 + m.m44;
		const deep: float32 = x * m.m13 + y * m.m23 + z * m.m33 + m.m43;
		if (w <= 0.0 || (reversed ? w - deep : deep) <= 0.0) { return false; }
		const u: float32 = ((x * m.m11 + y * m.m21 + z * m.m31 + m.m41) / w * 0.5 + 0.5) *
			(WIDTH as float32);
		const v: float32 = (0.5 - (x * m.m12 + y * m.m22 + z * m.m32 + m.m42) / w * 0.5) *
			(HEIGHT as float32);
		left = Math.min(left, u);
		right = Math.max(right, u);
		top = Math.min(top, v);
		bottom = Math.max(bottom, v);
		near = Math.min(near, deep / w * sign);
	}
	if (room) {
		if (left >= (WIDTH as float32) || right <= 0.0 || top >= (HEIGHT as float32) || bottom <= 0.0) { return false; }
		const finest: Vec4f = pyramidLevels(WIDTH, HEIGHT)[0];
		const across: float32 = (WIDTH as float32) / finest.x;
		const down: float32 = (HEIGHT as float32) / finest.y;
		const longest: float32 = Math.max((right - left) / across, (bottom - top) / down);
		const cell: float32 = 2.0 * Math.max(longest, 1.0 as float32);
		right = left + 2.0 * cell * across + 1.0;
		left -= cell * across + 1.0;
		bottom = top + 2.0 * cell * down + 1.0;
		top -= cell * down + 1.0;
	}
	for (let v = 0; v < HEIGHT; v++) {
		for (let u = 0; u < WIDTH; u++) {
			if ((u + 1) as float32 <= left || u as float32 >= right) { continue; }
			if ((v + 1) as float32 <= top || v as float32 >= bottom) { continue; }
			if (depth[v * WIDTH + u] * sign >= near) { return false; }
		}
	}
	return true;
}

test "a box is turned down only where every pixel under it shows something nearer, in every kind of view" {
	let rows: InstanceRow[] = [];
	for (let i = 0; i < 400; i++) {
		rows.push(rowAt(noise(i) * 14.0 - 7.0, noise(i + 1000) * 10.0 - 5.0, noise(i + 2000) * 40.0 - 28.0,
			0.05 + noise(i + 3000) * noise(i + 4000) * 3.0));
	}
	rows.push(rowAt(0.0, 0.0, 9.6, 0.4));
	rows.push(rowAt(-1.0, 0.0, 9.45, 0.2));
	rows.push(rowAt(0.0, 0.0, 14.0, 1.0));
	rows.push(rowAt(-40.0, 0.0, -10.0, 100.0));
	rows.push(rowAt(-1.5, 0.0, 0.2, 0.1));
	rows.push(rowAt(-1.5, 0.0, -3.0, 0.5));
	for (const reversed of [false, true]) {
		for (const orthographic of [false, true]) {
			const m: Mat4 = matrixOf(orthographic, reversed);
			const sign: float32 = reversed ? -1.0 : 1.0;
			const depth: Vec<float32> = wall(m, reversed);
			let b: ChooseBindings = choice(rows, m, depth, sign);
			dispatch(b, rows.length as int32);
			const refused: int32 = b.tally[0].v.value as int32;
			const kept: int32 = b.records[0].instances.value as int32;
			assert refused + kept == rows.length as int32;
			for (let r = 0; r < refused; r++) {
				const row: InstanceRow = rows[b.rejected[r].slot];
				assert covered(row, m, depth, sign, reversed, false), `reversed ${reversed}, orthographic ${orthographic}: the box at ${row.d.x}, ${row.d.y}, ${row.d.z} of ${row.d.w} shows`;
			}
			let sure: int32 = 0;
			let next: int32 = 0;
			for (let i = 0; i < rows.length; i++) {
				const refusedIt: boolean = next < refused && b.rejected[next].slot == i as uint32;
				if (refusedIt) { next++; }
				if (!covered(rows[i], m, depth, sign, reversed, true)) { continue; }
				sure++;
				assert refusedIt, `reversed ${reversed}, orthographic ${orthographic}: the hidden box at ${rows[i].d.x}, ${rows[i].d.y}, ${rows[i].d.z} of ${rows[i].d.w} is kept`;
			}
			assert sure > 20, `${sure} boxes are hidden with room to spare`;
			assert next == refused;
		}
	}
}

test "the late pass draws, behind the early rows, what the early one turned down and this frame shows" {
	const m: Mat4 = matrixOf(false, false);
	const rows: InstanceRow[] = [
		rowAt(-1.5, 0.0, -3.0, 0.5), rowAt(1.5, 0.0, -3.0, 0.5), rowAt(-1.5, 1.0, -4.0, 0.5),
	];
	let b: ChooseBindings = choice(rows, m, wall(m, false), 1.0);
	dispatch(b, 3);
	assert b.records[0].instances.value == 1 && b.output[0].d.x == 1.5;
	assert b.tally[0].v.value == 2 && b.records[1].instances.value == 0;
	let clear: Vec<float32> = [];
	for (let i = 0; i < WIDTH * HEIGHT; i++) { clear.push(1.0); }
	b.cells = built(clear, WIDTH, HEIGHT, 1.0);
	b.items = [b.rejected[0], b.rejected[1], b.rejected[2]];
	b.params.counts = vec4f(3.0, 1.0, PHASE_LATE, 0.0);
	dispatch(b, 3);
	assert b.records[1].instances.value == 2 && b.records[0].instances.value == 1;
	assert b.output[3].d.z == -3.0 && b.output[4].d.z == -4.0 && b.output[5].d.x == AWAY;
	assert b.tally[0].v.value == 2;
}

test "with no pyramid yet the early pass draws everything" {
	const m: Mat4 = matrixOf(false, false);
	let b: ChooseBindings = choice([rowAt(-1.5, 0.0, -3.0, 0.5)], m, wall(m, false), 1.0);
	b.params.depth = vec4f(1.0, 0.0, 0.0, 0.0);
	dispatch(b, 1);
	assert b.records[0].instances.value == 1 && b.tally[0].v.value == 0;
}
