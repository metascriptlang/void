// Void — iOS embed scene (no-asset, ANIMATED). Rotating additive rect + pulsing panel
// + a graphics node (circle/line/triangle). No disk assets (no image/font) so it drops
// into any host (incl. the React-Native VoidView pod) without bundling concerns.

import { gfxSetup } from "../host/gpu";
import { setup2d } from "../void2d/draw";
import { NodeRef, Scene2D } from "../void2d/node";
import { fillCircle, strokeLine, fillConvex } from "../void2d/graphics";
import { add, present, tick } from "../void2d/scene";
import { Vec2, rgba, vec2 } from "../void2d/types";
import { BlendMode } from "../gpu/state";

// The parts the frames move.
interface Demo {
	scene: Scene2D;
	panel: NodeRef;
	green: NodeRef;
}

let demo: Demo | null = null;
let slide: float32 = 0.0;
let direction: float32 = 1.0;

export function initIos(): void {
	gfxSetup();
	setup2d();

	const scene = Scene2D.create(rgba(0.08, 0.09, 0.12, 1.0));

	const panel = scene.rect(360.0, 380.0, rgba(0.16, 0.18, 0.24, 1.0)).at(60.0, 60.0);
	panel.addChild(scene.rect(160.0, 70.0, rgba(0.90, 0.30, 0.35, 1.0)).at(30.0, 30.0));

	const green = scene.rect(140.0, 140.0, rgba(0.35, 0.80, 0.45, 1.0)).at(160.0, 170.0);
	green.setAlpha(0.7).setBlend(BlendMode.Add).setPivot(70.0, 70.0);
	panel.addChild(green);

	const shapes = scene.graphics().at(70.0, 470.0);
	shapes.fillCircle(70.0, 70.0, 55.0, rgba(0.95, 0.75, 0.25, 1.0));
	shapes.strokeLine(vec2(10.0, 160.0), vec2(190.0, 210.0), 8.0, rgba(0.40, 0.75, 1.0, 1.0));
	const triangle: Vec2[] = [vec2(220.0, 210.0), vec2(340.0, 210.0), vec2(280.0, 120.0)];
	shapes.fillConvex(triangle, rgba(0.85, 0.40, 0.55, 1.0));

	scene.add(panel);
	scene.add(shapes);
	demo = { scene, panel, green };
}

export function frameIos(): void {
	const own = demo;
	if (own === null) { return; }

	slide += direction * 1.6;
	if (slide > 120.0) { direction = -1.0; }
	if (slide < 0.0) { direction = 1.0; }
	own.panel.setScale(0.85 + slide / 400.0);
	own.green.setRotation(own.green.local().rotation + 0.03);

	own.scene.tick(1.0 / 60.0);
	own.scene.present();
}
