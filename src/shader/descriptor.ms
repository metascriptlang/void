export { Offsets, shiftExpr, shiftStmts, shiftType } from "./descriptor/offsets";
export {
	checked,
	computeModule,
	joinedProgram,
	programModule,
	stageModule,
} from "./descriptor/stages";
export { TWO_BACKEND_CONDITION, armCondition, targetArms, targetName } from "./descriptor/targets";
export { bytesBase64, wordsBase64 } from "./descriptor/base64";
export {
	ProgramSource,
	isComputeSource,
	programSource,
	programSourceOrAbsent,
	stageSource,
	stageWords,
} from "./descriptor/programSource";
export {
	BindingField,
	attributeSource,
	bindingFields,
	bindingSource,
	descriptorSource,
	quotedSource,
} from "./descriptor/sourceText";
export { shaderModuleDescriptor } from "./descriptor/moduleDescriptor";
