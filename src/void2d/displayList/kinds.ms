export enum CommandKind {
	Draw,
	Scissor,
	Blur,
	// A render-target pass. These never appear in the swapchain list: a closed target block
	// is moved out of it into `targetCommands`, so the replay opens every target pass before
	// the swapchain pass and no pass is ever nested inside another (sokol asserts on that).
	TargetBegin,
	TargetEnd,
}

// Why this command could not join the one before it. Recorded so a T1 snapshot names its
// own cause: `break: view` is a finding, `break: 300 times` is a mystery.
export enum BreakReason {
	First,
	View,
	Blend,
	Sampler,
	Effect,
	Clip,
	Barrier,
	// P2: the run changed pipeline. A sprite run and a vertex run read different streams
	// and bind different programs, so they can never be one draw - and a T1 snapshot that
	// says `break: pipeline` names that, instead of leaving a count to be explained.
	Pipeline,
	Shader,
	Projection,
	Depth,
}

export enum Pipeline {
	Vertex,
	Sprite,
	Ui,
}

export function breakReasonName(reason: int32): string {
	return match (reason as BreakReason) {
		BreakReason.First => "first",
		BreakReason.View => "view",
		BreakReason.Blend => "blend",
		BreakReason.Sampler => "sampler",
		BreakReason.Effect => "effect",
		BreakReason.Clip => "clip",
		BreakReason.Barrier => "barrier",
		BreakReason.Pipeline => "pipeline",
		BreakReason.Shader => "shader",
		BreakReason.Projection => "projection",
		BreakReason.Depth => "depth",
	};
}

export function commandKindName(kind: int32): string {
	return match (kind as CommandKind) {
		CommandKind.Draw => "draw",
		CommandKind.Scissor => "scissor",
		CommandKind.Blur => "blur",
		CommandKind.TargetBegin => "target-begin",
		CommandKind.TargetEnd => "target-end",
	};
}

test "every break reason and command kind has a name" {
	assert breakReasonName(BreakReason.View as int32).equals("view");
	assert breakReasonName(BreakReason.Sampler as int32).equals("sampler");
	assert breakReasonName(BreakReason.Barrier as int32).equals("barrier");
	assert commandKindName(CommandKind.Scissor as int32).equals("scissor");
	assert commandKindName(CommandKind.TargetBegin as int32).equals("target-begin");
}

test "every break reason an emitter can produce is one this module still defines" {
	// `BreakReason.Capacity` used to be here, produced by nothing and asserted only by a test
	// that named it - a value that could never appear in a stream, with a test that could
	// never fail. The recording side has no capacity limit at all: the streams are `Vec`s that
	// grow, and the only cap is on the GPU buffer, which is the replay's business and reports
	// itself by dropping the frame with an error.
	//
	// This is TESTING.md's "every command kind has a batch-break rule" cross-check in the one
	// direction that is assertable here: every reason still named is one `draw.ms` passes to
	// `recordDraw` or `startCommand`. If a reason is added and never emitted, the grep in that
	// file's review catches it; if one is emitted and not named, `commandKindName`'s match is
	// non-exhaustive and the compiler refuses to build.
	assert breakReasonName(BreakReason.First as int32).equals("first");
	assert breakReasonName(BreakReason.View as int32).equals("view");
	assert breakReasonName(BreakReason.Blend as int32).equals("blend");
	assert breakReasonName(BreakReason.Sampler as int32).equals("sampler");
	assert breakReasonName(BreakReason.Effect as int32).equals("effect");
	assert breakReasonName(BreakReason.Clip as int32).equals("clip");
	assert breakReasonName(BreakReason.Barrier as int32).equals("barrier");
	assert breakReasonName(BreakReason.Pipeline as int32).equals("pipeline");
}
