// The host views of Void: a view id names one host surface for its whole life, and the frame
// sequence the host drives over it. The platform owns the surfaces, addressed by view slot.

import { formatG } from "../math/formatG";
import { FirstFrame, firstFrame } from "./firstFrame";

export const MAX_VIEWS: int32 = 16;
const SLOT_BITS: int32 = 5;
const SLOT_MASK: int32 = 31;
export const VIEW_LAST_GENERATION: int32 = (1 << 26) - 1;
const NO_VIEW: int32 = 0;

export abstract class ViewsPlatform {
	fail(message: string): never { throw new Error(message); }
	abstract deviceEnsure(): void;
	abstract runInit(init: () => void): void;
	abstract surfaceCreate(slot: int32, native: int64, width: int32, height: int32): boolean;
	abstract surfaceResize(slot: int32, width: int32, height: int32): void;
	abstract surfaceReady(slot: int32): boolean;
	abstract surfaceAcquire(slot: int32): boolean;
	// Whether the frame's picture went to the surface.
	abstract surfacePresent(slot: int32): boolean;
	abstract surfaceDestroy(slot: int32): void;
	contextGeneration(): int32 { return 0; }
	surfaceNative(slot: int32): int64 {
		throw new Error("ViewsPlatform.surfaceNative is not provided");
	}
}

function drawable(width: int32, height: int32, scale: float32): boolean {
	return width > 0 && height > 0 && scale > 0;
}

class ViewSlot {
	used: boolean = false;
	retired: boolean = false;
	generation: int32 = 0;
	width: int32 = 0;
	height: int32 = 0;
	scale: float32 = 0;
	shown: boolean = false;
	shownGeneration: int32 = 0;
	uncovered: boolean = false;
}

export class Views {
	platform: ViewsPlatform;
	first: FirstFrame = firstFrame;
	lastGeneration: int32;
	slots: ViewSlot[] = [];
	currentView: int32 = NO_VIEW;
	inited: boolean = false;
	deviceMade: boolean = false;
	samples: int32 = 1;
	depth: boolean = false;
	initClosure: () => void = (): void => {};
	frameClosure: () => void = (): void => {};
	pumpClosure: () => void = (): void => {};

	constructor(platform: ViewsPlatform, lastGeneration: int32 = VIEW_LAST_GENERATION) {
		this.platform = platform;
		this.lastGeneration = lastGeneration;
		for (let i: int32 = 0; i < MAX_VIEWS; i++) { this.slots.push(new ViewSlot()); }
	}

	slotOf(view: int32, operation: string): int32 {
		const index = (view & SLOT_MASK) - 1;
		if (view <= 0 || index < 0 || index >= MAX_VIEWS) {
			this.platform.fail(`${operation}: view ${view} does not exist`);
		}
		const slot = this.slots[index];
		const generation = view >> SLOT_BITS;
		if (slot.used && generation == slot.generation) { return index; }
		if (slot.retired || generation < slot.generation) {
			this.platform.fail(
				`${operation}: view ${view} was destroyed; a view id names one view only`,
			);
		}
		return this.platform.fail(`${operation}: view ${view} does not exist`);
	}

	currentSlot(operation: string): int32 {
		if (this.currentView == NO_VIEW) {
			this.platform.fail(
				`${operation} outside a view frame: ` +
					"call it between voidViewFrame's begin and commit",
			);
		}
		return (this.currentView & SLOT_MASK) - 1;
	}

	register(init: () => void, frame: () => void): void {
		this.initClosure = init;
		this.frameClosure = frame;
	}

	setSampleCount(count: int32): void {
		if (count != 1 && count != 2 && count != 4 && count != 8) {
			this.platform.fail(
				`voidViewsSetSampleCount(${count}): a swapchain takes 1, 2, 4 or 8 samples`,
			);
		}
		if (this.deviceMade) {
			this.platform.fail(
				`voidViewsSetSampleCount(${count}) after the first voidViewCreate: ` +
					`the device's pipelines are already made for ${this.samples} samples`,
			);
		}
		this.samples = count;
	}

	sampleCount(): int32 { return this.samples; }

	// Asks every screen this process opens for a depth buffer, which costs a screen its memory and is what
	// drawDepthToScreen fills. A GL window on Linux or Windows has one unasked.
	setDepth(asked: boolean): void {
		if (this.deviceMade) {
			this.platform.fail(
				`setScreenDepth(${asked}) after the first gfxSetup or voidViewCreate: ` +
					`the device's pipelines are already made ${this.depth ? "with" : "without"} a screen depth`,
			);
		}
		this.depth = asked;
	}

	ensureDevice(): void {
		this.platform.deviceEnsure();
		this.deviceMade = true;
	}

	setMessagePump(pump: () => void): void { this.pumpClosure = pump; }

	pumpMessages(): void { this.pumpClosure(); }

	refuseSize(call: string, width: int32, height: int32, scale: float32): never {
		return this.platform.fail(
			`${call}: ${width}x${height} at scale ${formatG(scale as float64)} is not a ` +
				"drawable size",
		);
	}

