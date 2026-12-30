import { Node, NodeKind } from "std/meta";

export macro refuseCpuBuild(): Node {
	const none: Node = { kind: NodeKind.NullLiteral, line: 0, column: 0 };
	error("void3d draws a Scene3D with a GPU, which a CPU build (-d:voidCpu) does not have", none);
	return none;
}
