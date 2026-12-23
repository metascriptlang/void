import { imageCache } from "../assets/imageLoad";
import { closeTestDevice, openTestDevice } from "./drawHelpers";

let limitBefore: int64 = 0;

// The cache keeps a released picture without its pixels, which would come back a frame later.
export function openAlone(): void {
	limitBefore = imageCache().idleLimit;
	imageCache().limitIdle(0);
	openTestDevice();
}

export function closeAlone(): void {
	closeTestDevice();
	imageCache().limitIdle(limitBefore);
}
