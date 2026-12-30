import { FirstFrame } from "../host/firstFrame";
import { Views, ViewsPlatform } from "../host/views";
import { viewsScriptChurnOps, viewsScriptOps, viewsScriptRun } from "./viewsPortScript";
import { linesDigest } from "./fnvDigest";

// FNV-1a digests of the transcripts of seeds 1 to 8 (odd seeds plain, even seeds churn), 500 ops
// each, with the generation limit at 3, recorded from the C views.c before the port replaced it.
const VIEWS_PINS: string[] = [
	"3301042456",
	"2243240927",
	"909664956",
	"2118374890",
	"264483876",
	"3967493600",
	"1793616059",
	"644053808",
];

test "the host views reproduce the transcripts recorded from the C" {
	let bad: int32 = 0;
	for (let i: int32 = 0; i < VIEWS_PINS.length; i++) {
		const seed = i + 1;
		const ops = seed % 2 == 0 ? viewsScriptChurnOps(seed, 500) : viewsScriptOps(seed, 500);
		const got = linesDigest(viewsScriptRun(ops, 3));
		if (got != VIEWS_PINS[i]) {
			bad++;
			console.log(`DIFFERS seed ${seed}: ${got} vs ${VIEWS_PINS[i]}`);
		}
	}
	assert bad == 0;
}

test "a view id is refused after its view is destroyed, and a full table says so" {
	const lines = viewsScriptRun(viewsScriptChurnOps(2, 500), 3);
	let destroyed = 0;
	let full = 0;
	for (const line of lines) {
		if (line.includes("was destroyed; a view id names one view only")) { destroyed++; }
		if (line.includes("all 16 views are in use or retired")) { full++; }
	}
	assert destroyed > 0;
	assert full > 0;
}

class Surfaces extends ViewsPlatform {
	generation: int32 = 1;
	presents: int32 = 0;
	taken: boolean = true;
	deviceEnsure(): void {}
	runInit(init: () => void): void { init(); }
	surfaceCreate(slot: int32, native: int64, width: int32, height: int32): boolean { return true; }
	surfaceResize(slot: int32, width: int32, height: int32): void {}
	surfaceReady(slot: int32): boolean { return true; }
	surfaceAcquire(slot: int32): boolean { return true; }
	surfacePresent(slot: int32): boolean {
		this.presents++;
		return this.taken;
	}
	surfaceDestroy(slot: int32): void {}
	contextGeneration(): int32 { return this.generation; }
}

test "a frame is skipped only while the surface still shows the last picture" {
	const platform = new Surfaces();
	const views = new Views(platform);
	views.register((): void => {}, (): void => { if (!views.skip()) { views.present(); } });
	let view = views.create(1, 10, 10, 1.0);
	views.frame(view);
	assert platform.presents == 1;
	views.frame(view);
	views.resize(view, 10, 10, 2.0);
	views.frame(view);
	assert platform.presents == 1;
	views.resize(view, 20, 10, 2.0);
	views.frame(view);
	assert platform.presents == 2;
	platform.generation = 2;
	views.frame(view);
	assert platform.presents == 3;
	views.destroy(view);
	view = views.create(1, 20, 10, 2.0);
	views.frame(view);
	assert platform.presents == 4;
	views.frame(view);
	assert platform.presents == 4;
}

test "a frame the surface did not take is drawn again, not skipped" {
	const platform = new Surfaces();
	const views = new Views(platform);
	views.register((): void => {}, (): void => { if (!views.skip()) { views.present(); } });
	const view = views.create(1, 10, 10, 1.0);
	platform.taken = false;
	views.frame(view);
	views.frame(view);
	assert platform.presents == 2;
	platform.taken = true;
	views.frame(view);
	views.frame(view);
	assert platform.presents == 3;
}

test "a screen depth is asked for before the device is made, and refused after" {
	const views = new Views(new Surfaces());
	assert !views.depth;
	views.setDepth(true);
	assert views.depth;
	const _view = views.create(1, 10, 10, 1.0);
	let refused: string = "";
	try { views.setDepth(false); } catch (e) { refused = (e as Error).message; }
	assert refused.startsWith("setScreenDepth(false) after") && views.depth, refused;
}

test "a held first frame is drawn and not shown until every holder let go, and a later hold does nothing" {
	const platform = new Surfaces();
	const views = new Views(platform);
	views.first = new FirstFrame();
	let picture = false;
	let font = false;
	views.first.hold((): boolean => picture);
	views.first.hold((): boolean => font);
	let loadedIn: int32 = 0;
	let frames: int32 = 0;
	views.register((): void => {}, (): void => {
		frames++;
		if (frames == loadedIn) { font = true; }
		views.present();
	});
	const view = views.create(1, 10, 10, 1.0);
	picture = true;
	views.frame(view);
	assert platform.presents == 1 && !views.shows(view);
	picture = false;
	loadedIn = 2;
	views.frame(view);
	assert !views.shows(view);
	views.frame(view);
	assert views.shows(view);
	views.first.hold((): boolean => false);
	const second = views.create(2, 10, 10, 1.0);
	assert !views.shows(second);
	views.frame(second);
	assert views.shows(second) && views.shows(view);
}

test "a view shows once its surface took a frame, held or not" {
	const platform = new Surfaces();
	const views = new Views(platform);
	views.first = new FirstFrame();
	views.register((): void => {}, (): void => { views.present(); });
	const view = views.create(1, 10, 10, 1.0);
	platform.taken = false;
	views.frame(view);
	assert !views.shows(view);
	platform.taken = true;
	views.frame(view);
	views.resize(view, 20, 10, 1.0);
	assert views.shows(view);
}