	refuseInsideFrame(call: string, view: int32): void {
		if (this.currentView == NO_VIEW) { return; }
		this.platform.fail(`${call}(${view}) inside the frame of view ${this.currentView}`);
	}

	freeSlot(): int32 {
		for (let i = 0; i < MAX_VIEWS; i++) {
			if (!this.slots[i].used && !this.slots[i].retired) { return i; }
		}
		return this.platform.fail(`voidViewCreate: all ${MAX_VIEWS} views are in use or retired`);
	}

	create(native: int64, width: int32, height: int32, scale: float32): int32 {
		if (!drawable(width, height, scale)) {
			this.refuseSize("voidViewCreate", width, height, scale);
		}
		const index = this.freeSlot();
		this.ensureDevice();
		if (!this.platform.surfaceCreate(index, native, width, height)) {
			this.platform.fail(
				`voidViewCreate: the platform could not make a ${width}x${height} surface`,
			);
		}
		const slot = this.slots[index];
		const generation = slot.generation == 0 ? 1 : slot.generation;
		slot.used = true;
		slot.retired = false;
		slot.generation = generation;
		slot.width = width;
		slot.height = height;
		slot.scale = scale;
		slot.shown = false;
		slot.uncovered = false;
		if (!this.inited) {
			this.inited = true;
			this.platform.runInit(this.initClosure);
		}
		return (generation << SLOT_BITS) | (index + 1);
	}

	resize(view: int32, width: int32, height: int32, scale: float32): void {
		const index = this.slotOf(view, "voidViewResize");
		const slot = this.slots[index];
		this.refuseInsideFrame("voidViewResize", view);
		if (!drawable(width, height, scale)) {
			this.refuseSize(`voidViewResize(${view})`, width, height, scale);
		}
		if (width != slot.width || height != slot.height) {
			this.platform.surfaceResize(index, width, height);
			slot.shown = false;
		}
		slot.width = width;
		slot.height = height;
		slot.scale = scale;
	}

	frame(view: int32): boolean {
		const index = this.slotOf(view, "voidViewFrame");
		this.refuseInsideFrame("voidViewFrame", view);
		this.pumpMessages();
		if (!this.platform.surfaceReady(index)) { return false; }
		if (!this.platform.surfaceAcquire(index)) { return false; }
		const held = this.firstFrameHeld();
		this.currentView = view;
		this.frameClosure();
		if (this.currentView != NO_VIEW) {
			this.platform.fail(`the frame closure for view ${view} returned without commit()`);
		}
		if (!held && this.slots[index].shown) { this.slots[index].uncovered = true; }
		return true;
	}

	firstFrameHeld(): boolean {
		try {
			return this.first.held();
		} catch (e) {
			const thrown = e as Error;
			return this.platform.fail(`a ready of holdFirstFrame threw ${thrown.name}: ${thrown.message}`);
		}
	}

	// Whether the view has shown a frame that nothing held back (holdFirstFrame).
	shows(view: int32): boolean { return this.slots[this.slotOf(view, "voidViewShows")].uncovered; }

	ready(view: int32): boolean {
		return this.platform.surfaceReady(this.slotOf(view, "voidViewReady"));
	}

	destroy(view: int32): void {
		const index = this.slotOf(view, "voidViewDestroy");
		this.refuseInsideFrame("voidViewDestroy", view);
		this.platform.surfaceDestroy(index);
		const slot = this.slots[index];
		const next = slot.generation == this.lastGeneration ? 0 : slot.generation + 1;
		slot.used = false;
		slot.retired = next == 0;
		slot.generation = next;
		slot.width = 0;
		slot.height = 0;
		slot.scale = 0;
	}

	swapChain(view: int32): int64 {
		return this.platform.surfaceNative(this.slotOf(view, "voidViewSwapChain"));
	}

	fbWidth(): int32 { return this.slots[this.currentSlot("fbWidth")].width; }
	fbHeight(): int32 { return this.slots[this.currentSlot("fbHeight")].height; }
	dpiScale(): float32 { return this.slots[this.currentSlot("dpiScale")].scale; }

	currentSurfaceSlot(): int32 { return this.currentSlot("beginPass"); }

	present(): void {
		const index = this.currentSlot("commit");
		this.currentView = NO_VIEW;
		this.slots[index].shown = this.platform.surfacePresent(index);
		this.slots[index].shownGeneration = this.platform.contextGeneration();
	}

	// Ends the frame without drawing it, so the screen keeps the last picture; false when this surface
	// has no picture of its own yet, and the frame has to draw.
	skip(): boolean {
		const slot = this.slots[this.currentSlot("skipFrame")];
		if (!slot.shown || slot.shownGeneration != this.platform.contextGeneration()) {
			return false;
		}
		this.currentView = NO_VIEW;
		return true;
	}

	usedSlot(index: int32): boolean { return this.slots[index].used; }
}
