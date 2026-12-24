import { NodeRef, Scene2D, clear, clearChanges, graphics, setAlpha, setPosition, setRotation, setScale } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { DrawContext2D } from "../void2d/displayList";
import { floatBits } from "../void2d/floatBits";
import { fillEllipse, fillPie, strokeLine } from "../void2d/graphics";
import { Color, rgba, vec2 } from "../void2d/types";

const INK: Color = rgba(0.1, 0.2, 0.3, 1.0);

function shape(g: NodeRef): void {
	g.fillEllipse(20.0, 30.0, 18.0, 7.0, INK);
	g.strokeLine(vec2(0.0, 0.0), vec2(40.0, 33.0), 3.0, INK);
}

function other(g: NodeRef): void {
	g.clear();
	g.fillPie(20.0, 30.0, 12.0, 0.4, 2.0, INK);
}

interface Drawn {
	s: Scene2D;
	g: NodeRef;
}

function fresh(): Drawn {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g: NodeRef = s.add(s.graphics());
	shape(g);
	return { s: s, g: g };
}

function frame(d: Drawn): DrawContext2D {
	d.s.paint(400.0, 400.0, 1.0);
	frameEnd();
	d.s.clearChanges();
	return d.s.view.context;
}

// Whether both recordings hold the same bits of points and the same indices.
function same(a: DrawContext2D, b: DrawContext2D): boolean {
	if (a.pointTotal != b.pointTotal || a.vertexTotal != b.vertexTotal || a.pointTotal == 0) { return false; }
	for (let i: int32 = 0; i < a.pointTotal * 8; i++) {
		if (floatBits(a.points[i]) != floatBits(b.points[i])) { return false; }
	}
	for (let i: int32 = 0; i < a.vertexTotal; i++) { if (a.indices[i] != b.indices[i]) { return false; } }
	return true;
}

test "a Graphics that moved, faded, turned or was drawn anew holds the bits a fresh one does" {
	const moved: Drawn = fresh();
	const steps: ((g: NodeRef) => void)[] = [
		(g) => { g.setPosition(3.3, 0.7); }, (g) => { g.setPosition(17.1, 40.9); },
		(g) => { g.setPosition(-2.6, 41.3); }, (g) => { g.setAlpha(0.3); },
		(g) => { g.setPosition(5.9, 1.2); }, (g) => { g.setPosition(6.1, 1.4); },
		(g) => { g.setRotation(0.4); }, (g) => { g.setPosition(80.2, 9.7); }, (g) => { g.setPosition(81.2, 9.9); },
		other, (g) => { g.setPosition(82.0, 3.3); }, (g) => { g.setPosition(83.0, 3.1); },
		(g) => { g.setScale(2.5); }, (g) => { g.setPosition(12.0, 3.1); }, (g) => { g.setPosition(12.5, 3.2); },
	];
	frame(moved);
	for (let k: int32 = 0; k < (steps.length as int32); k++) {
		steps[k](moved.g);
		const again: Drawn = fresh();
		for (let j: int32 = 0; j <= k; j++) { steps[j](again.g); }
		assert same(frame(moved), frame(again));
	}
}

test "only a Graphics drawn a second time under one map keeps its records" {
	const d: Drawn = fresh();
	const kept = (): int32 => d.s.meshes[d.s.payloads[d.g.id.index]].placed.records.length as int32;
	frame(d);
	assert kept() == 0;
	d.g.setPosition(1.0, 0.0);
	frame(d);
	assert kept() == (d.s.meshes[d.s.payloads[d.g.id.index]].mesh.length as int32);
	d.g.setScale(2.0);
	frame(d);
	assert kept() == 0;
}
