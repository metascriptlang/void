export enum GltfSceneError {
	InvalidData,
	BadMeshBinding,
	ForeignMeshBinding,
	SceneRefused,
	BadSetup,
	TextureRefused,
	UniformsFull,
	MaterialRefused,
	MeshRefused,
	UndeclaredProgram,
	MorphRefused,
	PbrFeatureRefused,
	PbrValueRefused,
	// The document was read for usePhysicalMaterials (physicalMaterial.ms), and this program never
	// called it.
	PhysicalOff,
}
