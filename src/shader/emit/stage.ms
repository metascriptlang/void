import { Node, NodeKind, StringLiteralData, getTypeImpl } from "std/meta";
import { ScalarKind, TextureShape } from "../ir";
import { irText } from "../irText";
import { textNode } from "../nodes";
import { printGlsl450 } from "../printGlsl450";
import {
	Sampler,
	SamplerComparison,
	StorageTexture1d,
	StorageTexture2d,
	StorageTexture2dArray,
	StorageTexture2dArrayI32,
	StorageTexture2dArrayU32,
	StorageTexture2dI32,
	StorageTexture2dU32,
	StorageTexture3d,
	StorageTexture3dI32,
	StorageTexture3dU32,
	Texture1d,
	Texture2d,
	Texture2dArray,
	Texture2dArrayI32,
	Texture2dArrayU32,
	Texture2dI32,
	Texture2dU32,
	Texture3d,
	Texture3dI32,
	Texture3dU32,
	TextureCube,
	TextureDepth2d,
	TextureDepth2dArray,
	TextureDepthCube,
	TextureMultisampled2d,
} from "../std";
import { BindingNodes, textureNode } from "./bindingNodes";
import { addBindings } from "./bindings";
import { hookKey } from "./builtinCalls";
import { lowerEntry } from "./entryFunction";
import { Lowering } from "./lowering";
import { fail } from "./refusal";
import { stageEntry } from "./stageEntry";
import { addAttributes, addInputs, addOutputs } from "./stageIo";
import { ShaderTypeRegistry, shaderTypeNodes } from "./typeNodes";

export macro glslStage(entry: Node, workgroupSize: Node, feeder: Node, form: Node): Node {
	const formName = form.kind == NodeKind.StringLiteral ? (form as StringLiteralData).value : "";
	if (formName != "glsl" && formName != "ir" && formName != "segment") {
		fail(form, "internal: the stage form is \"glsl\", \"ir\" or \"segment\"");
	}

	const typeNodes = shaderTypeNodes(getTypeImpl(ShaderTypeRegistry)!);
	const bindingNodes = new BindingNodes(getTypeImpl(Texture2d)!, getTypeImpl(Sampler)!,
		getTypeImpl(SamplerComparison)!);
	bindingNodes.textures = [
		textureNode(getTypeImpl(Texture2d), TextureShape.D2, ScalarKind.F32),
		textureNode(getTypeImpl(Texture2dU32), TextureShape.D2, ScalarKind.U32),
		textureNode(getTypeImpl(Texture2dArray), TextureShape.D2Array, ScalarKind.F32),
		textureNode(getTypeImpl(TextureCube), TextureShape.Cube, ScalarKind.F32),
		textureNode(getTypeImpl(Texture2dI32), TextureShape.D2, ScalarKind.I32),
		textureNode(getTypeImpl(Texture3d), TextureShape.D3, ScalarKind.F32),
		textureNode(getTypeImpl(TextureDepth2d), TextureShape.Depth2d, ScalarKind.F32),
		textureNode(getTypeImpl(TextureDepth2dArray), TextureShape.Depth2dArray, ScalarKind.F32),
		textureNode(getTypeImpl(TextureDepthCube), TextureShape.DepthCube, ScalarKind.F32),
		textureNode(
			getTypeImpl(TextureMultisampled2d),
			TextureShape.Multisampled2d,
			ScalarKind.F32,
		),
		textureNode(getTypeImpl(Texture2dArrayU32), TextureShape.D2Array, ScalarKind.U32),
		textureNode(getTypeImpl(Texture2dArrayI32), TextureShape.D2Array, ScalarKind.I32),
		textureNode(getTypeImpl(Texture3dU32), TextureShape.D3, ScalarKind.U32),
		textureNode(getTypeImpl(Texture3dI32), TextureShape.D3, ScalarKind.I32),
		textureNode(getTypeImpl(Texture1d), TextureShape.D1, ScalarKind.F32),
	];
	bindingNodes.storageTextures = [
		textureNode(getTypeImpl(StorageTexture2d), TextureShape.D2, ScalarKind.F32),
		textureNode(getTypeImpl(StorageTexture2dArray), TextureShape.D2Array, ScalarKind.F32),
		textureNode(getTypeImpl(StorageTexture3d), TextureShape.D3, ScalarKind.F32),
		textureNode(getTypeImpl(StorageTexture2dU32), TextureShape.D2, ScalarKind.U32),
		textureNode(getTypeImpl(StorageTexture2dArrayU32), TextureShape.D2Array, ScalarKind.U32),
		textureNode(getTypeImpl(StorageTexture3dU32), TextureShape.D3, ScalarKind.U32),
		textureNode(getTypeImpl(StorageTexture2dI32), TextureShape.D2, ScalarKind.I32),
		textureNode(getTypeImpl(StorageTexture2dArrayI32), TextureShape.D2Array, ScalarKind.I32),
		textureNode(getTypeImpl(StorageTexture3dI32), TextureShape.D3, ScalarKind.I32),
		textureNode(getTypeImpl(StorageTexture1d), TextureShape.D1, ScalarKind.F32),
	];

	const signature = stageEntry(typeNodes, entry, workgroupSize, formName == "segment");
	const l = new Lowering(typeNodes, bindingNodes, signature, hookKey());
	l.addBindings();
	l.addAttributes(feeder);
	l.addInputs();
	l.addOutputs();
	l.lowerEntry();
	return textNode(formName == "glsl" ? printGlsl450(l.module) : irText(l.module), entry);
}
