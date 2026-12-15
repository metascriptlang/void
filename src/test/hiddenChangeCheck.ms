import { Scene2D, NodeRef } from "../void2d/node";
import { add, paint, isDirty, close } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { rgba } from "../void2d/types";

const INK = rgba(1.0, 1.0, 1.0, 1.0);

function settle(s: Scene2D): void {
	s.paint(200.0, 100.0, 1.0);
	frameEnd();
	s.clearChanges();
}

test "a change under a hidden node owes no frame until the node shows again" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const screen: NodeRef = s.group();
	const inner: NodeRef = s.group();
	const label: NodeRef = s.label("tick 0", 16.0, INK);
	inner.addChild(label);
	screen.addChild(inner);
	s.add(screen);
	settle(s);
	label.setText("tick 1");
	assert s.isDirty();
	settle(s);

	screen.setVisible(false);
	assert s.isDirty();
	settle(s);
	label.setText("tick 2");
	label.setX(4.0);
	const row: NodeRef = s.rect(10.0, 10.0, INK);
	inner.addChild(row);
	inner.setZIndex(1);
	inner.setVisible(false);
	inner.setVisible(true);
	row.remove();
	assert !s.isDirty();

	screen.setVisible(true);
	assert s.isDirty();
	settle(s);
	assert !s.isDirty();
	label.setText("tick 3");
	assert s.isDirty();
}

test "a node outside the tree owes no frame until it is added" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	settle(s);
	const loose: NodeRef = s.rect(10.0, 10.0, INK);
	loose.setX(3.0);
	assert !s.isDirty();
	s.add(loose);
	assert s.isDirty();
	settle(s);
	loose.remove();
	assert s.isDirty();
}

test "a hidden mask's subtree still owes the frame it draws into" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const mask: NodeRef = s.group();
	const hole: NodeRef = s.rect(20.0, 20.0, INK);
	mask.addChild(hole);
	mask.setVisible(false);
	s.add(mask);
	const host: NodeRef = s.rect(50.0, 50.0, INK);
	s.add(host);
	settle(s);
	hole.setX(4.0);
	assert !s.isDirty();
	host.setFilter(mask.asMaskFilter(false));
	s.clearChanges();
	hole.setX(8.0);
	assert s.isDirty();
}
