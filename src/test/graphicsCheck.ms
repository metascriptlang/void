import { NodeRef, GraphicsMesh, Scene2D, clear } from "../void2d/node";
import "../void2d/scene";
import { arcSegs, circleSegs } from "../void2d/graphics/points";
import {
	fillTriangle,
	fillRect,
	fillConvex,
	fillPolygon,
	fillContours,
	fillBoundary,
	ResolvedFill,
	fillCircle,
	fillEllipse,
	fillPie,
	fillRing,
	fillRoundedRect,
	fillTexRect,
	fillTexPolygon,
	strokeLine,
	strokePoly,
	strokeRect,
	quadBezier,
	cubicBezier,
	setAntialias,
} from "../void2d/graphics";
import {
	Vec2, Transform2D, vec2, rgba, tile, sub, trs2d,
} from "../void2d/types";
import { FillRule, FillTessellation, tessellateFill } from "../void2d/fillTessellator";
import { EDGE_FLOATS, EDGE_SHIFT, EDGE_LIMIT_BEFORE, EDGE_LIMIT_AFTER } from "../void2d/draw";
import {
	approx, approxRel, drawnColumn, fakeTexture, meshHasVert, meshHasVertUV, meshTriArea,
} from "./helpers";
import { NO_VIEW } from "../gpu/handles";

const QUARTER: float32 = 1.5707963;
const FULL_TURN: float32 = 6.2831853;
const PI_AREA_R10: float32 = 314.159;
const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));

function geometry(g: NodeRef): GraphicsMesh { return g.scene.meshes[g.scene.payloads[g.id.index]]; }
function drawn(g: NodeRef): float32[] { return drawnColumn(geometry(g).mesh, geometry(g).indices, 8); }
function drawnEdges(g: NodeRef): float32[] {
	return drawnColumn(geometry(g).edges, geometry(g).indices, EDGE_FLOATS);
}
function body(): NodeRef { return s.graphics().setAntialias(false); }

test "fillTriangle emits one triangle of 8-float verts" {
	const g = body()
		.fillTriangle(vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(0.0, 10.0), rgba(1.0, 0.0, 0.0, 1.0));
	assert (drawn(g).length as int32) === 24;
	assert geometry(g).stale;
	assert approx(drawn(g)[0], 0.0);
	assert approx(drawn(g)[1], 0.0);
	assert approx(drawn(g)[4], 1.0);
	assert approx(drawn(g)[5], 0.0);
	assert approx(drawn(g)[7], 1.0);
	assert approxRel(meshTriArea(drawn(g)), 50.0, 0.1);
}

