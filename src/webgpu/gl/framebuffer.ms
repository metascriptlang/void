import { GPU_MAX_COLOR_ATTACHMENTS } from "../types.ms";
import { slotIndex, textureRecords, viewRecords } from "../pool.ms";
import {
	FramebufferTargets,
	checkedComplete,
	forgetTargets,
	noteComplete,
} from "./completeTargets";
import {
	GL_COLOR_ATTACHMENT0,
	GL_DEPTH_ATTACHMENT,
	GL_DEPTH_STENCIL_ATTACHMENT,
	GL_FRAMEBUFFER,
	GL_FRAMEBUFFER_COMPLETE,
	GL_RENDERBUFFER,
	GL_TEXTURE_2D_ARRAY,
	GL_TEXTURE_3D,
} from "./constants";
import { pass } from "./passState";
import { setFramebufferSrgb } from "./profile";
import { stop } from "./stop";
import { imageTarget, textures } from "./texture";
import { ViewDimension, views } from "./view";
import {
	oglBindFramebuffer,
	oglCheckFramebufferStatus,
	oglCreateFramebuffer,
	oglDeleteFramebuffer,
	oglDrawBuffers,
	oglFramebufferDetach,
	oglFramebufferRenderbuffer,
	oglFramebufferTexture2D,
	oglFramebufferTextureLayer,
} from "./glCalls";

export let framebuffer: uint32 = 0;
export let readFramebuffer: uint32 = 0;

export function openFramebuffers(): void {
	framebuffer = oglCreateFramebuffer();
	readFramebuffer = oglCreateFramebuffer();
}

export function closeFramebuffers(): void {
	oglDeleteFramebuffer(framebuffer);
	forgetTargets();
	oglDeleteFramebuffer(readFramebuffer);
	framebuffer = 0;
	readFramebuffer = 0;
}

export function bindOffscreenFramebuffer(): void {
	setFramebufferSrgb(true);
	oglBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = GL_COLOR_ATTACHMENT0 + i;
		if (pass.colorViews[i] == 0) {
			oglFramebufferDetach(attachment);
			continue;
		}
		const v = viewRecords.slotIndex(pass.colorViews[i]);
		attachView(
			attachment,
			v,
			views[v].dimension == ViewDimension.ThreeD
				? pass.colorSlices[i]
				: viewRecords.slots[v].baseLayer,
		);
	}
	if (pass.depthView != 0) {
		const v = viewRecords.slotIndex(pass.depthView);
		oglFramebufferDetach(GL_DEPTH_ATTACHMENT);
		oglFramebufferDetach(GL_DEPTH_STENCIL_ATTACHMENT);
		attachView(
			pass.depthStencil ? GL_DEPTH_STENCIL_ATTACHMENT : GL_DEPTH_ATTACHMENT,
			v,
			viewRecords.slots[v].baseLayer,
		);
	} else {
		oglFramebufferDetach(GL_DEPTH_STENCIL_ATTACHMENT);
	}
	const targets: FramebufferTargets = {
		colors: pass.colorViews,
		slices: pass.colorSlices,
		depth: pass.depthView,
		depthStencil: pass.depthStencil,
	};
	if (!checkedComplete(targets)) {
		stopOnIncomplete("the render pass framebuffer");
		noteComplete(targets);
	}
	oglDrawBuffers(GPU_MAX_COLOR_ATTACHMENTS, pass.colorMask);
}

function stopOnIncomplete(what: string): void {
	const status = oglCheckFramebufferStatus();
	if (status != GL_FRAMEBUFFER_COMPLETE) {
		stop(`${what} is incomplete (status 0x${status.toString(16)})`);
	}
}

function attachView(attachment: int32, v: int32, layer: int32): void {
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	const target = textures[t].target;
	const name = textures[t].names[0];
	if (target == GL_RENDERBUFFER) {
		oglFramebufferRenderbuffer(attachment, name);
	} else if (target == GL_TEXTURE_2D_ARRAY || target == GL_TEXTURE_3D) {
		oglFramebufferTextureLayer(attachment, name, viewRecords.slots[v].baseMip, layer);
	} else {
		oglFramebufferTexture2D(
			attachment,
			imageTarget(target, viewRecords.slots[v].baseLayer),
			name,
			viewRecords.slots[v].baseMip,
		);
	}
}

@noinline export function resolveView(attachment: int32, resolveId: uint32): uint32 {
	if (resolveId == 0) { return 0; }
	const r = viewRecords.slotIndex(resolveId);
	if (viewRecords.slots[r].swapchain) {
		stop(
			`colorAttachments[${attachment}].resolveTarget is the canvas, which GL draws only ` +
				"through framebuffer 0",
		);
	}
	if (views[r].resolveFramebuffer == 0) {
		const resolveFramebuffer = oglCreateFramebuffer();
		oglBindFramebuffer(GL_FRAMEBUFFER, resolveFramebuffer);
		attachView(GL_COLOR_ATTACHMENT0, r, viewRecords.slots[r].baseLayer);
		stopOnIncomplete("the resolve framebuffer");
		oglDrawBuffers(1, 1);
		views[r].resolveFramebuffer = resolveFramebuffer;
	}
	return resolveId;
}
