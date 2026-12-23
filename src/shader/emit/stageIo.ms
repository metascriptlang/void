import { Node, NodeKind, TypeFunctionData, getType } from "std/meta";
import { Builtin, FeatureCondition, IoDirection, ShaderIo, ShaderStage, ShaderType } from "../ir";
import { computeInput, fragmentInput, vertexInput } from "./builtinInputs";
import { claim, varyingName } from "./claims";
import {
	argumentName,
	argumentNumber,
	decorator,
	hasDecorator,
	hasPosition,
	isProgramKey,
} from "./decorators";
import { featureCondition } from "./featureReads";
import { interpolationOf, noInterpolate, samplingOf } from "./interpolation";
import { Lowering } from "./lowering";
import { interfaceMemberType } from "./members";
import { fail } from "./refusal";
import { StageField, fieldsOf, shaderStage } from "./stageEntry";
import { objectFields } from "./typeNodes";
import { glslType, looseType } from "./valueTypes";

export function addIo(
	this l: Lowering,
	stage: ShaderStage,
	name: string,
	direction: IoDirection,
	type: ShaderType,
	builtin: Builtin,
	condition: FeatureCondition,
): int32 {
	let io = new ShaderIo();
	io.stage = stage;
	io.name = name;
	io.direction = direction;
	io.type = type;
	io.builtin = builtin;
	io.condition = condition;
	l.module.ios.push(io);
	return (l.module.ios.length - 1) as int32;
}

@comptime function memberType(this l: Lowering, field: StageField, spelled: string): ShaderType {
	const own = interfaceMemberType(l.types, field.type, spelled);
	if (!own.ok) { fail(field.site, own.error); }
	return own.value;
}

@comptime function varying(this l: Lowering, field: StageField, direction: IoDirection): int32 {
	const gate = l.featureCondition(field.decorators);
	if (field.type.kind == NodeKind.TypeArray) {
		fail(field.site, "varying '" + field.name + "' is an array, which WGSL does not pass " +
			"between stages: declare one varying each");
	}
	const spelled = l.varyingName(field.name);
	const type = l.memberType(field, spelled);
	const interpolation = l.interpolationOf(field.type, field.site, field.decorators);
	l.claim(spelled, field.site);
	const io = l.addIo(l.entry.shaderStage(), field.name, direction, type, Builtin.None, gate);
	l.module.ios[io].interpolation = interpolation;
	l.module.ios[io].sampling = samplingOf(field.decorators);
	return io;
}

export @comptime function addAttributes(this l: Lowering, feeder: Node): void {
	const type = getType(feeder);
	if (type == null || type.kind != NodeKind.TypeFunction) { return; }
	const signature = type as TypeFunctionData;
	const outputs = objectFields(signature.typExprReturn);
	if (outputs == null || !hasPosition(outputs)) { return; }
	for (const t of signature.typExprParams) {
		const fields = objectFields(t);
		if (fields == null || hasDecorator(fields, "binding") || isProgramKey(fields)) { continue; }
		for (const field of l.entry.fieldsOf(t)) {
			if (decorator(field.decorators, "builtin") != null) { continue; }
			l.attributeNames.push(field.name);
			if (!l.entry.vertex) {
				l.addIo(ShaderStage.Vertex, field.name, IoDirection.In, l.looseType(field.type),
					Builtin.None, new FeatureCondition());
			}
		}
	}
}

@comptime function attribute(this l: Lowering, field: StageField): int32 {
	if (field.type.kind == NodeKind.TypeArray) {
		fail(field.site, "attribute '" + field.name + "' is an array, which neither WGSL nor " +
			"GLSL ES 3.00 takes as a vertex input: declare one attribute each");
	}
	const type = l.memberType(field, field.name);
	const gate = l.featureCondition(field.decorators);
	noInterpolate(field.decorators, "a vertex attribute");
	l.claim(field.name, field.site);
	return l.addIo(l.entry.shaderStage(), field.name, IoDirection.In, type, Builtin.None, gate);
}

