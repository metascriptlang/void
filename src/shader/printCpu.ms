import { Node, NodeKind, createNodeAt } from "std/meta";
import {
	Builtin,
	IoDirection,
	ResourceKind,
	ScalarKind,
	ShaderIo,
	ShaderModule,
	ShaderStage,
} from "./ir";
import { ioLocation } from "./irWalk";
import { blockMembers } from "./layout";
import { ObjectFields, addField, arrayNode, integerNode, objectNode } from "./nodes";
import { AreaPrinter } from "./printCpu/areaPrinter";
import { CpuPrinter } from "./printCpu/cpuPrinter";
import { UniformBlock } from "./printCpu/cpuWriter";
import {
	castNode,
	computedLeaf,
	identifier,
	leafScalars,
	literalLeaf,
	literalNode,
	memberNode,
} from "./printCpu/leaf";
import { robust } from "./robust";

function blocksOf(m: ShaderModule): Result<UniformBlock[], string> {
	let floats = 0;
	const out: UniformBlock[] = [];
	for (let i = 0; i < m.resources.length; i++) {
		const block = new UniformBlock();
		if (m.resources[i].kind == ResourceKind.UniformBlock) {
			block.first = floats;
			block.members = try blockMembers(m, i as int32);
			const last = block.members[block.members.length - 1];
			block.floats = ((last.offset + last.count + 3) / 4) * 4;
			floats += block.floats;
		}
		out.push(block);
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
			(io.builtin != Builtin.None && io.builtin != Builtin.Position) ||
			(field == "color" && io.location > 0)
		) {
			p.fail("the output '" + io.name + "'");
		}
		const first = field == "varyings" ? varying : 0;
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
	blocks: UniformBlock[],
	at: Node,
): Result<StageFunction, string> {
	const p = new AreaPrinter(at);
	p.stage = ShaderStage.Fragment;
	entryBody(p, m, blocks);
	const color = m.ios.findIndex(
		(io) => io.stage == ShaderStage.Fragment && io.direction == IoDirection.Out,
	);
	p.giveColor(p.ios[color]);
	return overStage(p, 0);
}

// The two stages of a linked program as a GPUCpuProgram literal.
export function cpuProgramNode(linked: ShaderModule, at: Node): Result<Node, string> {
	const m = robust(linked);
	const blocks = try blocksOf(m);
	const vertex = try stageFunction(m, ShaderStage.Vertex, blocks, at);
	const fragment = try stageFunction(m, ShaderStage.Fragment, blocks, at);
	const area = try areaFunction(m, blocks, at);
	const placed: Node[] = [];
	for (let i = 0; i < blocks.length; i++) {
		if (m.resources[i].kind != ResourceKind.UniformBlock) {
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
	addField(program, "area", area.node);
	addField(program, "varyings", integerNode(vertex.varyings, at));
	addField(program, "blocks", arrayNode(placed, at));
	return Result.ok(objectNode(program, at));
}
