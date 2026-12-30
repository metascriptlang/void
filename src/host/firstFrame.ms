export class FirstFrame {
	waits: (() => boolean)[] = [];
	over: boolean = false;

	hold(ready: () => boolean): void {
		if (!this.over) { this.waits.push(ready); }
	}

	// Asked before a frame is drawn, so the frame that ends the wait has what `ready` answered for.
	held(): boolean {
		if (this.over) { return false; }
		this.waits = this.waits.filter((ready: () => boolean): boolean => !ready());
		this.over = this.waits.length == 0;
		return !this.over;
	}
}

export const firstFrame = new FirstFrame();

// What stands before the app stays until every `ready` has answered true once: the system's splash on
// Android and iOS, the page behind voidRun's canvas on the web. Frames run and draw under it, because an
// app loads in them, as under Flutter's deferFirstFrame (rendering/binding.dart:579-625 @f1019913). There
// is no time limit there either: a `ready` that waits for a file answers true when the file failed too. No
// effect once a frame was shown. A desktop host that shows its own window asks viewShows.
export function holdFirstFrame(ready: () => boolean): void { firstFrame.hold(ready); }
