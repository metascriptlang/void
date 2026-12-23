// The stages of a material a stock pbr key cannot shade: three.js MeshPhysicalMaterial @61de141
// (src/renderers/shaders/ShaderLib/meshphysical.glsl.js and the ShaderChunk files it includes) lit
// by void3d's own lights, shadows and environment. physicalMaterial.ms links them on the stock rows
// whose vertex layout they read. Two terms three.js does not have follow the extension's own text:
// diffuse transmission, and a map per uv set. three.js reads its environment response from a table
// (dfgLUT); here it is splitSum, the analytic fit the stock pbr key uses.

export { PhysicalVaryings, PhysicalFragmentInput, physicalVs } from "./physicalShader/vertex";
export { PhysicalSlopes } from "./physicalShader/frames";
export { schlick, filmFresnel } from "./physicalShader/fresnel";
export { sheenAlbedo } from "./physicalShader/direct";
export { beersLaw } from "./physicalShader/transmission";
export { physicalFs, physicalColor, physicalShadowFs } from "./physicalShader/fragment";
