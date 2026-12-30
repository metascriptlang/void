// A watch-sized list: a finger or the crown scrolls it, and a tap marks a card. The shell around it
// is src/platform/watchos.

import { dpiScale, fbHeight, fbWidth, gfxSetup } from "../host/gpu";
import "../host/gpuWindow";
import { AppEvent, AppEventType, onAppEvent } from "../host/window";
import { NodeRef, Scene2D } from "../void2d/node";
import { BorderWidths, BoxStyle, CornerRadii } from "../void2d/boxStyle";
import { setup2d } from "../void2d/draw";
import { rgba } from "../void2d/types";
import "../void2d/scene";
import "../void2d/render";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const CARDS = 14;
const CARD_HEIGHT: float32 = 54.0;
const GAP: float32 = 6.0;
const TOP: float32 = 34.0;
const EDGE: float32 = 6.0;
const TAP_SLOP: float32 = 6.0;
const NOTCH_POINTS: float32 = 120.0;
const CARD = rgba(0.13, 0.15, 0.20, 1.0);
const MARKED = rgba(0.16, 0.42, 0.86, 1.0);

let scene: Scene2D | null = null;
let list: NodeRef | null = null;
let cards: NodeRef[] = [];
let marked: boolean[] = [];
let scroll: float32 = 0.0;
let pressY: float32 = 0.0;
let lastY: float32 = 0.0;

function rounded(radius: float32): BoxStyle {
	return BoxStyle.create(
		CornerRadii.uniform(radius),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	);
}

function height(): float32 {
	return (fbHeight() as float32) / dpiScale();
}

function scrollTo(value: float32): void {
	const furthest: float32 = TOP + (CARDS as float32) * (CARD_HEIGHT + GAP) + EDGE - height();
	scroll = Math.min(Math.max(value, 0.0), Math.max(furthest, 0.0)) as float32;
	const rows = list;
	if (rows !== null) {
		rows.setPosition(EDGE, TOP - scroll);
	}
}

function tap(y: float32): void {
	const row = Math.floor((y - TOP + scroll) / (CARD_HEIGHT + GAP)) as int32;
	if (row < 0 || row >= CARDS) {
		return;
	}
	marked[row] = !marked[row];
	cards[row].setColor(marked[row] ? MARKED : CARD);
}

function onEvent(e: AppEvent): void {
	if (e.type == AppEventType.MouseScroll) {
		scrollTo(scroll - e.scrollY * NOTCH_POINTS);
		return;
	}
	if (e.touches.length == 0) {
		return;
	}
	const y: float32 = e.touches[0].y / dpiScale();
	if (e.type == AppEventType.TouchesBegan) {
		pressY = y;
	}
	if (e.type == AppEventType.TouchesMoved) {
		scrollTo(scroll + lastY - y);
	}
	if (e.type == AppEventType.TouchesEnded && Math.abs(y - pressY) < TAP_SLOP) {
		tap(y);
	}
	lastY = y;
}

function init(): void {
	gfxSetup();
	setup2d();
	onAppEvent(onEvent);
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const width: float32 = (fbWidth() as float32) / dpiScale() - EDGE * 2.0;
	const rows = s.group();
	for (let i = 0; i < CARDS; i++) {
		const card = s.rect(width, CARD_HEIGHT, CARD).at(0.0, (i as float32) * (CARD_HEIGHT + GAP));
		card.setBoxStyle(rounded(14.0));
		const hue: float32 = (i as float32) / (CARDS as float32);
		const dot = s
			.rect(30.0, 30.0, rgba(0.25 + hue * 0.7, 0.75 - hue * 0.4, 0.95 - hue * 0.5, 1.0))
			.at(12.0, 12.0);
		dot.setBoxStyle(rounded(15.0));
		card.addChild(dot);
		card.addChild(s.label(`Message ${i + 1}`, 16.0, rgba(1.0, 1.0, 1.0, 1.0)).at(52.0, 8.0));
		card.addChild(s.label("Drawn by Void", 12.0, rgba(0.66, 0.70, 0.78, 1.0)).at(52.0, 29.0));
		rows.addChild(card);
		cards.push(card);
		marked.push(false);
	}
	s.add(rows);
	const bar = s.rect(width + EDGE * 2.0, TOP - 4.0, rgba(0.0, 0.0, 0.0, 1.0));
	bar.addChild(s.label("Inbox", 18.0, rgba(0.98, 0.62, 0.20, 1.0)).at(12.0, 5.0));
	s.add(bar);
	scene = s;
	list = rows;
	scrollTo(0.0);
}

function frame(): void {
	const s = scene;
	if (s !== null) {
		s.presentAt(dpiScale());
	}
}

export function startWatchList(): void {
	voidRun(208, 248, init, frame);
}
