import { Node, NodeKind } from "std/meta";

export macro refuseWatchBuild(): Node {
	const none: Node = { kind: NodeKind.NullLiteral, line: 0, column: 0 };
	error("void on a watch names what draws: pass -d:voidCpu, or -d:voidWatchMetal for Metal, which the watchOS SDK does not declare and App Review may refuse", none);
	return none;
}
