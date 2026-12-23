import { Access, ShaderType, samplerType } from "./shaderType";
import { FeatureCondition } from "./condition";
import { ExprKind, ShaderExpr } from "./expression";
import { ShaderStmt } from "./statement";

export function isComparisonSampler(m: ShaderModule, sampler: ShaderExpr): boolean {
	return sampler.kind == ExprKind.Resource &&
		m.resources[sampler.index].samplerType == SamplerType.Comparison;
}

export class ShaderField {
	name: string = "";
	type: ShaderType = new ShaderType();
}

export class ShaderStruct {
	name: string = "";
	members: ShaderField[] = [];
}

export class ShaderConstant {
	name: string = "";
	type: ShaderType = new ShaderType();
	value: ShaderExpr = new ShaderExpr();
}

export enum ResourceKind {
	UniformBlock,
	Texture,
	Sampler,
	StorageBuffer,
	StorageTexture,
}

export enum SampleType {
	Float,
	UnfilterableFloat,
	Depth,
	Sint,
	Uint,
}

export enum SamplerType {
	Filtering,
	NonFiltering,
	Comparison,
}

export class ShaderResource {
	kind: ResourceKind = ResourceKind.UniformBlock;
	name: string = "";
	group: int32 = 0;
	binding: int32 = -1;
	type: ShaderType = new ShaderType();
	access: Access = Access.Read;
	sampleType: SampleType = SampleType.Float;
	samplerType: SamplerType = SamplerType.Filtering;
	condition: FeatureCondition = new FeatureCondition();
}

export enum ShaderStage {
	Vertex,
	Fragment,
	Compute,
}

export enum IoDirection {
	In,
	Out,
}

export enum Builtin {
	None,
	VertexIndex,
	InstanceIndex,
	Position,
	FrontFacing,
	FragDepth,
	LocalInvocationId,
	LocalInvocationIndex,
	GlobalInvocationId,
	WorkgroupId,
	NumWorkgroups,
	SampleIndex,
	SampleMask,
	PrimitiveIndex,
}

export enum Interpolation {
	Perspective,
	Linear,
	Flat,
}

export enum Sampling {
	Center,
	Centroid,
	Sample,
}

export class ShaderIo {
	name: string = "";
	stage: ShaderStage = ShaderStage.Vertex;
	direction: IoDirection = IoDirection.In;
	type: ShaderType = new ShaderType();
	location: int32 = -1;
	builtin: Builtin = Builtin.None;
	interpolation: Interpolation = Interpolation.Perspective;
	sampling: Sampling = Sampling.Center;
	condition: FeatureCondition = new FeatureCondition();
}

export class ShaderFunction {
	name: string = "";
	params: ShaderField[] = [];
	locals: ShaderField[] = [];
	result: ShaderType = new ShaderType();
	body: ShaderStmt[] = [];
	condition: FeatureCondition = new FeatureCondition();
}

export class ShaderEntry {
	name: string = "";
	stage: ShaderStage = ShaderStage.Vertex;
	functionIndex: int32 = -1;
	workgroupSize: int32[] = [1, 1, 1];
}

export enum DeclarationKind {
	Struct,
	Constant,
	Function,
	Workgroup,
}

export class ShaderDeclaration {
	kind: DeclarationKind = DeclarationKind.Struct;
	index: int32 = -1;
}

export class ShaderModule {
	features: string[] = [];
	structs: ShaderStruct[] = [];
	constants: ShaderConstant[] = [];
	resources: ShaderResource[] = [];
	ios: ShaderIo[] = [];
	functions: ShaderFunction[] = [];
	entries: ShaderEntry[] = [];
	declarations: ShaderDeclaration[] = [];
	workgroups: ShaderField[] = [];
	privates: ShaderField[] = [];
}

export const WORKGROUP_STORAGE_LIMIT = 16384;
