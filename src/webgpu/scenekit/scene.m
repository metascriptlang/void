#import <CoreGraphics/CoreGraphics.h>
#import <SceneKit/SceneKit.h>
#import <TargetConditionals.h>
#if !TARGET_OS_WATCH
#import <Metal/Metal.h>
#endif

#include <stdio.h>
#include <stdlib.h>
#include "scene.h"

#if !__has_feature(objc_arc)
#error "scene.m is written for ARC"
#endif

typedef NSDictionary<SCNShaderModifierEntryPoint, NSString *> Snippets;

@interface VoidSceneDraw : NSObject
@property SCNNode *node;
@property SCNMaterial *material;
@property uint32_t pipeline;
@property NSData *vertices;
@property int room;
@property SCNVector4 clip;
@property NSMutableDictionary<NSString *, NSData *> *bytes;
@property NSMutableDictionary<NSNumber *, NSString *> *images;
@end
@implementation VoidSceneDraw
@end

static SCNScene *s_scene;
static SCNNode *s_eye;
static NSMutableDictionary<NSNumber *, Snippets *> *s_programs;
static NSMutableDictionary<NSNumber *, NSArray *> *s_images;
static NSMutableArray<VoidSceneDraw *> *s_draws;
static NSUInteger s_used;
static VoidSceneDraw *s_draw;
static CGColorRef s_clear;
static SCNVector4 s_clip;

static void make(void) {
	if (s_scene) return;
	s_scene = [SCNScene scene];
	s_programs = [NSMutableDictionary dictionary];
	s_images = [NSMutableDictionary dictionary];
	s_draws = [NSMutableArray array];
	s_eye = [SCNNode node];
	s_eye.camera = [SCNCamera camera];
	s_eye.camera.usesOrthographicProjection = YES;
	s_eye.camera.orthographicScale = 1000;
	s_eye.camera.zNear = 1;
	s_eye.camera.zFar = 10000;
	s_eye.position = SCNVector3Make(0, 0, 5000);
	[s_scene.rootNode addChildNode:s_eye];
}

void *voidSceneObject(void) { make(); return (__bridge void *)s_scene; }
void *voidSceneEye(void) { make(); return (__bridge void *)s_eye; }

void voidSceneClear(float r, float g, float b, float a) {
	make();
	s_used = 0;
	CGFloat lanes[4] = { r, g, b, a };
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGColorRef color = CGColorCreate(space, lanes);
	CGColorSpaceRelease(space);
	if (s_clear && CGColorEqualToColor(s_clear, color)) {
		CGColorRelease(color);
		return;
	}
	CGColorRelease(s_clear);
	s_clear = color;
	s_scene.background.contents = (__bridge id)color;
}

void voidSceneProgram(uint32_t pipeline, const char *vertex, const char *fragment) {
	make();
	s_programs[@(pipeline)] = @{
		SCNShaderModifierEntryPointGeometry: @(vertex),
		SCNShaderModifierEntryPointFragment: @(fragment),
	};
}

void voidSceneClip(float left, float bottom, float right, float top) {
	s_clip = SCNVector4Make(left, bottom, right, top);
}

static SCNMaterial *materialOf(Snippets *snippets) {
	SCNMaterial *material = [SCNMaterial material];
	material.lightingModelName = SCNLightingModelConstant;
	material.doubleSided = YES;
	material.writesToDepthBuffer = NO;
	material.readsFromDepthBuffer = NO;
	material.shaderModifiers = snippets;
	[material setValue:[NSValue valueWithSCNVector4:s_clip] forKey:@"voidClip"];
	return material;
}

