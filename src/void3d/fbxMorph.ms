// The sliders of a morphed FBX mesh.

// A slider of a mesh: at `full[i]` percent it is the shape `first + i`.
export struct FbxChannel {
	object: int32;
	first: int32;
	full: Vec<float64>;
	percent: float64;
}

// A node of the document that draws a morphed mesh, whose weights a clip may move.
export interface MorphNode {
	node: int32;
	channels: FbxChannel[];
	shapeCount: int32;
}

// How much of each shape a channel shows, which is a mix of the two its percent lies between
// (ufbx.c ufbxi_update_blend_channel).
export function mixShapes(channel: FbxChannel, percent: float64, ref weights: Vec<float64>): void {
	const count = channel.full.length as int32;
	for (let i = 0; i < count; i++) { weights[channel.first + i] = 0.0; }
	let negatives: int32 = 0;
	for (const full of channel.full) { negatives += full < 0.0 ? 1 : 0; }
	let before: int32 = -1;
	let after: int32 = -1;
	const step: int32 = percent > 0.0 ? 1 : -1;
	let at = percent > 0.0 ? negatives : negatives - 1;
	while (at >= 0 && at < count) {
		before = after;
		after = at;
		if (channel.full[at] * (step as float64) > percent * (step as float64)) { break; }
		at += step;
	}
	// Below zero with no shape there, the first shape is taken off.
	if (after < 0) {
		if (percent != 0.0 && count > 0 && channel.full[0] != 0.0) {
			weights[channel.first] = percent / channel.full[0];
		}
		return;
	}
	const from = before < 0 ? 0.0 : channel.full[before];
	const run = channel.full[after] - from;
	if (run == 0.0) { return; }
	const share = (percent - from) / run;
	if (before >= 0) { weights[channel.first + before] = 1.0 - share; }
	weights[channel.first + after] = share;
}
