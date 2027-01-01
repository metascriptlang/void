import { Node, NodeKind, createNodeAt } from "std/meta";
import {
	Builtin,
	IoDirection,
	ResourceKind,
	ScalarKind,
	ShaderIo,
	ShaderModule,
	ShaderResource,
	ShaderStage,
} from "./ir";
import { ioLocation } from "./irWalk";
import { blockMembers } from "./layout";
import { OPEN_FEATURES } from "./openFeatures";
import { GPU_MAX_COLOR_ATTACHMENTS } from "../webgpu/types.ms";
import { ObjectFields, addField, arrayNode, integerNode, objectNode } from "./nodes";
import { AreaPrinter } from "./printCpu/areaPrinter";
import { CpuPrinter } from "./printCpu/cpuPrinter";
import { UniformBlock } from "./printCpu/cpuWriter";
import {
	binaryNode,
	castNode,
	computedLeaf,
	flagNode,
	identifier,
	leafScalars,
	literalLeaf,
	literalNode,
	memberNode,
	stepNode,
} from "./printCpu/leaf";
import { robust } from "./robust";

function isSameBlock(a: ShaderResource, b: ShaderResource): boolean {
	return (
		a.kind == ResourceKind.UniformBlock &&
		b.kind == ResourceKind.UniformBlock &&
		a.binding == b.binding &&
		(a.name == OPEN_FEATURES) == (b.name == OPEN_FEATURES)
	);
}

// The blocks at one binding are the layouts the rows of a table choose between, so they share
// their floats, as many as the largest has.
function blocksOf(m: ShaderModule): Result<UniformBlock[], string> {
	const out: UniformBlock[] = [];
	for (let i = 0; i < m.resources.length; i++) {
		const block = new UniformBlock();
		if (m.resources[i].kind == ResourceKind.UniformBlock) {
			block.members = try blockMembers(m, i as int32);
			const last = block.members[block.members.length - 1];
			block.floats = ((last.offset + last.count + 3) / 4) * 4;
		}
		out.push(block);
	}
	let floats = 0;
	for (let i = 0; i < out.length; i++) {
		const same = out.filter((_, k) => isSameBlock(m.resources[k], m.resources[i]));
		const most = same.map((block) => block.floats).reduce((a, b) => Math.max(a, b), 0);
		if (m.resources.slice(0, i).some((r) => isSameBlock(r, m.resources[i]))) {
			continue;
		}
		for (const block of same) {
			block.first = floats;
			block.floats = most;
		}
		floats += most;
	}
	return Result.ok(out);
}

function inputs(p: CpuPrinter, io: ShaderIo, first: int32, field: string): void {
	const scalars = leafScalars(p.module, io.type);
	const leaves = scalars.map((scalar, lane) => {
		const at = first + lane as int32;
		const moving = field == "varyings";
		const read = moving
			? p.varying(at)
			: computedLeaf(ScalarKind.F32, p.stageElement(field, at));
		const leaf = p.held(p.converted(read, scalar));
		leaf.varying = moving && scalar == ScalarKind.F32 ? at : -1;
		return leaf;
	});
	p.ios.push(leaves);
}

function interfaceOf(p: CpuPrinter): void {
	let varying = 0;
	let ordinal = 0;
	const vertex = p.stage == ShaderStage.Vertex;
	for (const io of p.module.ios) {
		if (io.stage != p.stage) {
			p.ios.push([]);
			continue;
		}
		const scalars = leafScalars(p.module, io.type);
		if (io.direction == IoDirection.Out) {
			p.ios.push(scalars.map((s) => p.variable(literalLeaf(s, 0.0))));
		} else if (io.builtin == Builtin.VertexIndex || io.builtin == Builtin.InstanceIndex) {
			const field = io.builtin == Builtin.VertexIndex ? "vertexIndex" : "instanceIndex";
			p.ios.push([
				p.held(
					computedLeaf(
						ScalarKind.U32,
						castNode(
							ScalarKind.U32,
							memberNode(identifier("stage", p.at), field, p.at),
							p.at,
						),
					),
				),
			]);
		} else if (io.builtin == Builtin.Position && !vertex) {
			p.ios.push(p.heldAll(p.pixelPlace()));
		} else if (io.builtin == Builtin.FrontFacing) {
			p.ios.push([p.held(p.frontFacing())]);
		} else if (io.builtin != Builtin.None) {
			p.fail("the builtin " + io.builtin.toString() + " as an input");
		} else if (vertex) {
			inputs(p, io, ioLocation(io, ordinal) * 4, "attributes");
			ordinal += 1;
		} else {
			inputs(p, io, varying, "varyings");
			varying += scalars.length;
		}
	}
}