// The vertex id in x and the instance in y, which the vertex snippet reads its rows by.
static SCNGeometry *geometryOf(const int32_t *vertices, int count, int room) {
	const size_t total = (size_t)count * (size_t)room;
	NSMutableData *places = [NSMutableData dataWithLength:total * 3 * sizeof(float)];
	NSMutableData *order = [NSMutableData dataWithLength:total * sizeof(uint32_t)];
	float *place = places.mutableBytes;
	uint32_t *index = order.mutableBytes;
	for (size_t i = 0; i < total; i++) {
		place[i * 3] = (float)vertices[i % (size_t)count];
		place[i * 3 + 1] = (float)(i / (size_t)count);
		index[i] = (uint32_t)i;
	}
	SCNGeometrySource *source = [SCNGeometrySource geometrySourceWithData:places
		semantic:SCNGeometrySourceSemanticVertex vectorCount:(NSInteger)total floatComponents:YES
		componentsPerVector:3 bytesPerComponent:sizeof(float) dataOffset:0 dataStride:3 * sizeof(float)];
	SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:order
		primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:(NSInteger)(total / 3)
		bytesPerIndex:sizeof(uint32_t)];
	return [SCNGeometry geometryWithSources:@[source] elements:@[element]];
}

void voidSceneDraw(uint32_t pipeline, const int32_t *vertices, int32_t count, int32_t rows, int32_t room) {
	Snippets *snippets = s_programs[@(pipeline)];
	if (!snippets) {
		fprintf(stderr, "scenekit: a draw with pipeline %u, which was never made\n", pipeline);
		abort();
	}
	if (s_used == s_draws.count) {
		VoidSceneDraw *draw = [VoidSceneDraw new];
		draw.node = [SCNNode node];
		draw.node.renderingOrder = (NSInteger)s_used;
		[s_scene.rootNode addChildNode:draw.node];
		[s_draws addObject:draw];
	}
	s_draw = s_draws[s_used++];
	NSData *shape = [NSData dataWithBytes:vertices length:(NSUInteger)count * sizeof(int32_t)];
	const BOOL sameShape = s_draw.room == room && [s_draw.vertices isEqualToData:shape];
	if (!s_draw.material || s_draw.pipeline != pipeline) {
		s_draw.pipeline = pipeline;
		s_draw.material = materialOf(snippets);
		s_draw.clip = s_clip;
		s_draw.bytes = [NSMutableDictionary dictionary];
		s_draw.images = [NSMutableDictionary dictionary];
		s_draw.node.geometry.materials = @[s_draw.material];
	}
	if (!sameShape) {
		s_draw.vertices = shape;
		s_draw.room = room;
		s_draw.node.geometry = geometryOf(vertices, count, room);
		s_draw.node.geometry.materials = @[s_draw.material];
	}
	if (!SCNVector4EqualToVector4(s_draw.clip, s_clip)) {
		s_draw.clip = s_clip;
		[s_draw.material setValue:[NSValue valueWithSCNVector4:s_clip] forKey:@"voidClip"];
	}
	const NSRange range = NSMakeRange(0, (NSUInteger)(count / 3 * rows));
	SCNGeometryElement *element = s_draw.node.geometry.geometryElements[0];
	if (!NSEqualRanges(element.primitiveRange, range)) element.primitiveRange = range;
	if (s_draw.node.hidden) s_draw.node.hidden = NO;
}

void voidSceneBytes(const char *name, const uint8_t *bytes, int32_t length, int32_t size) {
	NSString *key = @(name);
	NSData *last = s_draw.bytes[key];
	if (last && last.length == (NSUInteger)size && memcmp(last.bytes, bytes, (size_t)length) == 0) return;
	// SceneKit draws nothing for a struct given fewer bytes than it has.
	NSMutableData *whole = [NSMutableData dataWithLength:(NSUInteger)size];
	memcpy(whole.mutableBytes, bytes, (size_t)length);
	s_draw.bytes[key] = whole;
	[s_draw.material setValue:whole forKey:key];
}

