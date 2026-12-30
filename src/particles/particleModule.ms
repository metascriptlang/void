// An app's own simulation module, written once as a MetaScript function and run on whichever target
// has the system, as VFX Graph's Custom HLSL block is on its one (CustomHLSL.cs @09e812d):
//
//   function swirl(p: SimParticle, m: ModuleInput): SimParticle { ... }
//   particleModule(swirlModule, swirl);
//   asset.modules.push({ module: swirlModule, values: [vec4f(2.0, 0.0, 0.0, 0.0)] });
//
// It sees each live particle after the asset's own modules moved it, and what it returns of the
// position, velocity and age is stored. The function is in the shader vocabulary (docs/SHADER.md),
// which has no spread; moved(p, position, velocity) returns the rest of `p` as it came.

import { DeclKind, Node, NodeKind, createNodeAt } from "std/meta";
import { Column, SimParticle, Word } from "./simBlocks";
import { AGE, LIFETIME, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z } from "./columns";
import { Vec3f, Vec4f, saturate, vec2i, vec2u, vec3f, vec4f } from "../shader/std";

export const MODULE_VALUES: int32 = 4;

export struct ModuleInput {
	// The step's seconds, the system's seconds since it began to play, and the particle's age over
	// its lifetime.
	dt: float32;
	time: float32;
	tN: float32;
	seed: uint32;
	// The use's values, the app's own.
	a: Vec4f;
	b: Vec4f;
	c: Vec4f;
	d: Vec4f;
}

export function moved(p: SimParticle, position: Vec3f, velocity: Vec3f): SimParticle {
	return {
		position, velocity, move: p.move, age: p.age, lifetime: p.lifetime, pending: p.pending,
	};
}

export type ModuleStep = (p: SimParticle, m: ModuleInput) => SimParticle;

struct ParticleModule {
	program: int32;
	step: ModuleStep;
}

let modules: Vec<ParticleModule> = [];

// Answers the module's number for an asset; particleModule calls it.
export function addParticleModule(program: int32, step: ModuleStep): int32 {
	modules.push({ program, step });
	return (modules.length as int32) - 1;
}

export function particleModuleCount(): int32 { return modules.length as int32; }
export function particleModuleProgram(module: int32): int32 { return modules[module].program; }
export function runParticleModule(module: int32, p: SimParticle, m: ModuleInput): SimParticle {
	return modules[module].step(p, m);
}

