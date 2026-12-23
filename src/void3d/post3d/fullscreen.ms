import { Vec2f, Vec4f, builtin, vec4f } from "../../shader/std";

export struct FullscreenAttributes {
	position: Vec2f;
}

export struct FullscreenVaryings {
	@builtin(position) clip: Vec4f;
}

export function fullscreenVs(input: FullscreenAttributes): FullscreenVaryings {
	return { clip: vec4f(input.position, 0.5, 1.0) };
}

export struct PostInput {
	@builtin(position) position: Vec4f;
}
