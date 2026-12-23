import { LAYOUT_SHADER_READ_ONLY, LAYOUT_TRANSFER_SRC, STAGE_TRANSFER } from "../constants";
import { StateTracker, TextureWrite, addImageBarrier, textureDependency } from "./state";

export function endPassKeepingSampled(ref t: StateTracker): void {
	let kept: Vec<TextureWrite> = [];
	let settling: Vec<TextureWrite> = [];
	for (const write of t.writtenTextures) {
		if (write.rest.layout == LAYOUT_SHADER_READ_ONLY) {
			kept.push(write);
		} else {
			settling.push(write);
		}
	}
	t.writtenTextures = settling;
	endPass(t);
	t.writtenTextures = kept;
	t.pass += 1;
}

export function endPass(ref t: StateTracker): void {
	for (const write of t.writtenBuffers) {
		t.sourceStages |= write.stages;
		t.targetStages |= write.rest.stages;
		t.sourceAccess |= write.access;
		t.targetAccess |= write.rest.access;
	}
	t.writtenBuffers.length = 0;
	t.copyBuffers.length = 0;
	for (const write of t.writtenTextures) {
		t.sourceStages |= write.stages;
		t.targetStages |= write.rest.stages;
		textureDependency(
			t,
			write.id,
			write.mip,
			write.rest.aspect,
			write.access,
			write.rest.access,
			write.layout,
			write.rest.layout,
		);
		if (write.layout == write.rest.layout) { t.settledTextures.push(write); }
	}
	t.writtenTextures.length = 0;
	for (const copy of t.copyTextures) {
		if (copy.rest.layout != LAYOUT_TRANSFER_SRC) {
			t.sourceStages |= STAGE_TRANSFER;
			t.targetStages |= copy.rest.stages;
			addImageBarrier(
				t,
				copy.id,
				copy.mip,
				copy.rest.aspect,
				0,
				copy.rest.access,
				LAYOUT_TRANSFER_SRC,
				copy.rest.layout,
			);
		}
	}
	t.copyTextures.length = 0;
}