@comptime function builtinInput(this l: Lowering, field: StageField, builtin: Node): int32 {
	noInterpolate(field.decorators, "a builtin");
	const which = argumentName(builtin);
	const kind = l.entry.compute ? computeInput(which) :
		l.entry.vertex ? vertexInput(which) : fragmentInput(which);
	if (kind == Builtin.None) {
		fail(builtin, "input field '" + field.name + "': @builtin(" + which + ") " +
			(which == "primitiveIndex" ? "is read in a fragment entry, as WGSL's is" :
			"has no GLSL form yet"));
	}
	return l.addIo(l.entry.shaderStage(), field.name, IoDirection.In, l.looseType(field.type),
		kind, new FeatureCondition());
}

export @comptime function addInputs(this l: Lowering): void {
	for (const field of l.entry.fieldsOf(l.entry.inputType)) {
		const builtin = decorator(field.decorators, "builtin");
		const io = builtin != null ? l.builtinInput(field, builtin) :
			l.entry.vertex ? l.attribute(field) : l.varying(field, IoDirection.In);
		l.inputIos.push({ key: field.name, index: io });
	}
}

@comptime function builtinOutput(this l: Lowering, field: StageField, builtin: Node): int32 {
	const gate = l.featureCondition(field.decorators);
	noInterpolate(field.decorators, "a builtin");
	const which = argumentName(builtin);
	if (which != (l.entry.vertex ? "position" : "fragDepth")) {
		fail(builtin, "output field '" + field.name + "': a vertex entry writes " +
			"@builtin(position), a fragment entry @builtin(fragDepth)");
	}
	const kind = l.entry.vertex ? Builtin.Position : Builtin.FragDepth;
	return l.addIo(l.entry.shaderStage(), field.name, IoDirection.Out, l.looseType(field.type),
		kind, gate);
}

@comptime function colourOutput(this l: Lowering, field: StageField): int32 {
	const gate = l.featureCondition(field.decorators);
	noInterpolate(field.decorators, "a fragment output");
	const location = decorator(field.decorators, "location");
	if (location == null) {
		fail(field.site, "fragment output '" + field.name + "' has no @location(n)");
	}
	const slot = argumentNumber(location);
	if (field.type.kind == NodeKind.TypeArray) {
		fail(field.site, "fragment output '" + field.name + "' is an array, which WGSL does not " +
			"write: declare one output each at its @location");
	}
	const type = l.memberType(field, field.name);
	l.claim(field.name, field.site);
	const io = l.addIo(l.entry.shaderStage(), field.name, IoDirection.Out, type, Builtin.None,
		gate);
	l.module.ios[io].location = slot;
	return io;
}

@comptime function oneColour(this l: Lowering): void {
	const colour = l.glslType(l.entry.outputType, l.entry.fn);
	l.claim("fragColor", l.entry.fn);
	const io = l.addIo(l.entry.shaderStage(), "fragColor", IoDirection.Out, colour, Builtin.None,
		new FeatureCondition());
	l.module.ios[io].location = 0;
}

export @comptime function addOutputs(this l: Lowering): void {
	const entry = l.entry;
	if (entry.compute && !entry.noOutput) { fail(entry.fn, "a compute entry returns nothing"); }
	if (entry.noOutput) {
		if (entry.vertex) { fail(entry.fn, "a vertex entry returns its outputs"); }
		return;
	}
	if (entry.segment) { return; }
	if (!entry.structOutput) {
		l.oneColour();
		return;
	}
	for (const field of entry.fieldsOf(entry.outputType)) {
		const builtin = decorator(field.decorators, "builtin");
		const io = builtin != null ? l.builtinOutput(field, builtin) :
			entry.vertex ? l.varying(field, IoDirection.Out) : l.colourOutput(field);
		l.outputIos.push({ key: field.name, index: io });
	}
}
