import { vulkanFormatOptimalFeatures } from "../vulkan.h";
import { d24s8Format, depthStencilNative } from "../conv";
import { closeDescriptors } from "../descriptor";
import { closeQueue, openQueue } from "../queue";
import { ResourceError, VULKAN_OK, stopOnVulkan } from "../status";
import { retireCanvas } from "./canvas";
import { closedMemory, memoryDevice } from "./placement";
import { freeRetired, retire } from "./retire";
import {
	NO_BUFFER,
	NO_PAGE,
	NO_TEXTURE,
	NO_VIEW,
	RetiredKind,
	VulkanResources,
	resourcesOn,
} from "./state";
import { submit, wait } from "./submission";

export function closedResources(): VulkanResources {
	return resourcesOn(closedMemory(), 0);
}

export function openResources(): VulkanResources {
	let r = resourcesOn(memoryDevice(), depthStencilNative(vulkanFormatOptimalFeatures(d24s8Format())));
	if (openQueue(r.commandQueue) != VULKAN_OK) { stopOnVulkan(); }
	return r;
}

export function closeResources(ref r: VulkanResources): Result<void, ResourceError> {
	retireCanvas(r);
	const submitted = submit(r);
	const drained: Result<uint64, ResourceError> = submitted.ok ? wait(r, submitted.value) : Result.err(submitted.error);
	if (r.page.native != 0) { retire(r, RetiredKind.Page, r.page.native, r.page.memory); }
	r.page = NO_PAGE;
	for (const page of r.freePages) { retire(r, RetiredKind.Page, page.native, page.memory); }
	r.freePages.length = 0;
	for (const retired of r.retired) { freeRetired(r, retired); }
	r.retired.length = 0;
	closeDescriptors(r.descriptors);
	closeQueue(r.commandQueue);
	r.buffers = [NO_BUFFER];
	r.textures = [NO_TEXTURE];
	r.views = [NO_VIEW];
	r.samplers = [0];
	if (!drained.ok) { return Result.err(drained.error); }
	return Result.ok(null);
}
