import { Tile } from "../types";
import { NO_IMAGE_STYLE } from "../imageStyle";
import { DrawKind, Changed, NO_FRAME, AnimFrames } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged, requireKind } from "./nodeRef";
import { sized } from "./rows";

export function frameIndex(this a: AnimFrames): int32 {
	if ((a.frames.length as int32) == 0) { return NO_FRAME; }
	return a.current;
}

export function frameDelayMs(this a: AnimFrames, index: int32): float32 {
	if ((a.delaysMs.length as int32) > 0) { return a.delaysMs[index] as float32; }
	if (a.fps <= 0.0) { return 0.0; }
	return 1000.0 / a.fps;
}

function cycleMs(a: AnimFrames): float32 {
	let total: float32 = 0.0;
	for (let i: int32 = 0; i < (a.frames.length as int32); i++) {
		total = total + a.frameDelayMs(i);
	}
	return total;
}

struct AnimLanding {
	current: int32;
	carryMs: float32;
	cycles: int32;
	ended: boolean;
}

// The frame a playing Anim shows after dt more seconds, and the milliseconds carried into it.
function landing(this a: AnimFrames, dt: float32): AnimLanding {
	const len: int32 = a.frames.length as int32;
	const total: float32 = cycleMs(a);
	if (total <= 0.0 || a.ended) {
		return { current: a.current, carryMs: a.carryMs, cycles: 0, ended: a.ended };
	}
	const step: float32 = dt * a.speed;
	let wide: float64 = (a.carryMs as float64) + (step as float64) * 1000.0;
	let cycles: int32 = 0;
	if (a.looping) {
		const whole: float64 = Math.floor(wide / (total as float64));
		cycles = whole as int32;
		wide = wide - whole * (total as float64);
	}
	let carry: float32 = wide as float32;
	let current: int32 = a.current;
	let delay: float32 = a.frameDelayMs(current);
	let ended: boolean = false;
	while (carry >= delay) {
		carry = carry - delay;
		if (current + 1 < len) {
			current = current + 1;
		} else if (a.looping) {
			current = 0;
			cycles = cycles + 1;
		} else {
			carry = 0.0;
			cycles = cycles + 1;
			ended = true;
			break;
		}
		delay = a.frameDelayMs(current);
	}
	return { current: current, carryMs: carry, cycles: cycles, ended: ended };
}

export function advanceAnim(this s: Scene2D, payload: int32, dt: float32): void {
	if (dt < 0.0) {
		console.log(`void2d: an Anim was advanced by ${dt} s; time only moves forward`);
		unreachable;
	}
	if (s.anims[payload].paused || (s.anims[payload].frames.length as int32) == 0) { return; }
	s.anims[payload].clock = s.anims[payload].clock + dt * s.anims[payload].speed;
	const landed: AnimLanding = s.anims[payload].landing(dt);
	s.anims[payload].current = landed.current;
	s.anims[payload].carryMs = landed.carryMs;
	s.anims[payload].cycles = s.anims[payload].cycles + landed.cycles;
	if (landed.ended) { s.anims[payload].ended = true; }
}

// Seconds of advanceAnim after which the shown frame changes; Infinity when it never will:
// paused, still, one frame, a stopped one-shot, or a loop whose other frames all last 0 ms.
export function animDueSeconds(this a: AnimFrames): float32 {
	const len: int32 = a.frames.length as int32;
	const total: float32 = cycleMs(a);
	if (a.paused || a.speed <= 0.0 || len < 2 || total <= 0.0) { return Infinity as float32; }
	const delay: float32 = a.frameDelayMs(a.current);
	if (a.looping ? delay >= total : a.current == len - 1) { return Infinity as float32; }
	const left: float32 = delay > a.carryMs ? delay - a.carryMs : 0.0;
	let due: float32 = (((left as float64) / 1000.0) / (a.speed as float64)) as float32;
	let nudge: float32 = (due > 0.000001 ? due : 0.000001) * 0.0000001;
	for (let k: int32 = 0; a.landing(due).current == a.current; k++) {
		if (k == 64) {
			console.log(`void2d: an Anim on frame ${a.current} with ${a.carryMs} ms carried never changes frame`);
			unreachable;
		}
		due = due + nudge;
		nudge = nudge * 2.0;
	}
	return due;
}

