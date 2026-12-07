import {
	Scene2D, NodeRef, setFilter, group, move, rect, addChild, addChildAt, remove, at, setColor, refOf,
	clearChanges, retryRefused,
} from "../void2d/node";
import { add, paint, close } from "../void2d/scene";
import { frameEnd, setup2d } from "../void2d/draw";
import { void2dGlyphPageView } from "../void2d/batcher";
import { viewAlive } from "../gpu/door";
import { targetCommandCount, COMMAND_FLOATS } from "../void2d/displayList";
import { rgba, blurFilter } from "../void2d/types";

import { doorSetup, doorShutdown } from "../gpu/doorGpu";

when (voidDummy) {
	const W: float32 = 200.0;
	const H: float32 = 120.0;

	struct Held {
		scene: Scene2D;
		filtered: NodeRef;
		inner: NodeRef;
		holder: NodeRef;
		other: NodeRef;
	}

	function held(): Held {
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		const scene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		scene.add(scene.rect(20.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0)).at(0.0, 0.0));
		const holder = scene.add(scene.group());
		const filtered = holder.addChild(scene.rect(30.0, 30.0, rgba(0.0, 1.0, 0.0, 1.0))
			.at(40.0, 20.0).setFilter(blurFilter(2.0)));
		const other = scene.add(scene.group());
		other.addChild(scene.rect(10.0, 10.0, rgba(1.0, 0.0, 1.0, 1.0)).at(150.0, 50.0));
		const inner = filtered.addChild(scene.rect(10.0, 10.0, rgba(0.0, 0.0, 1.0, 1.0)));
		scene.add(scene.rect(20.0, 20.0, rgba(1.0, 1.0, 0.0, 1.0)).at(120.0, 20.0));
		return { scene: scene, filtered: filtered, inner: inner, holder: holder, other: other };
	}

	function retire(h: Held): void {
		h.scene.close();
		doorShutdown();
	}

	function settle(s: Scene2D): void {
		s.paint(W, H, 1.0);
		frameEnd();
		s.clearChanges();
		s.retryRefused();
		s.view.context.targetsPending = false;
		s.view.context.frameLive = true;
	}

	function targetBytes(s: Scene2D): Vec<float32> {
		let out: Vec<float32> = [];
		for (let i: int32 = 0; i < targetCommandCount() * COMMAND_FLOATS; i++) {
			out.push(s.view.context.targetCommands[i]);
		}
		return out;
	}

	function sameBytes(a: Vec<float32>, b: Vec<float32>): boolean {
		if (a.length != b.length) { return false; }
		for (let i: int32 = 0; i < (a.length as int32); i++) {
			if (a[i] != b[i]) { return false; }
		}
		return true;
	}

	test "a sibling added after a filtered subtree splices around it and replays no target pass" {
		const h = held();
		settle(h.scene);
		const before: Vec<float32> = targetBytes(h.scene);
		assert targetCommandCount() > 0;
		const splices: int32 = h.scene.splices;
		h.scene.add(h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0));
		h.scene.paint(W, H, 1.0);
		assert h.scene.splices == splices + 1;
		assert !h.scene.view.context.targetsPending;
		assert sameBytes(before, targetBytes(h.scene));
		retire(h);
	}

	test "a sibling added before a filtered subtree splices around it and replays no target pass" {
		const h = held();
		settle(h.scene);
		const targets: int32 = targetCommandCount();
		const splices: int32 = h.scene.splices;
		h.scene.refOf(h.scene.root).addChildAt(
			h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0), 0);
		h.scene.paint(W, H, 1.0);
		assert h.scene.splices == splices + 1;
		assert !h.scene.view.context.targetsPending;
		assert targetCommandCount() == targets;
		retire(h);
	}

	test "a sibling removed beside a filtered subtree replays no target pass" {
		const h = held();
		settle(h.scene);
		const splices: int32 = h.scene.splices;
		const extra = h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0);
		h.scene.refOf(h.scene.root).addChildAt(extra, 0);
		settle(h.scene);
		extra.remove();
		h.scene.paint(W, H, 1.0);
		assert h.scene.splices == splices + 2;
		assert !h.scene.view.context.targetsPending;
		retire(h);
	}

	test "a structural edit inside the filtered subtree replays its target passes" {
		const h = held();
		settle(h.scene);
		const splices: int32 = h.scene.splices;
		h.filtered.addChild(h.scene.rect(5.0, 5.0, rgba(1.0, 1.0, 1.0, 1.0)));
		h.scene.paint(W, H, 1.0);
		assert h.scene.splices == splices + 1;
		assert h.scene.view.context.targetsPending;
		retire(h);
	}

	test "a sibling added together with an edit inside the filtered subtree replays its target passes" {
		const h = held();
		settle(h.scene);
		h.inner.setColor(rgba(1.0, 0.0, 1.0, 1.0));
		h.scene.add(h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0));
		h.scene.paint(W, H, 1.0);
		assert h.scene.view.context.targetsPending;
		retire(h);
	}

	test "a sibling added in the frame an ancestor of the filtered subtree moves replays its target passes" {
		const h = held();
		settle(h.scene);
		h.holder.move(30.0, 0.0);
		h.scene.add(h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0));
		h.scene.paint(W, H, 1.0);
		assert h.scene.view.context.targetsPending;
		retire(h);
	}

	test "a sibling added in the frame an unrelated group moves replays no target pass" {
		const h = held();
		settle(h.scene);
		const splices: int32 = h.scene.splices;
		h.other.move(10.0, 0.0);
		h.scene.add(h.scene.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)).at(150.0, 80.0));
		h.scene.paint(W, H, 1.0);
		assert h.scene.splices == splices + 1;
		assert !h.scene.view.context.targetsPending;
		retire(h);
	}

	test "setup2d on a new device drops the glyph page view the old device made" {
		const h = held();
		settle(h.scene);
		retire(h);
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		const view = void2dGlyphPageView(0);
		assert view == 0 || viewAlive(view);
		doorShutdown();
	}
}
