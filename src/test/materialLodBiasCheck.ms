import { glslIr, glslLinkedIr } from "../shader/emit";
import { BlockMember } from "../shader/blockMember";
import { ResourceKind } from "../shader/ir";
import { blockMembers } from "../shader/layout";
import { linkedProgram } from "../shader/link";
import { programEffects } from "../void3d/programEffects";
import {
	LOD_BIAS_LENGTH,
	LOD_BIAS_VALUE,
	MATERIAL_UNIFORM_SLOT,
	Program,
	ProgramKey,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_LENGTH,
	declares,
	lodBiasBase,
	uniformBlockLength,
	withLodBias,
} from "../void3d/gpu3d";
import { appendLodBias } from "../void3d/material";
import {
	litTexturedFs,
	litTexturedVs,
	unlitTexturedFs,
	unlitTexturedVs,
} from "../void3d/shader3d";

const LIT_VS = glslIr(litTexturedVs);
const LIT_FS = glslLinkedIr(litTexturedFs, litTexturedVs);
const UNLIT_VS = glslIr(unlitTexturedVs);
const UNLIT_FS = glslLinkedIr(unlitTexturedFs, unlitTexturedVs);

function members(vertex: string, fragment: string, entry: string, features: string[],
	block: string): BlockMember[] {
	const m = linkedProgram(vertex, fragment, features, programEffects("CORE", entry, features));
	if (!m.ok) { throw new Error("internal: " + entry + " does not link: " + m.error); }
	for (let i = 0; i < m.value.resources.length; i++) {
		const r = m.value.resources[i];
		if (r.kind != ResourceKind.UniformBlock || r.name != block) { continue; }
		const found = blockMembers(m.value, i);
		if (!found.ok) { throw new Error("internal: " + block + ": " + found.error); }
		return found.value;
	}
	throw new Error("internal: " + entry + " has no uniform block " + block);
}

function offsetOf(list: BlockMember[], name: string): int32 {
	for (const member of list) {
		if (member.name == name) { return member.offset; }
	}
	return -1;
}

test "a mip-bias key's block is the plain block and then one vec4 holding the bias" {
	const lit: ProgramKey = ProgramKey.of(Program.LitTextured).withLodBias();
	const unlit: ProgramKey = ProgramKey.of(Program.UnlitTextured).withLodBias();
	assert declares(lit) && declares(unlit), "declared";
	assert lodBiasBase(lit) == MATERIAL_UNIFORM_LENGTH, "lit base";
	assert lodBiasBase(unlit) == UNLIT_MATERIAL_UNIFORM_LENGTH, "unlit base";
	assert uniformBlockLength(lit, MATERIAL_UNIFORM_SLOT) == MATERIAL_UNIFORM_LENGTH + LOD_BIAS_LENGTH,
		"lit length";
	assert uniformBlockLength(unlit, MATERIAL_UNIFORM_SLOT) ==
		UNLIT_MATERIAL_UNIFORM_LENGTH + LOD_BIAS_LENGTH, "unlit length";
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured);
	assert uniformBlockLength(plain, MATERIAL_UNIFORM_SLOT) == MATERIAL_UNIFORM_LENGTH,
		"a key without the bias keeps its block";
	const litBlock = members(LIT_VS, LIT_FS, "litTexturedFs", ["LOD_BIAS"], "lodBiasMaterialParams");
	assert offsetOf(litBlock, "lodBias") == lodBiasBase(lit) + LOD_BIAS_VALUE, "lit member";
	const unlitBlock = members(UNLIT_VS, UNLIT_FS, "unlitTexturedFs", ["LOD_BIAS"],
		"lodBiasUnlitMaterialParams");
	assert offsetOf(unlitBlock, "lodBias") == lodBiasBase(unlit) + LOD_BIAS_VALUE, "unlit member";
}

test "the material's bias reaches the uniform block" {
	const key: ProgramKey = ProgramKey.of(Program.LitTextured).withLodBias();
	let values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	appendLodBias(values, key, 2.0);
	assert values.length == uniformBlockLength(key, MATERIAL_UNIFORM_SLOT), "length";
	assert values[lodBiasBase(key) + LOD_BIAS_VALUE] == 2.0, "bias";
}

function hasBlock(features: string[], block: string): boolean {
	const m = linkedProgram(LIT_VS, LIT_FS, features, programEffects("CORE", "litTexturedFs", features));
	if (!m.ok) { throw new Error("internal: litTexturedFs does not link: " + m.error); }
	for (const r of m.value.resources) {
		if (r.kind == ResourceKind.UniformBlock && r.name == block) { return true; }
	}
	return false;
}

test "only a mip-bias program reads the bias block" {
	assert hasBlock(["LOD_BIAS"], "lodBiasMaterialParams"), "bias program";
	assert !hasBlock([], "lodBiasMaterialParams"), "plain program";
	assert hasBlock([], "materialParams"), "plain program keeps its block";
}
