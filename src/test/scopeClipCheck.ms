import { NodeRef, Scene2D, addChild, mask, rect, scrollTo, setPosition } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { UI_WORDS, WORD_UI_CLIP_RECT, WORD_UI_ORIGIN_SIZE } from "../void2d/instanceLayout";
import { bitcastU32toF32 } from "../shader/std";
import { rgba } from "../void2d/types";

const RED = rgba(1.0, 0.0, 0.0, 1.0);

function lane(s: Scene2D, instance: int32, word: int32): float32 {
	return bitcastU32toF32(s.view.context.uiInstances[instance * UI_WORDS + word]);
}

// A clip, a scroller in it whose content clips in turn, then a sibling after the scroller that the
// outer clip shows and the content's clip would not.
function scene(innerClips: int32): Scene2D {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const outer: NodeRef = s.mask(200.0, 200.0);
	s.add(outer);
	const scroller: NodeRef = s.mask(200.0, 100.0);
	scroller.scrollTo(0.0, 0.5);
	outer.addChild(scroller);
	let holder: NodeRef = scroller;
	for (let i: int32 = 0; i < innerClips; i++) {
		const inner: NodeRef = s.mask(20.0, 20.0);
		holder.addChild(inner);
		holder = inner;
	}
	holder.addChild(s.rect(10.0, 10.0, RED));
	outer.addChild(s.rect(30.0, 30.0, RED).setPosition(150.0, 150.0));
	s.paint(400.0, 400.0, 1.0);
	frameEnd();
	s.clearChanges();
	return s;
}

test "a sibling after a scroller draws under the outer clip, whatever its content clipped" {
	for (const depth of [0, 1, 3] as int32[]) {
		const s: Scene2D = scene(depth);
		defer s.close();
		assert s.view.context.uiInstanceTotal == 2, `${depth} clips in the scroller: ${s.view.context.uiInstanceTotal} instances`;
		assert lane(s, 1, WORD_UI_ORIGIN_SIZE) == 150.0;
		assert lane(s, 1, WORD_UI_CLIP_RECT) == 0.0 && lane(s, 1, WORD_UI_CLIP_RECT + 2) == 200.0;
	}
}

test "a clip inside nested scrollers leaves each scroller's own siblings their clip" {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const outer: NodeRef = s.mask(300.0, 300.0);
	s.add(outer);
	const scroller: NodeRef = s.mask(300.0, 200.0);
	scroller.scrollTo(0.0, 0.5);
	outer.addChild(scroller);
	const middle: NodeRef = s.mask(120.0, 120.0);
	scroller.addChild(middle);
	const inner: NodeRef = s.mask(100.0, 50.0);
	inner.scrollTo(0.0, 0.5);
	middle.addChild(inner);
	const leaf: NodeRef = s.mask(8.0, 8.0);
	inner.addChild(leaf);
	leaf.addChild(s.rect(5.0, 5.0, RED));
	middle.addChild(s.rect(10.0, 10.0, RED).setPosition(60.0, 60.0));
	outer.addChild(s.rect(10.0, 10.0, RED).setPosition(250.0, 250.0));
	s.paint(400.0, 400.0, 1.0);
	frameEnd();
	assert s.view.context.uiInstanceTotal == 3;
	assert lane(s, 1, WORD_UI_CLIP_RECT + 2) == 120.0;
	assert lane(s, 2, WORD_UI_CLIP_RECT + 2) == 300.0;
}