test "fillRect emits two triangles covering the rect" {
	const g = body().fillRect(2.0, 3.0, 10.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 48;
	assert meshHasVert(drawn(g), 2.0, 3.0);
	assert meshHasVert(drawn(g), 12.0, 8.0);
	assert approxRel(meshTriArea(drawn(g)), 50.0, 0.1);
}

test "fillConvex fans n-2 triangles" {
	const pts: Vec2[] =
		[vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(12.0, 8.0), vec2(5.0, 12.0), vec2(-2.0, 8.0)];
	const g = body().fillConvex(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 72;
}

test "fillPolygon square matches shoelace area" {
	const pts: Vec2[] = [vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(10.0, 10.0), vec2(0.0, 10.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 48;
	assert approxRel(meshTriArea(drawn(g)), 100.0, 0.1);
}

test "fillPolygon concave arrow ear-clips without overlap" {
	const pts: Vec2[] =
		[vec2(0.0, 32.0), vec2(48.0, 32.0), vec2(48.0, 6.0), vec2(95.0, 52.0), vec2(48.0, 98.0),
			vec2(48.0, 72.0), vec2(0.0, 72.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 120;
	assert approxRel(meshTriArea(drawn(g)), 4082.0, 0.5);
}

test "fillPolygon closed outline repeating its first point fills the whole square" {
	const pts: Vec2[] =
		[vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(10.0, 10.0), vec2(0.0, 10.0), vec2(0.0, 0.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 48;
	assert approxRel(meshTriArea(drawn(g)), 100.0, 0.1);
}

test "fillPolygon concave arrow with a repeated joint and a collinear point fills it whole" {
	const pts: Vec2[] =
		[vec2(0.0, 32.0), vec2(24.0, 32.0), vec2(48.0, 32.0), vec2(48.0, 6.0), vec2(48.0, 6.0),
			vec2(95.0, 52.0), vec2(48.0, 98.0), vec2(48.0, 72.0), vec2(0.0, 72.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 144;
	assert approxRel(meshTriArea(drawn(g)), 4082.0, 0.5);
}

test "fillPolygon outline crossing itself next to a vertex fills its odd-winding region" {
	const pts: Vec2[] =
		[vec2(20.0, 30.0), vec2(60.0, 10.0), vec2(20.0, 0.0), vec2(20.0, 50.0), vec2(40.0, 10.0),
			vec2(40.0, 30.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 168;
	assert approxRel(meshTriArea(drawn(g)), 733.33, 0.1);
}

test "fillPolygon outline crossing itself across the shape fills both loops" {
	const pts: Vec2[] =
		[vec2(60.0, 0.0), vec2(50.0, 10.0), vec2(60.0, 40.0), vec2(20.0, 30.0), vec2(10.0, 60.0),
			vec2(0.0, 40.0), vec2(20.0, 30.0)];
	const g = body().fillPolygon(pts, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 72;
	assert approxRel(meshTriArea(drawn(g)), 850.0, 0.1);
}

function triangleCount(g: NodeRef): int32 { return (drawn(g).length as int32) / 24; }

function scaled(xy: float32[], k: float32): Vec2[] {
	const out: Vec2[] = [];
	for (let i: int32 = 0; i + 1 < (xy.length as int32); i = i + 2) {
		out.push(vec2(xy[i] * k, xy[i + 1] * k));
	}
	return out;
}

function fillArea(fill: FillTessellation): float32 {
	let total: float32 = 0.0;
	for (let i: int32 = 0; i + 2 < (fill.triangles.length as int32); i = i + 3) {
		const a: Vec2 = fill.positions[fill.triangles[i]];
		const b: Vec2 = fill.positions[fill.triangles[i + 1]];
		const c: Vec2 = fill.positions[fill.triangles[i + 2]];
		const cr: float32 = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
		total = total + (cr < 0.0 ? -cr : cr) * 0.5;
	}
	return total;
}

const PENTAGRAM: float32[] = [
	50.0, 0.0, 79.3893, 90.4508, 2.4472, 34.5492, 97.5528, 34.5492, 20.6107, 90.4508,
];

test "fillPolygon pentagram leaves its centre empty under the default even-odd rule" {
	const g = body().fillPolygon(scaled(PENTAGRAM, 1.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 1939.18, 0.1);
}

test "fillPolygon pentagram fills its centre under the non-zero rule" {
	const g = body().fillPolygon(scaled(PENTAGRAM, 1.0), rgba(1.0, 1.0, 1.0, 1.0),
		FillRule.NonZero);
	assert approxRel(meshTriArea(drawn(g)), 2806.42, 0.1);
}

test "fillPolygon bowtie fills both lobes under either rule" {
	const bowtie: float32[] = [0.0, 0.0, 2.0, 2.0, 2.0, 0.0, 0.0, 2.0];
	const evenOdd = body().fillPolygon(scaled(bowtie, 10.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(evenOdd)), 200.0, 0.1);
	const nonZero = body().fillPolygon(scaled(bowtie, 10.0), rgba(1.0, 1.0, 1.0, 1.0),
		FillRule.NonZero);
	assert approxRel(meshTriArea(drawn(nonZero)), 200.0, 0.1);
}

test "fillPolygon antialiased pentagram fringes and fills without aborting" {
	const g = s.graphics().fillPolygon(scaled(PENTAGRAM, 1.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert geometry(g).fringed;
	assert approxRel(meshTriArea(drawn(g)), 1939.18, 0.1);
}

test "lyon test_auto_intersection_type1 and type2 cut two triangles at the crossing" {
	const type1: float32[] = [0.0, 0.0, 2.0, 1.0, 0.0, 2.0, 2.0, 3.0];
	const a = body().fillPolygon(scaled(type1, 10.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert triangleCount(a) === 2;
	assert approxRel(meshTriArea(drawn(a)), 200.0, 0.1);
	const type2: float32[] = [0.0, 0.0, 2.0, 3.0, 2.0, 1.0, 0.0, 2.0];
	const b = body().fillPolygon(scaled(type2, 10.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert triangleCount(b) === 2;
	assert approxRel(meshTriArea(drawn(b)), 200.0, 0.1);
}

test "lyon test_auto_intersection_multi fills the symmetric difference or the union" {
	const pts: Vec2[] = scaled([
		20.0, 20.0, 60.0, 20.0, 60.0, 60.0, 20.0, 60.0,
		40.0, 10.0, 70.0, 40.0, 40.0, 70.0, 10.0, 40.0,
	], 1.0);
	const evenOdd = tessellateFill(pts, [4, 8], FillRule.EvenOdd);
	assert (evenOdd.triangles.length as int32) === 8 * 3;
	assert approxRel(fillArea(evenOdd), 600.0, 0.1);
	assert approxRel(fillArea(tessellateFill(pts, [4, 8], FillRule.NonZero)), 2000.0, 0.1);
}

test "lyon test_overlapping_with_intersection cancels the edge drawn back over itself" {
	const pts: float32[] = [2.0, -1.0, 2.0, -3.0, 3.0, -2.0, 1.0, -2.0, 2.0, -3.0];
	const g = body().fillPolygon(scaled(pts, 10.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 100.0, 0.1);
}

test "lyon test_coincident_simple_1 fills two triangles meeting at a repeated point" {
	const pts: float32[] = [0.0, 0.0, 1.0, 1.0, 0.0, 2.0, 2.0, 2.0, 1.0, 1.0, 2.0, 0.0];
	const g = body().fillPolygon(scaled(pts, 10.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 200.0, 0.1);
}

test "lyon test_point_on_edge_right splits the edge a vertex lies on" {
	const pts: float32[] = [0.0, 0.0, 0.0, 100.0, 50.0, 100.0, 0.0, 50.0, -50.0, 100.0];
	const g = body().fillPolygon(scaled(pts, 1.0), rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 2500.0, 0.1);
}

test "lyon test_identical_squares is empty under even-odd and one square under non-zero" {
	const square: float32[] = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0];
	const pts: Vec2[] = scaled([...square, ...square], 10.0);
	assert fillArea(tessellateFill(pts, [4, 8], FillRule.EvenOdd)) < 0.001;
	assert approxRel(fillArea(tessellateFill(pts, [4, 8], FillRule.NonZero)), 100.0, 0.1);
}

test "lyon test_degenerate_same_position and back_along_previous_edge cover nothing" {
	const same: Vec2[] = scaled([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], 1.0);
	assert (tessellateFill(same, [5], FillRule.EvenOdd).triangles.length as int32) === 0;
	const back: Vec2[] = scaled([0.0, 0.0, 1.0, 1.0, 0.8, 0.8, 1.5, 1.5], 10.0);
	assert fillArea(tessellateFill(back, [4], FillRule.EvenOdd)) < 0.001;
	assert fillArea(tessellateFill(back, [4], FillRule.NonZero)) < 0.001;
}

test "fillPolygon degenerate input emits nothing" {
	const two: Vec2[] = [vec2(0.0, 0.0), vec2(10.0, 0.0)];
	const g = s.graphics().fillPolygon(two, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 0;
	const none: Vec2[] = [];
	const g2 = s.graphics().fillPolygon(none, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g2).length as int32) === 0;
}

test "fillCircle area approximates pi r squared" {
	const g = body().fillCircle(0.0, 0.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 22 * 24;
	assert approxRel(meshTriArea(drawn(g)), PI_AREA_R10, 5.0);
}

function chordDistance(this p: Vec2, a: Vec2, b: Vec2): float64 {
	const dx: float64 = (b.x as float64) - a.x;
	const dy: float64 = (b.y as float64) - a.y;
	const px: float64 = (p.x as float64) - a.x;
	const py: float64 = (p.y as float64) - a.y;
	const lengthSquared = dx * dx + dy * dy;
	const t = lengthSquared > 0.0
		? Math.max(0.0, Math.min(1.0, (px * dx + py * dy) / lengthSquared))
		: 0.0;
	return Math.hypot(px - t * dx, py - t * dy);
}

test "fillCircle r128 emits 80 chords, a tenth of a pixel from the arc at most, under CPU device maps" {
	const g = body().fillCircle(0.0, 0.0, 128.0, rgba(1.0, 1.0, 1.0, 1.0));
	const mesh = drawn(g);
	assert (mesh.length as int32) === 78 * 24;
	assert !geometry(g).fringed;
	const boundary: Vec2[] = [vec2(mesh[0], mesh[1]), vec2(mesh[8], mesh[9])];
	for (let at: int32 = 0; at < (mesh.length as int32); at += 24) {
		assert mesh[at] === boundary[0].x;
		assert mesh[at + 1] === boundary[0].y;
		assert mesh[at + 8] === boundary[(boundary.length as int32) - 1].x;
		assert mesh[at + 9] === boundary[(boundary.length as int32) - 1].y;
		boundary.push(vec2(mesh[at + 16], mesh[at + 17]));
	}
	assert (boundary.length as int32) === 80;
	const localSagitta = 128.0 * (1.0 - Math.cos(Math.PI / 80.0));
	assert localSagitta <= 0.1;
	const rotation: float32 = (Math.PI / 9.0) as float32;
	const maps: Transform2D[] = [
		trs2d(0.0, 0.0, 0.0, 1.0, 1.0),
		trs2d(0.0, 0.0, rotation, 1.0, 1.0),
		trs2d(0.0, 0.0, 0.0, 2.0, 2.0),
		trs2d(0.0, 0.0, rotation, 2.0, 2.0),
		trs2d(0.0, 0.0, 0.0, 8.0, 8.0),
		trs2d(0.0, 0.0, rotation, 8.0, 8.0),
		{ a: 4.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 },
		{ a: 1.0, b: 0.0, c: 1.0, d: 1.0, tx: 0.0, ty: 0.0 },
	];
	const sigmaMax: float64[] = [
		1.0, 1.0, 2.0, 2.0, 8.0, 8.0, 4.0, (1.0 + Math.sqrt(5.0)) / 2.0,
	];
	const dpis: float32[] = [1.0, 1.25, 1.5];
	for (const dpi of dpis) {
		let unrotated: float64 = 0.0;
		for (let m: int32 = 0; m < (maps.length as int32); m++) {
			const deviceMap = trs2d(0.0, 0.0, 0.0, dpi, dpi) * maps[m];
			let maximum: float64 = 0.0;
			for (let i: int32 = 0; i < (boundary.length as int32); i++) {
				const a = boundary[i];
				const b = boundary[(i + 1) % (boundary.length as int32)];
				const start = Math.atan2(a.y, a.x);
				let sweep = Math.atan2(b.y, b.x) - start;
				if (sweep <= 0.0) { sweep += 2.0 * Math.PI; }
				const angle = start + sweep * 0.5;
				const midpoint = vec2(
					(128.0 * Math.cos(angle)) as float32,
					(128.0 * Math.sin(angle)) as float32,
				) * deviceMap;
				maximum = Math.max(maximum,
					midpoint.chordDistance(a * deviceMap, b * deviceMap));
			}
			const bound = dpi * sigmaMax[m] * localSagitta;
			console.log(`circle baseline dpi=${dpi} map=${m} max=${maximum}` +
				` bound=${bound}`);
			assert maximum > 0.0 && maximum <= bound + 0.001;
			if (m < 6) {
				assert Math.abs(maximum - bound) < 0.001;
				if (m % 2 == 0) { unrotated = maximum; }
				else { assert Math.abs(maximum - unrotated) < 0.001; }
			}
		}
	}
}

test "a chord of a circle, a pie or a corner stays a tenth of a pixel from its arc at any radius" {
	const radii: float32[] = [0.4, 1.0, 2.0, 16.0, 75.0, 500.0, 4000.0];
	const sweeps: float32[] = [FULL_TURN, FULL_TURN * 0.25, -4.0, 0.2];
	for (const r of radii) {
		assert arcSegs(r, FULL_TURN) === circleSegs(r);
		for (const sweep of sweeps) {
			const half: float64 = Math.abs(sweep) / (arcSegs(r, sweep) as float64) * 0.5;
			assert r * (1.0 - Math.cos(half)) <= 0.1;
		}
	}
	assert circleSegs(1.0e30) === 4 * 2275 && arcSegs(5.0, 0.0) === 1;
}

test "fillEllipse area approximates pi rx ry" {
	const g = s.graphics().fillEllipse(0.0, 0.0, 10.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) > 0;
	assert ((drawn(g).length as int32) % 24) === 0;
	assert approxRel(meshTriArea(drawn(g)), 157.08, 5.0);
}

test "fillPie quarter slice area" {
	const g = s.graphics().fillPie(0.0, 0.0, 10.0, 0.0, QUARTER, rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 78.54, 5.0);
	assert meshHasVert(drawn(g), 0.0, 0.0);
}

test "fillRing annulus area" {
	const TAU: float32 = 6.2831853;
	const g = s.graphics().fillRing(0.0, 0.0, 10.0, 5.0, 0.0, TAU, rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 235.62, 5.0);
}

test "fillRoundedRect zero radius falls back to rect" {
	const g = body().fillRoundedRect(0.0, 0.0, 20.0, 10.0, 0.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 48;
	assert approxRel(meshTriArea(drawn(g)), 200.0, 0.1);
}

test "fillRoundedRect clamps radius to half min side" {
	const g = s.graphics().fillRoundedRect(0.0, 0.0, 20.0, 20.0, 100.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), PI_AREA_R10, 5.0);
}

test "fillTexRect writes tile UVs and view" {
	const t = tile(fakeTexture(7), 64.0, 64.0).sub(16.0, 16.0, 32.0, 32.0);
	const g = body().fillTexRect(t, 0.0, 0.0, 32.0, 32.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert geometry(g).source.view() === (7 as uint32);
	assert (drawn(g).length as int32) === 48;
	assert meshHasVertUV(drawn(g), 0.0, 0.0, 0.25, 0.25);
	assert meshHasVertUV(drawn(g), 32.0, 32.0, 0.75, 0.75);
}

test "fillTexPolygon maps UVs from origin over tile size" {
	const t = tile(fakeTexture(9), 64.0, 64.0);
	const pts: Vec2[] = [vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(10.0, 10.0), vec2(0.0, 10.0)];
	const g = s.graphics().fillTexPolygon(t, pts, 0.0, 0.0, 10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert geometry(g).source.view() === (9 as uint32);
	assert meshHasVertUV(drawn(g), 0.0, 0.0, 0.0, 0.0);
	assert meshHasVertUV(drawn(g), 10.0, 10.0, 1.0, 1.0);
}

test "clear resets mesh and view" {
	const g = s.graphics().fillRect(0.0, 0.0, 5.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0));
	g.clear();
	assert (drawn(g).length as int32) === 0;
	assert geometry(g).source.view() === NO_VIEW;
	assert geometry(g).stale;
}

test "strokeLine extrudes width perpendicular" {
	const g = body()
		.strokeLine(vec2(0.0, 0.0), vec2(10.0, 0.0), 4.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 48;
	assert meshHasVert(drawn(g), 0.0, 2.0);
	assert meshHasVert(drawn(g), 10.0, 2.0);
	assert meshHasVert(drawn(g), 10.0, -2.0);
	assert meshHasVert(drawn(g), 0.0, -2.0);
}

test "strokeLine degenerate emits nothing" {
	const g = s.graphics()
		.strokeLine(vec2(5.0, 5.0), vec2(5.0, 5.0), 4.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 0;
}

test "strokePoly open emits segment quads" {
	const pts: Vec2[] = [vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(10.0, 10.0)];
	const g = body().strokePoly(pts, 2.0, rgba(1.0, 1.0, 1.0, 1.0), false);
	assert (drawn(g).length as int32) === 96;
}

test "strokePoly closed square miters right-angle corner" {
	const pts: Vec2[] = [vec2(0.0, 0.0), vec2(10.0, 0.0), vec2(10.0, 10.0), vec2(0.0, 10.0)];
	const g = body().strokePoly(pts, 2.0, rgba(1.0, 1.0, 1.0, 1.0), true);
	assert (drawn(g).length as int32) === 192;
	assert meshHasVert(drawn(g), 1.0, 1.0);
	assert meshHasVert(drawn(g), -1.0, -1.0);
}

test "strokeRect equals closed strokePoly" {
	const g = body().strokeRect(0.0, 0.0, 10.0, 10.0, 2.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 192;
}

test "an antialiased fill adds one zero-area fringe quad per edge" {
	const g = s.graphics().fillRect(2.0, 3.0, 10.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === (6 + 4 * 6) * 8;
	assert (drawnEdges(g).length as int32) === (6 + 4 * 6) * EDGE_FLOATS;
	assert geometry(g).fringed;
	assert approxRel(meshTriArea(drawn(g)), 50.0, 0.1);
}

function edgeLimits(g: NodeRef): float32[] {
	const edges = drawnEdges(g);
	const out: float32[] = [];
	for (let e: int32 = 0; e < (edges.length as int32); e = e + EDGE_FLOATS) {
		out.push(edges[e + EDGE_LIMIT_BEFORE]);
		out.push(edges[e + EDGE_LIMIT_AFTER]);
	}
	return out;
}

function hasLimit(limits: Readonly<Span<float32>>, want: float32): boolean {
	for (const limit of limits) { if (approx(limit, want)) { return true; } }
	return false;
}

test "each edge's inset limit is half the fill's extent along that edge's normal" {
	const strip = s.graphics().fillRect(0.0, 0.0, 100.0, 0.25, rgba(1.0, 1.0, 1.0, 1.0));
	const across = edgeLimits(strip);
	for (const limit of across) { assert approx(limit, 0.125) || approx(limit, 50.0); }
	assert hasLimit(across, 0.125) && hasLimit(across, 50.0);
	const ring = s.graphics().fillRing(0.0, 0.0, 10.0, 9.5, 0.0, FULL_TURN, rgba(1.0, 1.0, 1.0, 1.0));
	for (const limit of edgeLimits(ring)) { assert limit > 0.24 && limit <= 0.25; }
}

test "a disc's and a triangle's inset limits are their inradius, where their insets meet" {
	const disc = s.graphics().fillCircle(0.0, 0.0, 0.4, rgba(1.0, 1.0, 1.0, 1.0));
	for (const limit of edgeLimits(disc)) { assert approx(limit, 0.3696); }
	const tri = s.graphics()
		.fillTriangle(vec2(0.0, 0.0), vec2(4.0, 0.0), vec2(0.0, 3.0), rgba(1.0, 1.0, 1.0, 1.0));
	for (const limit of edgeLimits(tri)) { assert approx(limit, 1.0); }
}

test "clear drops the edge column with the mesh" {
	const g = s.graphics().fillRect(0.0, 0.0, 5.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0));
	g.clear();
	assert (drawnEdges(g).length as int32) === 0;
	assert !geometry(g).fringed;
}

test "a full-turn ring fringes its hole, not a seam between its ends" {
	const plain = body().fillRing(0.0, 0.0, 10.0, 5.0, 0.0, FULL_TURN, rgba(1.0, 1.0, 1.0, 1.0));
	const g = s.graphics().fillRing(0.0, 0.0, 10.0, 5.0, 0.0, FULL_TURN, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 3 * (drawn(plain).length as int32);
}

test "a full-turn pie is a circle" {
	const pie = s.graphics().fillPie(0.0, 0.0, 10.0, 0.0, FULL_TURN, rgba(1.0, 1.0, 1.0, 1.0));
	const circle = s.graphics().fillCircle(0.0, 0.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(pie).length as int32) === (drawn(circle).length as int32);
}

test "a pie of no angle draws nothing" {
	const g = s.graphics().fillPie(0.0, 0.0, 10.0, 1.0, 0.0, rgba(1.0, 1.0, 1.0, 1.0));
	assert (drawn(g).length as int32) === 0;
}

function storedVertices(g: NodeRef): int32 { return (geometry(g).mesh.length as int32) / 8; }

test "a shape stores each corner once inside its edge and once outside, however many triangles name it" {
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	const star: Vec2[] = [
		vec2(350.0, 100.0), vec2(370.0, 160.0), vec2(430.0, 160.0), vec2(380.0, 200.0), vec2(400.0, 260.0),
		vec2(350.0, 220.0), vec2(300.0, 260.0), vec2(320.0, 200.0), vec2(270.0, 160.0), vec2(330.0, 160.0),
	];
	const filled = s.graphics().fillPolygon(star, white);
	assert storedVertices(filled) == 20;
	assert (geometry(filled).indices.length as int32) == 8 * 3 + 10 * 6;
	assert (geometry(filled).edges.length as int32) == 20 * EDGE_FLOATS;
	assert storedVertices(body().fillPolygon(star, white)) == 10;
	assert storedVertices(s.graphics().strokePoly(star, 4.0, white, true)) == 40;
	assert storedVertices(s.graphics().strokePoly(star, 4.0, white, false)) == 40;
}

test "shapes on one node keep their own vertices, and clear drops them all" {
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	const g = body().fillRect(0.0, 0.0, 10.0, 10.0, white).fillRect(0.0, 0.0, 10.0, 10.0, white);
	assert storedVertices(g) == 8 && (geometry(g).indices.length as int32) == 12;
	g.clear();
	assert storedVertices(g) == 0 && (geometry(g).indices.length as int32) == 0;
}

test "quadBezier hits endpoints and midpoint" {
	const pts = quadBezier(vec2(0.0, 0.0), vec2(5.0, 10.0), vec2(10.0, 0.0), 2);
	assert (pts.length as int32) === 3;
	assert approx(pts[0].x, 0.0);
	assert approx(pts[0].y, 0.0);
	assert approx(pts[1].x, 5.0);
	assert approx(pts[1].y, 5.0);
	assert approx(pts[2].x, 10.0);
	assert approx(pts[2].y, 0.0);
}

test "quadBezier current emitted finite-chord midpoint distance baseline" {
	const counts: int32[] = [2, 3, 4, 8];
	for (const segments of counts) {
		const pts = quadBezier(
			vec2(0.0, 0.0), vec2(5.0, 10.0), vec2(10.0, 0.0), segments,
		);
		assert (pts.length as int32) === segments + 1;
		let maximum: float64 = 0.0;
		for (let i: int32 = 0; i < segments; i++) {
			const t = ((i as float64) + 0.5) / (segments as float64);
			const midpoint = vec2(
				(10.0 * t) as float32, (20.0 * t * (1.0 - t)) as float32,
			);
			maximum = Math.max(maximum, midpoint.chordDistance(pts[i], pts[i + 1]));
		}
		const n = segments as float64;
		const verticalDistance = 5.0 / (n * n);
		const expected = segments % 2 == 0
			? verticalDistance / Math.sqrt(1.0 + (2.0 / n) * (2.0 / n))
			: verticalDistance;
		console.log(`quadratic baseline N=${segments} max=${maximum}` +
			` expected=${expected}`);
		assert maximum > 0.0 && Math.abs(maximum - expected) < 0.00001;
	}
}

test "quadBezier clamps zero segments" {
	const pts = quadBezier(vec2(0.0, 0.0), vec2(5.0, 10.0), vec2(10.0, 0.0), 0);
	assert (pts.length as int32) === 2;
	assert approx(pts[0].x, 0.0);
	assert approx(pts[1].x, 10.0);
}

test "cubicBezier hits endpoints and midpoint" {
	const pts = cubicBezier(vec2(0.0, 0.0), vec2(0.0, 10.0), vec2(10.0, 10.0), vec2(10.0, 0.0), 2);
	assert (pts.length as int32) === 3;
	assert approx(pts[0].x, 0.0);
	assert approx(pts[0].y, 0.0);
	assert approx(pts[1].x, 5.0);
	assert approx(pts[1].y, 7.5);
	assert approx(pts[2].x, 10.0);
	assert approx(pts[2].y, 0.0);
}

function loopSizes(r: ResolvedFill): int32[] {
	const out: int32[] = [];
	for (let k: int32 = 0; k < (r.loopEnds.length as int32); k++) {
		out.push(r.loopEnds[k] - (k == 0 ? 0 : r.loopEnds[k - 1]));
	}
	return out;
}

function loopArea(r: ResolvedFill, k: int32): float32 {
	const start: int32 = k == 0 ? 0 : r.loopEnds[k - 1];
	const end: int32 = r.loopEnds[k];
	let area: float32 = 0.0;
	for (let i: int32 = start; i < end; i++) {
		const a: Vec2 = r.points[i];
		const b: Vec2 = r.points[i + 1 < end ? i + 1 : start];
		area = area + (a.x * b.y - b.x * a.y) * 0.5;
	}
	return area;
}

const RING_SAME_WAY: float32[] = [
	0.0, 0.0, 40.0, 0.0, 40.0, 40.0, 0.0, 40.0,
	10.0, 10.0, 30.0, 10.0, 30.0, 30.0, 10.0, 30.0,
];

test "fillBoundary of an even-odd pentagram is its five tips, which touch only at corners" {
	const r = fillBoundary(tessellateFill(scaled(PENTAGRAM, 1.0), [5], FillRule.EvenOdd));
	const sizes = loopSizes(r);
	assert (sizes.length as int32) === 5;
	for (let k: int32 = 0; k < 5; k++) {
		assert sizes[k] === 3;
		assert loopArea(r, k) > 0.0;
	}
}

test "fillBoundary of a non-zero pentagram is one ten-corner outline" {
	const r = fillBoundary(tessellateFill(scaled(PENTAGRAM, 1.0), [5], FillRule.NonZero));
	const sizes = loopSizes(r);
	assert (sizes.length as int32) === 1;
	assert sizes[0] === 10;
}

test "fillBoundary of two overlapping squares under non-zero drops the edges inside the union" {
	const pts = scaled([0.0, 0.0, 20.0, 0.0, 20.0, 20.0, 0.0, 20.0,
		10.0, 10.0, 30.0, 10.0, 30.0, 30.0, 10.0, 30.0], 1.0);
	const r = fillBoundary(tessellateFill(pts, [4, 8], FillRule.NonZero));
	const sizes = loopSizes(r);
	assert (sizes.length as int32) === 1;
	assert sizes[0] === 8;
	assert approxRel(loopArea(r, 0), 700.0, 0.1);
}

test "fillBoundary splits squares touching at one corner into two loops" {
	const pts = scaled([0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0,
		10.0, 10.0, 20.0, 10.0, 20.0, 20.0, 10.0, 20.0], 1.0);
	const r = fillBoundary(tessellateFill(pts, [4, 8], FillRule.NonZero));
	const sizes = loopSizes(r);
	assert (sizes.length as int32) === 2;
	assert sizes[0] === 4;
	assert sizes[1] === 4;
	assert approxRel(loopArea(r, 0), 100.0, 0.1);
	assert approxRel(loopArea(r, 1), 100.0, 0.1);
}

test "fillContours even-odd ring wound one way keeps the hole clear" {
	const g = body().fillContours(scaled(RING_SAME_WAY, 1.0), [4, 8], rgba(1.0, 1.0, 1.0, 1.0));
	assert approxRel(meshTriArea(drawn(g)), 1200.0, 0.1);
}

test "fillContours antialiased ring fringes its hole outward from the fill" {
	const g = s.graphics().fillContours(scaled(RING_SAME_WAY, 1.0), [4, 8], rgba(1.0, 1.0, 1.0, 1.0));
	const n = geometry(g);
	let seen: int32 = 0;
	for (let v: int32 = 0; v < (n.mesh.length as int32) / 8; v++) {
		if (!approx(n.mesh[v * 8], 10.0) || !approx(n.mesh[v * 8 + 1], 10.0)) { continue; }
		const e: int32 = v * EDGE_FLOATS;
		seen = seen + 1;
		assert n.edges[e] + n.edges[e + 1] > 0.0;
		assert n.edges[e + 2] + n.edges[e + 3] > 0.0;
	}
	assert seen > 0;
}