export function anim(this s: Scene2D, frames: Tile[], fps: float32): NodeRef {
	const row: AnimFrames = {
		frames: frames, fps: fps, clock: 0.0, imageStyle: NO_IMAGE_STYLE,
		delaysMs: [], speed: 1.0, looping: true, paused: false, current: 0, carryMs: 0.0,
		cycles: 0, ended: false,
	};
	let payload: int32 = s.anims.length as int32;
	if ((s.freeAnims.length as int32) > 0) {
		payload = s.freeAnims.pop();
		s.anims[payload] = row;
	} else {
		s.anims.push(row);
	}
	const first: boolean = (frames.length as int32) > 0;
	const w: float32 = first ? frames[0].w : 0.0;
	const h: float32 = first ? frames[0].h : 0.0;
	return s.refOf(s.sized(DrawKind.Anim, payload, w, h));
}

export function animFrames(this n: NodeRef): AnimFrames {
	const i: int32 = n.liveRow("animFrames");
	requireKind(n, i, DrawKind.Anim, "animFrames", "frames");
	return n.scene.anims[n.scene.payloads[i]];
}

export function setFrame(this n: NodeRef, index: int32): NodeRef {
	const i: int32 = n.liveRow("setFrame");
	requireKind(n, i, DrawKind.Anim, "setFrame", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const len: int32 = row.frames.length as int32;
	if (index < 0 || index >= len) {
		console.log(`void2d: setFrame(${index}) on an Anim of ${len} frames`);
		unreachable;
	}
	const shown: int32 = row.frameIndex();
	s.anims[s.payloads[i]] = { ...row, current: index, carryMs: 0.0, ended: false };
	if (index != shown) { s.markChanged(i, Changed.Content); }
	return n;
}

export function setFrameDelays(this n: NodeRef, delaysMs: Vec<int32>): NodeRef {
	const i: int32 = n.liveRow("setFrameDelays");
	requireKind(n, i, DrawKind.Anim, "setFrameDelays", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const count: int32 = delaysMs.length as int32;
	const len: int32 = row.frames.length as int32;
	if (count != 0 && count != len) {
		console.log(`void2d: setFrameDelays got ${count} delays for an Anim of ${len} frames`);
		unreachable;
	}
	for (let k: int32 = 0; k < count; k++) {
		if (delaysMs[k] <= 0) {
			console.log(`void2d: setFrameDelays frame ${k} has a delay of ${delaysMs[k]} ms`);
			unreachable;
		}
	}
	s.anims[s.payloads[i]] = { ...row, delaysMs: delaysMs, carryMs: 0.0 };
	return n;
}

export function setFrames(this n: NodeRef, frames: Tile[]): NodeRef {
	const i: int32 = n.liveRow("setFrames");
	requireKind(n, i, DrawKind.Anim, "setFrames", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const delays: int32 = row.delaysMs.length as int32;
	const len: int32 = frames.length as int32;
	if (delays != 0 && delays != len) {
		console.log(`void2d: setFrames got ${len} frames for an Anim holding ${delays} frame delays`);
		unreachable;
	}
	s.anims[s.payloads[i]] = { ...row, frames: frames, current: 0, carryMs: 0.0, ended: false };
	s.markChanged(i, Changed.Content);
	return n;
}

export function setFps(this n: NodeRef, fps: float32): NodeRef {
	const i: int32 = n.liveRow("setFps");
	requireKind(n, i, DrawKind.Anim, "setFps", "frames");
	if (!(fps >= 0.0)) {
		console.log(`void2d: setFps(${fps}) on an Anim; a frame rate is 0 or more`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], fps: fps, carryMs: 0.0 };
	return n;
}

export function setSpeed(this n: NodeRef, speed: float32): NodeRef {
	const i: int32 = n.liveRow("setSpeed");
	requireKind(n, i, DrawKind.Anim, "setSpeed", "frames");
	if (speed < 0.0) {
		console.log(`void2d: setSpeed(${speed}) on an Anim; a speed is 0 or more`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], speed: speed };
	return n;
}

export function setLooping(this n: NodeRef, looping: boolean): NodeRef {
	const i: int32 = n.liveRow("setLooping");
	requireKind(n, i, DrawKind.Anim, "setLooping", "frames");
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], looping: looping, ended: false };
	return n;
}

export function setPaused(this n: NodeRef, paused: boolean): NodeRef {
	const i: int32 = n.liveRow("setPaused");
	requireKind(n, i, DrawKind.Anim, "setPaused", "frames");
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], paused: paused };
	return n;
}
