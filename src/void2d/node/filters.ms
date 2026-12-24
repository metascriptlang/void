import { Filter, FilterChain, FilterKind, TextureSource, noFilter, maskFilter } from "../types";
import { checkFilterChain } from "../filterPlan";
import { Shader2D, shaderBlockFloats, shaderName, shaderTextureCount } from "../programs.ms";
import { Changed } from "./records";
import { Scene2D } from "./store";
import { NodeRef, liveRow, markChanged } from "./nodeRef";
import { SMOOTH_CLAMP_SAMPLER } from "./shader";

export function filterChain(this n: NodeRef): FilterChain {
	return n.scene.filters[n.liveRow("filterChain")];
}

function putFilter(this s: Scene2D, i: int32, c: FilterChain): void {
	checkFilterChain(c);
	if (s.filters[i] == c) { return; }
	s.filters[i] = c;
	s.markChanged(i, Changed.Filter);
}

export function setFilter(this n: NodeRef, f: Filter): NodeRef {
	const steps: Vec<Filter> = f.kind === FilterKind.None || f.isIdentityStep() ? [] : [f];
	n.scene.putFilter(n.liveRow("setFilter"), { steps: steps });
	return n;
}

export function setFilters(this n: NodeRef, steps: Readonly<Span<Filter>>): NodeRef {
	let chain: Vec<Filter> = [];
	for (let k: int32 = 0; k < (steps.length as int32); k++) {
		if (!steps[k].isIdentityStep()) { chain.push(steps[k]); }
	}
	n.scene.putFilter(n.liveRow("setFilters"), { steps: chain });
	return n;
}

// The Mask filter step whose mask is this node's subtree (h2d.filter.Mask, `Mask.hx:54`):
// `host.setFilter(maskNode.asMaskFilter(false))`. The node must be in the host's scene, hidden,
// before the host in the tree and not one of its ancestors; the draw stops on a node that is not.
export function asMaskFilter(this mask: NodeRef, smoothAlpha: boolean): Filter {
	const i: int32 = mask.liveRow("asMaskFilter");
	mask.scene.maskSources[i] = true;
	return maskFilter(i, mask.id.generation, smoothAlpha);
}

// h2d.filter.Shader (`h2d/filter/Shader.hx:72-77`): the subtree's target shaded by the app's
// segment into a target of its own, then composited like a Blur step. The texture at `inputParam`
// is the step before's picture, and the one at `sourceParam` the subtree before any step.
export function shaderFilter(
	shader: Shader2D, block: Readonly<Span<float32>>, textures: TextureSource[] = [],
	inputParam: int32 = -1, samplers: Readonly<Span<int32>> = [], sourceParam: int32 = -1,
): Filter {
	const floats: int32 = shaderBlockFloats(shader.index);
	const count: int32 = shaderTextureCount(shader.index);
	const given: int32 = textures.length as int32;
	const params: int32 = given + (inputParam >= 0 ? 1 : 0) + (sourceParam >= 0 ? 1 : 0);
	if (shader.index <= 0 || (block.length as int32) != floats || params != count ||
		inputParam >= count || inputParam < -1 || sourceParam >= count || sourceParam < -1 ||
		(inputParam >= 0 && inputParam == sourceParam) ||
		(samplers.length > 0 && (samplers.length as int32) != given)) {
		console.log(`void2d: shaderFilter '${shaderName(shader.index)}' takes a block of ` +
			`${floats} floats and ${count} textures, given ${block.length} floats, ${given} ` +
			`textures besides input param ${inputParam} and source param ${sourceParam}, ` +
			`${samplers.length} samplers`);
		unreachable;
	}
	let copy: Vec<float32> = [];
	for (let k: int32 = 0; k < floats; k++) { copy.push(block[k]); }
	let views: Vec<uint32> = [];
	let smoothing: Vec<int32> = [];
	let next: int32 = 0;
	for (let t: int32 = 0; t < count; t++) {
		if (t == inputParam || t == sourceParam) {
			views.push(0);
			smoothing.push(SMOOTH_CLAMP_SAMPLER);
			continue;
		}
		const sampler: int32 = samplers.length > 0 ? samplers[next] : SMOOTH_CLAMP_SAMPLER;
		if (sampler < 0 || sampler > 3) {
			console.log(`void2d: shaderFilter '${shaderName(shader.index)}' given sampler ` +
				`${sampler}; a sampler index is 0 to 3`);
			unreachable;
		}
		views.push(textures[next].view());
		smoothing.push(sampler);
		next++;
	}
	return { ...noFilter(), kind: FilterKind.Shader, shader: shader.index, shaderBlock: copy,
		shaderViews: views, shaderSamplers: smoothing, shaderInput: inputParam,
		shaderSource: sourceParam };
}