function storeOutputs(p: CpuPrinter): int32 {
	let varying = 0;
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage != p.stage || io.direction != IoDirection.Out) {
			continue;
		}
		const field =
			p.stage == ShaderStage.Fragment
				? "color"
				: io.builtin == Builtin.Position
					? "position"
					: "varyings";
		if (
			(io.builtin != Builtin.None &&
				io.builtin != Builtin.Position &&
				io.builtin != Builtin.FragDepth) ||
			(field == "color" && io.location >= GPU_MAX_COLOR_ATTACHMENTS)
		) {
			p.fail("the output '" + io.name + "'");
		}
		if (io.builtin == Builtin.FragDepth) {
			const place = memberNode(identifier("stage", p.at), "depth", p.at);
			p.out.push(stepNode(binaryNode("=", place, p.use(p.ios[i][0]), p.at), p.at));
			continue;
		}
		const target = field == "color" && io.location > 0 ? io.location * 4 : 0;
		const first = field == "varyings" ? varying : target;
		for (let lane = 0; lane < p.ios[i].length; lane++) {
			const leaf = p.ios[i][lane];
			p.storeStage(
				field,
				first + lane,
				leaf.scalar == ScalarKind.F32
					? leaf
					: computedLeaf(ScalarKind.F32, castNode(ScalarKind.F32, p.use(leaf), p.at)),
			);
		}
		if (field == "varyings") {
			varying += p.ios[i].length;
		}
	}
	return varying;
}

struct StageFunction {
	node: Node;
	varyings: int32;
	derives: boolean;
}

function entryBody(p: CpuPrinter, m: ShaderModule, blocks: UniformBlock[]): void {
	p.module = m;
	p.blocks = blocks;
	const entry = m.entries.find((e) => e.stage == p.stage);
	if (entry == null) {
		p.fail("no " + p.stage.toString() + " entry");
		return;
	}
	interfaceOf(p);
	p.call(m.functions[entry.functionIndex], []);
}

function overStage(p: CpuPrinter, varyings: int32): Result<StageFunction, string> {
	if (p.error != "") {
		return Result.err("a CPU build cannot run " + p.error);
	}
	return Result.ok({
		node: createNodeAt(
			NodeKind.ArrowFunction,
			{
				arrowParams: ["stage"],
				arrowParamTypes: [""],
				arrowBody: createNodeAt(NodeKind.BlockStmt, { statements: p.out }, p.at.location),
				arrowFlags: "",
				arrowReturnType: "",
				arrowDefaults: [],
			},
			p.at.location,
		),
		varyings,
		derives: p.derives,
	});
}

function stageFunction(
	m: ShaderModule,
	stage: ShaderStage,
	blocks: UniformBlock[],
	at: Node,
): Result<StageFunction, string> {
	const p = new CpuPrinter(at);
	p.stage = stage;
	entryBody(p, m, blocks);
	const varyings = storeOutputs(p);
	p.give(literalNode(ScalarKind.Bool, 1.0, at));
	return overStage(p, varyings);
}

function areaFunction(
	m: ShaderModule,
	color: int32,
	blocks: UniformBlock[],
	at: Node,
): Result<StageFunction, string> {
	const p = new AreaPrinter(at);
	p.stage = ShaderStage.Fragment;
	entryBody(p, m, blocks);
	p.giveColor(p.ios[color]);
	return overStage(p, 0);
}

// The two stages of a linked program as a GPUCpuProgram literal. `withArea` asks for the function
// that answers for whole areas, which only a draw without a depth test uses.
export function cpuProgramNode(
	linked: ShaderModule,
	at: Node,
	withArea: boolean = true,
): Result<Node, string> {
	const m = robust(linked);
	const blocks = try blocksOf(m);
	const vertex = try stageFunction(m, ShaderStage.Vertex, blocks, at);
	const fragment = try stageFunction(m, ShaderStage.Fragment, blocks, at);
	const placed: Node[] = [];
	for (let i = 0; i < blocks.length; i++) {
		if (
			m.resources[i].kind != ResourceKind.UniformBlock ||
			m.resources[i].name == OPEN_FEATURES ||
			m.resources.slice(0, i).some((r) => isSameBlock(r, m.resources[i]))
		) {
			continue;
		}
		const block = new ObjectFields();
		addField(block, "binding", integerNode(m.resources[i].binding, at));
		addField(block, "first", integerNode(blocks[i].first, at));
		addField(block, "floats", integerNode(blocks[i].floats, at));
		placed.push(objectNode(block, at));
	}
	const program = new ObjectFields();
	addField(program, "vertex", vertex.node);
	addField(program, "fragment", fragment.node);
	addField(program, "derives", flagNode(fragment.derives, at));
	const setsDepth = m.ios.some(
		(io) => io.stage == ShaderStage.Fragment && io.builtin == Builtin.FragDepth,
	);
	addField(program, "setsDepth", flagNode(setsDepth, at));
	const color = m.ios.findIndex(
		(io) => io.stage == ShaderStage.Fragment && io.direction == IoDirection.Out,
	) as int32;
	if (withArea && !setsDepth && color >= 0) {
		addField(program, "area", (try areaFunction(m, color, blocks, at)).node);
	}
	const open = m.resources.findIndex((r) => r.name == OPEN_FEATURES);
	if (open >= 0) {
		addField(program, "firstFeature", integerNode(blocks[open].first, at));
	}
	addField(program, "varyings", integerNode(vertex.varyings, at));
	addField(program, "blocks", arrayNode(placed, at));
	return Result.ok(objectNode(program, at));
}
