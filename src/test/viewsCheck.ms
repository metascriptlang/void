import "../host/gpu";
import "../host/window";
import {
	add, paint, addView, setViewport, setClipViewport, setLayers, viewAt, screenToScene,
	sceneToScreen,
} from "../void2d/scene";
import { Scene2D, View2D, NodeRef } from "../void2d/node";
import { hitTest, hitTestIn } from "../void2d/render";
import { frameEnd } from "../void2d/draw";
import { DrawContext2D, PaintState, ScopeRecord, paintStateIn } from "../void2d/displayList";
import { rgba, vec2, Vec2 } from "../void2d/types";

const W: float32 = 200.0;
const H: float32 = 100.0;

function frame(s: Scene2D): void {
	s.paint(W, H, 1.0);
	frameEnd();
	s.clearChanges();
}

function cameraRect(v: View2D): ScopeRecord {
	const l: DrawContext2D = v.context;
	return l.scopes[l.cameraScope];
}

function near(a: Vec2, x: float32, y: float32): boolean {
	return Math.abs(a.x - x) < 0.001 && Math.abs(a.y - y) < 0.001;
}

interface Split {
	s: Scene2D;
	world: NodeRef;
	box: NodeRef;
	hud: NodeRef;
	badge: NodeRef;
	mini: View2D;
	top: View2D;
}

// The primary view draws the world at zoom 1, a minimap draws it at zoom 0.5 in the window's
// top-right quarter, and a HUD view draws the HUD layer in a strip along the bottom.
function split(): Split {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const world = s.add(s.group());
	const box = world.addChild(s.rect(20.0, 20.0, rgba(1.0, 0.5, 0.2, 1.0)).at(10.0, 10.0));
	const hud = s.add(s.group());
	const badge = hud.addChild(s.rect(30.0, 10.0, rgba(0.2, 0.8, 0.4, 1.0)).at(4.0, 84.0));
	s.view.setLayers([world]);
	const mini = s.addView().setLayers([world]).setViewport(0.5, 0.0, 0.5, 0.5);
	mini.cam.zoom = 0.5;
	const top = s.addView().setLayers([hud]).setViewport(0.0, 0.8, 1.0, 0.2);
	frame(s);
	return { s: s, world: world, box: box, hud: hud, badge: badge, mini: mini, top: top };
}

test "a one-view scene keeps no rows or lists for views" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(20.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0)));
	frame(s);
	assert s.views.length == 0;
	assert s.view.worlds.length == 0 && s.view.moved.length == 0 && s.view.culls.length == 0;
	const r = cameraRect(s.view);
	assert r.x == 0.0 && r.y == 0.0 && r.w == W && r.h == H;
}

test "each view draws its layers into its own list" {
	const t = split();
	const box: int32 = t.box.id.index;
	const badge: int32 = t.badge.id.index;
	assert paintStateIn(t.s.view.context, box) == PaintState.Painted;
	assert paintStateIn(t.s.view.context, badge) == PaintState.Unpainted;
	assert paintStateIn(t.mini.context, box) == PaintState.Painted;
	assert paintStateIn(t.mini.context, badge) == PaintState.Unpainted;
	assert paintStateIn(t.top.context, box) == PaintState.Unpainted;
	assert paintStateIn(t.top.context, badge) == PaintState.Painted;
	assert t.mini.context.id != t.s.view.context.id && t.top.context.id != t.mini.context.id;
}

test "a view at another zoom keeps worlds of its own; one at the primary's shares them" {
	const t = split();
	const box: int32 = t.box.id.index;
	assert t.mini.ownWorlds && !t.top.ownWorlds;
	assert t.top.worlds.length == 0;
	assert t.s.worlds[box].a == 1.0 && t.s.worlds[box].tx == 10.0;
	assert t.mini.worlds[box].a == 0.5 && t.mini.worlds[box].tx == 5.0;
	assert t.mini.viewShift.x == 100.0 && t.mini.viewShift.y == 0.0;
}

test "a view clips to its viewport through its camera scope, and h2d's opt-out lifts it" {
	const t = split();
	const r = cameraRect(t.mini);
	assert r.x == 100.0 && r.y == 0.0 && r.w == 100.0 && r.h == 50.0;
	const strip = cameraRect(t.top);
	assert strip.x == 0.0 && strip.y == 80.0 && strip.w == W && strip.h == 20.0;
	t.mini.setClipViewport(false);
	assert t.s.isDirty();
	frame(t.s);
	const open = cameraRect(t.mini);
	assert open.x == 0.0 && open.y == 0.0 && open.w == W && open.h == H;
}

test "a node moved in a frame the primary patches moves in every view" {
	const t = split();
	const box: int32 = t.box.id.index;
	const patches: int32 = t.s.patches;
	t.box.setPosition(30.0, 12.0);
	frame(t.s);
	assert t.s.patches == patches + 1;
	assert t.s.worlds[box].tx == 30.0;
	assert t.mini.worlds[box].tx == 15.0 && t.mini.worlds[box].ty == 6.0;
	assert paintStateIn(t.mini.context, box) == PaintState.Painted;
}

test "a camera move in an added view alone makes the scene dirty" {
	const t = split();
	assert !t.s.isDirty();
	t.mini.cam.x = 4.0;
	assert t.s.isDirty();
	frame(t.s);
	assert !t.s.isDirty();
	assert t.mini.viewShift.x == 98.0;
}

test "the topmost view under a point takes it and maps it to the scene" {
	const t = split();
	assert t.s.viewAt(vec2(20.0, 20.0)) === t.s.view;
	assert t.s.viewAt(vec2(150.0, 20.0)) === t.mini;
	assert t.s.viewAt(vec2(150.0, 90.0)) === t.top;
	assert near(t.mini.screenToScene(vec2(110.0, 10.0)), 20.0, 20.0);
	assert near(t.mini.sceneToScreen(vec2(20.0, 20.0)), 110.0, 10.0);
	assert t.box.hitTestIn(t.mini, vec2(110.0, 10.0));
	assert !t.box.hitTest(vec2(110.0, 10.0));
	assert t.box.hitTest(vec2(20.0, 20.0));
}
