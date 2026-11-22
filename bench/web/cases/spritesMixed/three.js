// The spritesMixed scene on Three.js: one InstancedMesh of textured quads per texture under an orthographic
// camera in pixels, the library's fast path. Instancing groups the sprites by texture, so Three draws them in
// texture order, not in the painter's order the other implementations keep.
import {
	Color, DataTexture, InstancedMesh, Matrix4, MeshBasicMaterial, NearestFilter, OrthographicCamera, PlaneGeometry, SRGBColorSpace, Scene,
} from 'three';
import { createRenderer } from 'bench-three-renderer';
import { HEIGHT, SIZE, TEXTURE_SIZE, TEXTURES, WIDTH, checkerPixels, sprites, step } from './scene.js';

const renderer = await createRenderer(document.getElementById('canvas'), WIDTH, HEIGHT);
const scene = new Scene();
scene.background = new Color(0.08, 0.09, 0.11);
const camera = new OrthographicCamera(0, WIDTH, 0, -HEIGHT, -1, 1);
const geometry = new PlaneGeometry(SIZE, SIZE);
geometry.translate(SIZE / 2, -SIZE / 2, 0);
const s = sprites();
const meshes = [];
for (let k = 0; k < TEXTURES; k++) {
	const texture = new DataTexture(checkerPixels(k), TEXTURE_SIZE, TEXTURE_SIZE);
	texture.colorSpace = SRGBColorSpace;
	texture.magFilter = NearestFilter;
	texture.needsUpdate = true;
	const material = new MeshBasicMaterial({ map: texture, transparent: true });
	const mesh = new InstancedMesh(geometry, material, Math.ceil((s.x.length - k) / TEXTURES));
	mesh.frustumCulled = false;
	scene.add(mesh);
	meshes.push(mesh);
}
const matrix = new Matrix4();
const place = () => {
	for (let i = 0; i < s.x.length; i++) {
		matrix.makeTranslation(s.x[i], -s.y[i], 0);
		meshes[i % TEXTURES].setMatrixAt((i / TEXTURES) | 0, matrix);
	}
	for (const mesh of meshes) mesh.instanceMatrix.needsUpdate = true;
};
place();
renderer.setAnimationLoop(() => {
	step(s);
	place();
	renderer.render(scene, camera);
});
