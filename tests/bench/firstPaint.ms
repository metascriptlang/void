import { Scene2D, DrawKind } from "../../src/void2d/node";
import { close, paint, sceneViewMatrix, designFold, drawTarget } from "../../src/void2d/scene";
import { syncOrder, drawOrder, refreshScopes } from "../../src/void2d/render";
import {
	openBracket, startContext, finishRecording, setSceneSmooth, enterCamera, setup2d,
} from "../../src/void2d/draw";
import { prepare } from "../../src/void2d/draw";
import { useContext } from "../../src/void2d/displayList";
import { rgba, Transform2D } from "../../src/void2d/types";
import { glyphRasterizations, labelTexts } from "../../src/void2d/labelText";
import { shapeTextCalls } from "../../src/void2d/textLayout";
import { RenderTarget } from "../../src/gpu/target";
import { PixelFormat, doorSetup, doorSubmitFrame } from "../../src/gpu/doorGpu.ms";
import { void2dFrameEnd } from "../../src/void2d/batcher";

function uiScene(): Scene2D {
	const scene = Scene2D.create(rgba(0.08, 0.09, 0.11, 1.0));
	for (let row: int32 = 0; row < 100; row++) {
		for (let column: int32 = 0; column < 100; column++) {
			const card = scene.rect(11.8, 6.2, rgba(0.2, 0.3, 0.5, 1.0))
				.at((column as float32) * 12.8, (row as float32) * 7.2);
			card.addChild(scene.label(
				String(row * 100 + column), 6.0, rgba(1.0, 1.0, 1.0, 1.0),
			));
			scene.add(card);
		}
	}
	return scene;
}

function labelShape(scene: Scene2D): string {
	let labels: int32 = 0;
	let lines: int32 = 0;
	let shapeLines: int32 = 0;
	let rows: int32 = 0;
	for (let i: int32 = 0; i < (scene.order.length as int32); i++) {
		const row: int32 = scene.order[i];
		if (scene.kinds[row] !== DrawKind.Label) { continue; }
		const shaped = labelTexts[scene.payloads[row]];
		labels++;
		lines += shaped.layout.lines.length as int32;
		shapeLines += shaped.lineShapes.lines.length as int32;
		rows += shaped.lineShapes.rowStarts.length as int32;
	}
	return `labels=${labels} layoutLines=${lines} lineShapes=${shapeLines} rowStarts=${rows}`;
}

function plainPaint(run: int32): void {
	const rasterizations = glyphRasterizations();
	const start = performance.now();
	const scene = uiScene();
	const constructed = performance.now();
	scene.paint(1280.0, 720.0, 1.0);
	const painted = performance.now();
	console.log(`FIRST_PAINT run=${run} constructMs=${constructed - start} ` +
		`paintMs=${painted - constructed} constructToPaintMs=${painted - start} ` +
		`rasterizations=${glyphRasterizations() - rasterizations}`);
	scene.close();
}

function phasedPaint(run: int32): void {
	const rasterizations = glyphRasterizations();
	const shapes = shapeTextCalls();
	const target = RenderTarget.allocate(1280, 720, PixelFormat.Rgba8, false);
	const t0 = performance.now();
	const phased = uiScene();
	const t1 = performance.now();
	const wf: float32 = 1280.0;
	const hf: float32 = 720.0;
	useContext(phased.view.context);
	setSceneSmooth(phased.defaultSmooth);
	openBracket(wf, hf, 1.0);
	const nv: Transform2D = sceneViewMatrix(phased, wf, hf);
	phased.view.viewMat = { ...nv, tx: 0.0, ty: 0.0 };
	phased.view.viewInit = true;
	phased.view.viewFold = designFold(phased, wf, hf);
	phased.refreshOrder();
	const t2 = performance.now();
	startContext();
	enterCamera(phased.root, 0.0, 0.0);
	const t3 = performance.now();
	phased.syncOrder(phased.view.viewMat, true);
	const t4 = performance.now();
	phased.syncOrder(phased.view.viewMat, false);
	const t5 = performance.now();
	phased.drawOrder(wf, hf);
	const t6 = performance.now();
	finishRecording();
	const t7 = performance.now();
	phased.refreshScopes();
	phased.view.context.prepare();
	const t8 = performance.now();
	phased.drawTarget(target);
	doorSubmitFrame();
	void2dFrameEnd();
	const t9 = performance.now();
	const warmSync = t5 - t4;
	console.log(`FIRST_PAINT_PHASES run=${run} constructMs=${t1 - t0} ` +
		`setupMs=${(t2 - t1) + (t3 - t2)} syncShapeMs=${t4 - t3} syncWarmMs=${warmSync} ` +
		`shapeWrapEstMs=${(t4 - t3) - warmSync} drawOrderMs=${t6 - t5} finishMs=${t7 - t6} ` +
		`prepareMs=${t8 - t7} submitMs=${t9 - t8} totalMs=${t9 - t0} ` +
		`rasterizations=${glyphRasterizations() - rasterizations} ` +
		`shapeTextCalls=${shapeTextCalls() - shapes} ${labelShape(phased)}`);
	target.close();
	phased.close();
}

doorSetup(null, null, 2, 0, 1);
setup2d();

for (let run: int32 = 0; run < 6; run++) {
	if (run == 0) {
		phasedPaint(run);
		plainPaint(run);
	} else {
		plainPaint(run);
		phasedPaint(run);
	}
}
