// The host's side of appMaterialGuest.ms: a guest's family linked while the program runs, through
// the functions appMaterial links a ship build with, as hxsl.Cache links a Heaps shader list.

import { ResourceKind } from "../shader/ir";
import { addedSlots, linkedProgram } from "../shader/link";
import { programSource, shaderModuleDescriptor } from "../shader/descriptor";
import { ShaderTarget } from "../shader/layout";
import { buildTarget } from "../shader/buildTarget";
import { SegmentModule } from "../shader/program";
import { UNLIMITED_UNIFORM_BYTES, shaderBindingsRefusal } from "../webgpu/types.ms";
import { AppMaterialFamily, appMaterialFamily, rowStages } from "./appMaterialFamily";

const linked: Map<string, AppMaterialFamily> = new Map();

export function linkedSegmentModule(
	label: string,
	rowName: string,
	segments: string[],
	target: ShaderTarget,
): Result<SegmentModule, string> {
	const row = try rowStages(rowName);
	const texts = row.effects.concat(segments);
	const program = try linkedProgram(row.vertexText, row.fragmentText, row.features, texts);
	const source = try programSource(program, target);
	if (source.refusal != "") { return Result.err(source.refusal); }
	const refusal = shaderBindingsRefusal(source.reflection.bindings, false, UNLIMITED_UNIFORM_BYTES);
	if (refusal != "") { return Result.err(refusal); }
	const blocks = try addedSlots(program, row.vertexText, row.fragmentText, row.features, texts,
		ResourceKind.UniformBlock);
	if (blocks.length != 1) {
		return Result.err("its segments add " + String(blocks.length) + " uniform blocks, not one");
	}
	let views: Vec<int32> = [];
	let samplers: Vec<int32> = [];
	for (const slot of try addedSlots(program, row.vertexText, row.fragmentText, row.features, texts,
		ResourceKind.Texture)) { views.push(slot); }
	for (const slot of try addedSlots(program, row.vertexText, row.fragmentText, row.features, texts,
		ResourceKind.Sampler)) { samplers.push(slot); }
	return Result.ok({ module: shaderModuleDescriptor(label, source), views: views, samplers: samplers, vulkanModule: null });
}

// The same name, rows and segments give the same family back, so its programs are linked once.
export function linkAppMaterial(
	name: string,
	rowNames: string[],
	segments: string[],
): Result<AppMaterialFamily, string> {
	const key = [name, rowNames.join(" ")].concat(segments).join("\n");
	const held = linked.get(key);
	if (held !== undefined) { return Result.ok(held); }
	if (rowNames.length == 0) { return Result.err("appMaterial '" + name + "' names no program row"); }
	let modules: SegmentModule[] = [];
	for (const rowName of rowNames) {
		const made = linkedSegmentModule(name + "." + rowName, rowName, segments, buildTarget());
		if (!made.ok) {
			return Result.err("appMaterial '" + name + "', row '" + rowName + "': " + made.error);
		}
		if (modules.length > 0 && (made.value.views.length != modules[0].views.length ||
			made.value.samplers.length != modules[0].samplers.length)) {
			return Result.err("appMaterial '" + name + "': row '" + rowName +
				"' adds different textures than row '" + rowNames[0] + "'");
		}
		modules.push(made.value);
	}
	const family = appMaterialFamily(name, rowNames, modules);
	linked.set(key, family);
	return Result.ok(family);
}