static CGImageRef imageOf(const uint8_t *texels, int width, int height, int channels) {
	const size_t count = (size_t)width * (size_t)height;
	NSMutableData *copy = [NSMutableData dataWithLength:count * 4];
	uint8_t *to = copy.mutableBytes;
	// SceneKit stores a grey image as R8Unorm_sRGB, which the simulator's GPU does not have.
	if (channels == 1) {
		for (size_t i = 0; i < count; i++) memset(to + i * 4, texels[i], 4);
	} else {
		memcpy(to, texels, count * 4);
	}
	// sRGB: under SCNDisableLinearSpaceRendering the shader then gets the bytes as they are.
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	const CGBitmapInfo info = channels == -4 ?
		(CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little :
		(CGBitmapInfo)kCGImageAlphaPremultipliedLast;
	CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)copy);
	CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, space, info,
		provider, NULL, false, kCGRenderingIntentDefault);
	CGDataProviderRelease(provider);
	CGColorSpaceRelease(space);
	return image;
}

void voidSceneImage(
	int32_t slot, uint32_t texture, uint32_t change, const uint8_t *texels, int32_t width, int32_t height,
	int32_t channels, int32_t nearest, int32_t repeatU, int32_t repeatV) {
	NSString *wanted = [NSString stringWithFormat:@"%u %u %d %d %d", texture, change, nearest, repeatU, repeatV];
	if ([s_draw.images[@(slot)] isEqualToString:wanted]) return;
	s_draw.images[@(slot)] = wanted;
	NSArray *held = s_images[@(texture)];
	if (!held || [held[0] unsignedIntValue] != change) {
		CGImageRef image = imageOf(texels, width, height, channels);
		held = @[@(change), (__bridge id)image];
		CGImageRelease(image);
		s_images[@(texture)] = held;
	}
	SCNMaterialProperty *property = slot == 0 ? s_draw.material.diffuse : s_draw.material.emission;
	property.contents = held[1];
	property.mipFilter = SCNFilterModeNone;
	property.maxAnisotropy = 1;
	property.minificationFilter = property.magnificationFilter = nearest ? SCNFilterModeNearest : SCNFilterModeLinear;
	property.wrapS = repeatU ? SCNWrapModeRepeat : SCNWrapModeClamp;
	property.wrapT = repeatV ? SCNWrapModeRepeat : SCNWrapModeClamp;
}

void voidSceneClose(void) {
	for (NSUInteger i = s_used; i < s_draws.count; i++) {
		if (!s_draws[i].node.hidden) s_draws[i].node.hidden = YES;
	}
	s_draw = nil;
}

#if !TARGET_OS_WATCH
void voidSceneRead(uint8_t *out, int32_t width, int32_t height) {
	static id<MTLDevice> device;
	static id<MTLCommandQueue> queue;
	static SCNRenderer *renderer;
	if (!renderer) {
		device = MTLCreateSystemDefaultDevice();
		queue = [device newCommandQueue];
		renderer = [SCNRenderer rendererWithDevice:device options:nil];
		renderer.scene = s_scene;
		renderer.pointOfView = s_eye;
	}
	voidSceneClose();
	[SCNTransaction flush];
	MTLTextureDescriptor *shape = [MTLTextureDescriptor
		texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:(NSUInteger)width
		height:(NSUInteger)height mipmapped:NO];
	shape.usage = MTLTextureUsageRenderTarget;
	id<MTLTexture> target = [device newTextureWithDescriptor:shape];
	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor new];
	const CGFloat *clear = CGColorGetComponents(s_clear);
	pass.colorAttachments[0].texture = target;
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(clear[0], clear[1], clear[2], clear[3]);
	id<MTLCommandBuffer> commands = [queue commandBuffer];
	[renderer renderAtTime:0 viewport:CGRectMake(0, 0, width, height) commandBuffer:commands
		passDescriptor:pass];
	[commands commit];
	[commands waitUntilCompleted];
	[target getBytes:out bytesPerRow:(NSUInteger)width * 4
		fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)width, (NSUInteger)height) mipmapLevel:0];
}
#endif
