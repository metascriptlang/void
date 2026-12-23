import {
	ArrayLiteralData,
	Node,
	NodeKind,
	TypeFunctionData,
	TypeObjectData,
	bindSym,
	getType,
} from "std/meta";
import { arrayNode, callNode, textNode } from "../nodes";
import { decorator, hasPosition, isStageInput } from "./decorators";
import { glslStage } from "./stage";
import { objectFields } from "./typeNodes";
import { refuseUnpairedVaryings } from "./varyingPairs";

export macro glsl(entry: Node): Node {
	return callNode(bindSym("glslAs")!, [entry, textNode("glsl", entry)], entry);
}

export macro glslIr(entry: Node): Node {
	return callNode(bindSym("glslAs")!, [entry, textNode("ir", entry)], entry);
}

function readsVaryings(fields: TypeObjectData): boolean {
	return isStageInput(fields) &&
		fields.typExprFieldDecorators.some((d) => decorator(d, "builtin") == null);
}

export macro glslAs(entry: Node, form: Node): Node {
	const type = getType(entry);
	if (type == null || type.kind != NodeKind.TypeFunction) {
		error("glsl: the entry must be a function", entry);
	}
	const signature = type as TypeFunctionData;
	const outputs = objectFields(signature.typExprReturn);
	const vertex = outputs != null && hasPosition(outputs);
	for (const t of signature.typExprParams) {
		const fields = objectFields(t);
		if (!vertex && fields != null && readsVaryings(fields)) {
			error("glsl: a fragment entry that reads varyings is written " +
				"glslLinked(fragment, vertex), so its varyings are checked against the vertex " +
				"outputs", entry);
		}
	}
	return callNode(bindSym("glslStage")!, [entry, arrayNode([], entry), entry, form], entry);
}

export macro glslLinked(fragment: Node, vertex: Node): Node {
	const form = textNode("glsl", fragment);
	return callNode(bindSym("glslLinkedAs")!, [fragment, vertex, form], fragment);
}

export macro glslLinkedIr(fragment: Node, vertex: Node): Node {
	const form = textNode("ir", fragment);
	return callNode(bindSym("glslLinkedAs")!, [fragment, vertex, form], fragment);
}

export macro glslLinkedAs(fragment: Node, vertex: Node, form: Node): Node {
	refuseUnpairedVaryings(fragment, vertex);
	const none = arrayNode([], fragment);
	return callNode(bindSym("glslStage")!, [fragment, none, vertex, form], fragment);
}

export macro glslCompute(entry: Node, workgroupSize: Node): Node {
	const form = textNode("glsl", entry);
	return callNode(bindSym("glslComputeAs")!, [entry, workgroupSize, form], entry);
}

export macro glslComputeIr(entry: Node, workgroupSize: Node): Node {
	const form = textNode("ir", entry);
	return callNode(bindSym("glslComputeAs")!, [entry, workgroupSize, form], entry);
}

export macro glslComputeAs(entry: Node, workgroupSize: Node, form: Node): Node {
	const sizes = workgroupSize.kind == NodeKind.ArrayLiteral ?
		(workgroupSize as ArrayLiteralData).elements.length : 0;
	if (sizes < 1 || sizes > 3) {
		error("glslCompute: the workgroup size is an array of one to three numbers", workgroupSize);
	}
	return callNode(bindSym("glslStage")!, [entry, workgroupSize, entry, form], entry);
}

export macro glslSegmentIr(segment: Node): Node {
	const none = arrayNode([], segment);
	const form = textNode("segment", segment);
	return callNode(bindSym("glslStage")!, [segment, none, none, form], segment);
}
