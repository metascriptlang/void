import "../host/gpuWindow";
import { BlendMode } from "../gpu/state";
import { commandCount, spriteInstanceCount, uiInstanceCount, vertexCount } from "../void2d/displayList";
import { frameEnd } from "../void2d/draw";
import { fillRect } from "../void2d/graphics";
import { Mat4 } from "../math/math3d";
import { NodeRef, Scene2D } from "../void2d/node";
import { colorMatrixAlphaMask, colorMatrixGrayscale } from "../void2d/effect";
import { add, paint } from "../void2d/scene";
import { rgba, whiteTile } from "../void2d/types";

const W: float32 = 200.0;
const H: float32 = 120.0;

function recordsOf(build: (s: Scene2D) => NodeRef): int32 {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(build(s));
	s.paint(W, H, 1.0);
	const records: int32 = commandCount() == 0
		? 0 : uiInstanceCount() + spriteInstanceCount() + vertexCount();
	frameEnd();
	return records;
}

function box(s: Scene2D): NodeRef {
	return s.rect(40.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0));
}

test "a node of alpha 0 records nothing, whatever it draws, and nor do its children" {
	assert recordsOf((s): NodeRef => box(s)) == 1;
	assert recordsOf((s): NodeRef => box(s).setAlpha(0.0)) == 0;
	assert recordsOf((s): NodeRef => s.sprite(whiteTile(16.0, 16.0)).setAlpha(0.0)) == 0;
	assert recordsOf((s): NodeRef => s.label("gone", 12.0, rgba(1.0, 1.0, 1.0, 1.0)).setAlpha(0.0)) == 0;
	assert recordsOf((s): NodeRef => s.graphics()
		.fillRect(0.0, 0.0, 8.0, 8.0, rgba(1.0, 1.0, 1.0, 1.0)).setAlpha(0.0)) == 0;
	assert recordsOf((s): NodeRef => {
		const parent = box(s).setAlpha(0.0);
		parent.addChild(box(s));
		return parent;
	}) == 0;
}

test "the smallest alpha above 0 is still drawn" {
	assert recordsOf((s): NodeRef => box(s).setAlpha(0.001)) == 1;
}

test "a blend that writes the target where its source is empty is drawn at alpha 0" {
	for (const blend of [BlendMode.None, BlendMode.Multiply, BlendMode.Min]) {
		assert recordsOf((s): NodeRef => box(s).setBlend(blend).setAlpha(0.0)) > 0;
	}
	for (const blend of [
		BlendMode.Alpha, BlendMode.Add, BlendMode.AlphaAdd, BlendMode.SoftAdd, BlendMode.AlphaMultiply,
		BlendMode.Erase, BlendMode.Screen, BlendMode.Subtract, BlendMode.Max,
	]) {
		assert recordsOf((s): NodeRef => box(s).setBlend(blend).setAlpha(0.0)) == 0;
	}
}

test "a colour effect that raises alpha is drawn at alpha 0, one that keeps it is not" {
	assert recordsOf((s): NodeRef => box(s).setColorAdd(rgba(0.0, 0.0, 0.0, 0.5)).setAlpha(0.0)) > 0;
	assert recordsOf((s): NodeRef => box(s).setColorAdd(rgba(0.5, 0.0, 0.0, 0.0)).setAlpha(0.0)) == 0;
	assert recordsOf((s): NodeRef => box(s).setColorMatrix(colorMatrixGrayscale(1.0)).setAlpha(0.0)) == 0;
	const fromRed: Mat4 = { ...colorMatrixGrayscale(0.0), m14: 1.0 };
	assert recordsOf((s): NodeRef => box(s).setColorMatrix(fromRed).setAlpha(0.0)) > 0;
	assert recordsOf((s): NodeRef => box(s).setColorMatrix(colorMatrixAlphaMask(1.0)).setAlpha(0.0)) == 0;
}
