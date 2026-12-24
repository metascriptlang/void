import { Mat4x4f, Vec4f } from "../../shader/std";
import { LitBindings, LitKey, UnlitBindings } from "./bindings";

// What the material block holds, from the layout the key gives it.
function moving(b: LitBindings, key: LitKey): boolean {
	return key.uvTransform || key.backTexture || key.dissolve;
}

// The material block's layout follows the key: the moving layouts when a UV transform, a back
// texture or a dissolve reads them, the emissive ones when the key emits. Each reader below
// picks the member from the block the program declares.
export function materialOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.forwardSpecular) {
		return b.forwardSpecularMaterialParams.material;
	}
	if (key.lodBias) {
		return b.lodBiasMaterialParams.material;
	} else {
		if (key.pbr) {
			if (key.emissive) {
				return b.pbrEmissiveMaterialParams.material;
			} else {
				if (key.colorTransform) {
					return b.pbrColorTransformMaterialParams.material;
				} else {
					return b.pbrMaterialParams.material;
				}
			}
		} else {
			if (key.uvTransform || key.backTexture || key.dissolve) {
				if (key.emissive) {
					return b.movingEmissiveMaterialParams.material;
				} else {
					return b.movingMaterialParams.material;
				}
			} else {
				if (key.emissive) {
					return b.emissiveMaterialParams.material;
				} else {
					if (key.colorTransform) {
						return b.colorTransformMaterialParams.material;
					} else {
						return b.materialParams.material;
					}
				}
			}
		}
	}
}

export function materialColorOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.forwardSpecular) {
		return b.forwardSpecularMaterialParams.materialColor;
	}
	if (key.lodBias) {
		return b.lodBiasMaterialParams.materialColor;
	} else {
		if (key.pbr) {
			if (key.emissive) {
				return b.pbrEmissiveMaterialParams.materialColor;
			} else {
				if (key.colorTransform) {
					return b.pbrColorTransformMaterialParams.materialColor;
				} else {
					return b.pbrMaterialParams.materialColor;
				}
			}
		} else {
			if (key.uvTransform || key.backTexture || key.dissolve) {
				if (key.emissive) {
					return b.movingEmissiveMaterialParams.materialColor;
				} else {
					return b.movingMaterialParams.materialColor;
				}
			} else {
				if (key.emissive) {
					return b.emissiveMaterialParams.materialColor;
				} else {
					if (key.colorTransform) {
						return b.colorTransformMaterialParams.materialColor;
					} else {
						return b.materialParams.materialColor;
					}
				}
			}
		}
	}
}

export function colorMatrixOf(b: LitBindings, key: LitKey): Mat4x4f {
	if (key.pbr) {
		return b.pbrColorTransformMaterialParams.colorMatrix;
	} else {
		return b.colorTransformMaterialParams.colorMatrix;
	}
}

export function colorAddOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		return b.pbrColorTransformMaterialParams.colorAdd;
	} else {
		return b.colorTransformMaterialParams.colorAdd;
	}
}

// The surface a lit program shades: `color` (the vertex colour, times the texel when textured)
// times the material's colour, as Heaps' BaseMesh multiplies its `color` param in.
export function tintedSurface(b: LitBindings, key: LitKey, color: Vec4f): Vec4f {
	return color * materialColorOf(b, key);
}

export function emissiveOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		return b.pbrEmissiveMaterialParams.emissive;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingEmissiveMaterialParams.emissive;
		} else {
			return b.emissiveMaterialParams.emissive;
		}
	}
}

export function pbrOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.pbr;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.pbr;
		} else {
			return b.pbrMaterialParams.pbr;
		}
	}
}

export function specularOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.specular;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.specular;
		} else {
			return b.pbrMaterialParams.specular;
		}
	}
}

export function parallaxStepsOf(b: LitBindings, key: LitKey): float32 {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.parallax.x;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.parallax.x;
		} else {
			return b.pbrMaterialParams.parallax.x;
		}
	}
}

export function uvMatrixOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		if (key.emissive) {
			return b.pbrEmissiveMaterialParams.uvMatrix;
		} else {
			if (key.colorTransform) {
				return b.pbrColorTransformMaterialParams.uvMatrix;
			} else {
				return b.pbrMaterialParams.uvMatrix;
			}
		}
	} else {
		if (key.emissive) {
			return b.movingEmissiveMaterialParams.uvMatrix;
		} else {
			return b.movingMaterialParams.uvMatrix;
		}
	}
}

export function uvMotionOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		if (key.emissive) {
			return b.pbrEmissiveMaterialParams.uvMotion;
		} else {
			if (key.colorTransform) {
				return b.pbrColorTransformMaterialParams.uvMotion;
			} else {
				return b.pbrMaterialParams.uvMotion;
			}
		}
	} else {
		if (key.emissive) {
			return b.movingEmissiveMaterialParams.uvMotion;
		} else {
			return b.movingMaterialParams.uvMotion;
		}
	}
}

export function backUvMatrixOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.backUvMatrix;
	} else {
		return b.movingMaterialParams.backUvMatrix;
	}
}

export function backUvOffsetOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.backUvOffset;
	} else {
		return b.movingMaterialParams.backUvOffset;
	}
}

export function dissolveOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolve;
	} else {
		return b.movingMaterialParams.dissolve;
	}
}

export function flipbookGridOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookGrid;
	} else {
		return b.movingMaterialParams.flipbookGrid;
	}
}

export function flipbookPlayOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookPlay;
	} else {
		return b.movingMaterialParams.flipbookPlay;
	}
}

export function distanceFadeOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.distanceFade;
	} else {
		return b.movingMaterialParams.distanceFade;
	}
}

export function sinusDeformOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.sinusDeform;
	} else {
		return b.movingMaterialParams.sinusDeform;
	}
}

export function colorKeyOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.colorKey;
	} else {
		return b.movingMaterialParams.colorKey;
	}
}

export function dissolveEdgeOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolveEdge;
	} else {
		return b.movingMaterialParams.dissolveEdge;
	}
}

export function materialOf(b: UnlitBindings, key: LitKey): Vec4f {
	if (key.lodBias) {
		return b.lodBiasUnlitMaterialParams.material;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingUnlitMaterialParams.material;
		} else {
			if (key.colorTransform) {
				return b.colorTransformUnlitMaterialParams.material;
			} else {
				return b.unlitMaterialParams.material;
			}
		}
	}
}

export function materialColorOf(b: UnlitBindings, key: LitKey): Vec4f {
	if (key.lodBias) {
		return b.lodBiasUnlitMaterialParams.materialColor;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingUnlitMaterialParams.materialColor;
		} else {
			if (key.colorTransform) {
				return b.colorTransformUnlitMaterialParams.materialColor;
			} else {
				return b.unlitMaterialParams.materialColor;
			}
		}
	}
}
