import { frame } from "./frame";
import { fail } from "./command";
import { ReplaySources, NO_SOURCES, JoinPlan, replay } from "./input";

class PreparedContext {
	plan: JoinPlan = new JoinPlan();
	sources: ReplaySources = NO_SOURCES;
	frameUploaded: boolean = false;
	frameSerial: int32 = 0;
	prepared: boolean = false;
	live: boolean = false;
}

const contexts: PreparedContext[] = [];

export function reserveContext(id: int32): void {
	while ((contexts.length as int32) <= id) { contexts.push(new PreparedContext()); }
}

export function releaseContext(id: int32): void {
	if (id < (contexts.length as int32)) { contexts[id] = new PreparedContext(); }
}

function contextAt(id: int32): PreparedContext {
	if (id >= (contexts.length as int32)) { fail(`void2d: context ${id} was never issued`); }
	return contexts[id];
}

export function void2dRememberContext(id: int32, live: boolean): void {
	if (id < 0) { fail(`void2d: cannot remember context ${id} — invalid id`); }
	const c: PreparedContext = contextAt(id);
	const held: JoinPlan = c.plan;
	c.plan = replay.pendingPlan;
	replay.pendingPlan = held;
	c.sources = replay.sources;
	c.frameUploaded = replay.uploaded;
	c.frameSerial = frame.serial;
	c.prepared = true;
	c.live = live;
}

export function void2dActivateContext(id: int32): boolean {
	if (id < 0 || id >= (contexts.length as int32) || !contexts[id].prepared) {
		fail(`void2d: cannot activate context ${id} — never prepared`);
	}
	const c: PreparedContext = contexts[id];
	if (c.frameSerial != frame.serial) {
		fail(
			`void2d: cannot activate context ${id} — prepared frame ${c.frameSerial} expired ` +
			`(current ${frame.serial})`,
		);
	}
	if (c.live && !c.frameUploaded) {
		fail(`void2d: cannot activate context ${id} — prepared draw has no uploaded sources`);
	}
	replay.screenPlan = c.plan;
	replay.sources = c.sources;
	replay.uploaded = c.live ? c.frameUploaded : false;
	return c.live;
}

export function forgetContexts(): void {
	for (const c of contexts) {
		c.sources = NO_SOURCES;
		c.prepared = false;
	}
}
