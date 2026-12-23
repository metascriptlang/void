import * as pass from "../pass";
import * as pipelines from "../pipeline";
import * as resources from "../resources";
import { ResourceError } from "../status";
import { stop } from "../../types.ms";

export let natives: resources.VulkanResources = resources.closedResources();
export let programs: pipelines.VulkanPipelines = pipelines.openPipelines();
export let renderPasses: pass.RenderPassCache = pass.newRenderPassCache();

@noinline export function stopOnResource(call: string, error: ResourceError): never {
	match (error) {
		ResourceError.DeviceLost => stop(`vulkan: ${call} lost the device; recovering it needs the Vulkan window host, not built yet`),
		ResourceError.OutOfMemory => stop(`vulkan: ${call} ran out of device memory`),
	};
}

@inline export function ran(call: string, result: Result<void, ResourceError>): void {
	if (!result.ok) { stopOnResource(call, result.error); }
}

export function openStores(): void {
	natives = resources.openResources();
	programs = pipelines.openPipelines();
	renderPasses = pass.newRenderPassCache();
}

export function closePrograms(): void { pipelines.closePipelines(programs); }

export function closeStores(): void {
	if (renderPasses.work != 0) { resources.retire(natives, resources.RetiredKind.QueryPool, renderPasses.work, resources.NO_ALLOCATION); }
	const closed = resources.closeResources(natives);
	pass.closeRenderPasses(renderPasses);
	renderPasses = pass.newRenderPassCache();
	natives = resources.closedResources();
	if (!closed.ok) { stopOnResource("destroy", closed.error); }
}
