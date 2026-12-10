// The Void value types a Raiser guest imports (neon's Scene3D guest, .wt/raiser-preview.md ask 5).
// `msc check --target=raiser` refuses any of these modules once it reaches the GPU stack.
import { Vec3, Quat, vec3, eulerQuat } from "../../src/math/math3d";
import { Vec4 } from "../../src/math/vec4";
import { MeshData, addBox, addPlane, addTexturedQuad } from "../../src/void3d/meshData";
import { Bounds3D } from "../../src/void3d/bounds";
import { Ray } from "../../src/void3d/ray";
import { Anchor } from "../../src/void3d/billboard";
import { Color, rgba } from "../../src/void2d/color";
import { MaterialKind } from "../../src/void3d/materialKind";
import { ShadowSamplingKind } from "../../src/void3d/shadowSamplingKind";
import { Program } from "../../src/void3d/program";
import { MaterialDescription, ShadowCasting, ShadowCulling, onlyUniformsDiffer } from "../../src/void3d/materialDescription";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { MATERIAL_UNIFORM_LENGTH, MATERIAL_COLOR, BILLBOARD_UNIFORM_LENGTH, BILLBOARD_COLOR } from "../../src/void3d/materialBlock";
import { Align, DEFAULT_FONT, FontId, TextStyle } from "../../src/void2d/textStyle";