export struct ModuleParams {
	// x the columns' stride, y the alive list's counter, z the step, w the system's time.
	shape: Vec4f;
	a: Vec4f;
	b: Vec4f;
	c: Vec4f;
	d: Vec4f;
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser)) {
	import { ALIVE_ARGS_OFFSET, COUNT_ALIVE, GpuSimState, SimInput, cell } from "./gpuExecutor";
	import { bindKernel } from "./gpuKernel";
	import { Counter } from "./stepBindings";
	import { shaderCompute } from "../shader/program";
	import { access, atomicLoad, binding } from "../shader/std";
	import {
		applyComputeUniformsOf, beginComputePass, computeDispatchIndirect, endComputePass,
	} from "../gpu/doorCompute.ms";

	export struct ModuleBindings {
		@binding(0) params: ModuleParams;
		@binding(0) @access(read_write) columns: Column[];
		@binding(1) @access(read) alive: Word[];
		@binding(2) @access(read_write) counters: Counter[];
		@binding(3) @access(read) seeds: Word[];
	}

	export function listedSlot(input: SimInput, b: ModuleBindings): int32 {
		const k = input.id.x;
		const alive = atomicLoad(b.counters[b.params.shape.y as int32].v);
		if (k >= alive) { return -1; }
		return vec2i(vec2u(b.alive[k].v, 0)).x;
	}

	export function listedParticle(b: ModuleBindings, slot: uint32): SimParticle {
		const stride = vec2u(vec2i(b.params.shape.x as int32, 0)).x;
		return {
			position: vec3f(
				b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
				b.columns[cell(POS_Z, stride, slot)].v,
			),
			velocity: vec3f(
				b.columns[cell(VEL_X, stride, slot)].v, b.columns[cell(VEL_Y, stride, slot)].v,
				b.columns[cell(VEL_Z, stride, slot)].v,
			),
			move: vec3f(0.0, 0.0, 0.0),
			age: b.columns[cell(AGE, stride, slot)].v,
			lifetime: b.columns[cell(LIFETIME, stride, slot)].v,
			pending: -1.0,
		};
	}

	export function moduleInput(b: ModuleBindings, slot: uint32, p: SimParticle): ModuleInput {
		return {
			dt: b.params.shape.z, time: b.params.shape.w, tN: saturate(p.age / p.lifetime),
			seed: b.seeds[slot].v, a: b.params.a, b: b.params.b, c: b.params.c, d: b.params.d,
		};
	}

	// One module over the particles the step just run left alive, in a compute pass of its own.
	export function runModuleGpu(
		sim: GpuSimState, module: int32, values: Vec4f[4], dt: float32, time: float32,
	): void {
		const params: ModuleParams[1] = [{
			shape: vec4f(sim.stride as float32, COUNT_ALIVE as float32, dt, time),
			a: values[0], b: values[1], c: values[2], d: values[3],
		}];
		const storage: uint32[4] = [
			sim.columnsBuffer(), sim.aliveList(), sim.countersBuffer(), sim.seedsBuffer(),
		];
		beginComputePass();
		bindKernel(particleModuleProgram(module), storage[0..4]);
		applyComputeUniformsOf(0, params[0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
		endComputePass();
	}

	export macro particleModule(name: Node, step: Node): Node {
		if (name.kind != NodeKind.Identifier) {
			error("particleModule: the first argument names the module it declares", name);
		}
		const kernel: Node = createNodeAt(
			NodeKind.Identifier, { name: name.name + "Cs" }, name.location,
		);
		const program: Node = createNodeAt(
			NodeKind.Identifier, { name: name.name + "Program" }, name.location,
		);
		const declared: Node = quote {
			function moduleKernel(input: SimInput, b: ModuleBindings): void {
				const listed = listedSlot(input, b);
				if (listed < 0) { return; }
				const slot = vec2u(vec2i(listed, 0)).x;
				const stride = vec2u(vec2i(b.params.shape.x as int32, 0)).x;
				const loaded = listedParticle(b, slot);
				const p = ${step}(loaded, moduleInput(b, slot, loaded));
				b.columns[cell(POS_X, stride, slot)].v = p.position.x;
				b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
				b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
				b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
				b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
				b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
				b.columns[cell(AGE, stride, slot)].v = p.age;
			}
			shaderCompute(${program}, ${kernel}, [64, 1, 1]);
		};
		let out: Node[] = [];
		if (declared.kind == NodeKind.BlockStmt) {
			for (const statement of declared.statements) {
				// A quote splices an expression, not a declared name.
				if (statement.kind == NodeKind.FunctionDecl) {
					statement.fnName = name.name + "Cs";
				}
				out.push(statement);
			}
		}
		out.push({
			kind: NodeKind.VariableDecl, line: name.line, column: name.column, declName: name.name,
			declType: "int32",
			initializer: quote { addParticleModule(${program}, ${step}) }, declKind: DeclKind.Const,
			nameLocation: { line: name.line, column: name.column },
		});
		return createNodeAt(NodeKind.SpliceMany, { spliceNodes: out }, name.location);
	}
} else {
	export macro particleModule(name: Node, step: Node): Node {
		if (name.kind != NodeKind.Identifier) {
			error("particleModule: the first argument names the module it declares", name);
		}
		return {
			kind: NodeKind.SpliceMany, line: name.line, column: name.column,
			spliceNodes: [{
				kind: NodeKind.VariableDecl, line: name.line, column: name.column,
				declName: name.name, declType: "int32",
				initializer: quote { addParticleModule(-1, ${step}) }, declKind: DeclKind.Const,
				nameLocation: { line: name.line, column: name.column },
			}],
		};
	}
}
