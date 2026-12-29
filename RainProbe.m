// RainProbe: chi ghi lai ten shader game dung, khong doi hinh anh.
// Log: Documents/raindrop_probe.txt cua app game.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>

static dispatch_queue_t gQueue;
static NSMutableSet<NSString *> *gSeen;
static NSString *gPath;

static void Log(NSString *line) {
    dispatch_async(gQueue, ^{
        if ([gSeen containsObject:line]) return;
        [gSeen addObject:line];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:gPath];
        [h seekToEndOfFile];
        [h writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    });
}

static void LogPipeline(MTLRenderPipelineDescriptor *d) {
    NSMutableString *fmt = [NSMutableString string];
    for (int i = 0; i < 8; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[i];
        if (c.pixelFormat != MTLPixelFormatInvalid)
            [fmt appendFormat:@"%d:%lu%@ ", i, (unsigned long)c.pixelFormat, c.blendingEnabled ? @"(blend)" : @""];
    }
    Log([NSString stringWithFormat:@"PIPE label=%@ vs=%@ fs=%@ color=%@",
         d.label, d.vertexFunction.name, d.fragmentFunction.name, fmt]);
}

static void LogLibrary(id<MTLLibrary> lib) {
    for (NSString *n in lib.functionNames) Log([@"FUNC " stringByAppendingString:n]);
}

static void Hook(Class cls, SEL sel, id (^make)(IMP orig)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    method_setImplementation(m, imp_implementationWithBlock(make(method_getImplementation(m))));
}

__attribute__((constructor)) static void RainProbeInit(void) {
    @autoreleasepool {
        gQueue = dispatch_queue_create("rain.probe", DISPATCH_QUEUE_SERIAL);
        gSeen = [NSMutableSet set];
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        gPath = [docs stringByAppendingPathComponent:@"raindrop_probe.txt"];
        [[NSFileManager defaultManager] createFileAtPath:gPath contents:nil attributes:nil];

        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) return;
        Class cls = object_getClass(dev);
        Log([NSString stringWithFormat:@"DEVICE %@", dev.name]);

        SEL s1 = @selector(newRenderPipelineStateWithDescriptor:error:);
        Hook(cls, s1, ^id(IMP o) {
            return ^id(id self, MTLRenderPipelineDescriptor *d, NSError **e) {
                LogPipeline(d);
                return ((id (*)(id, SEL, id, NSError **))o)(self, s1, d, e);
            };
        });
        SEL s2 = @selector(newRenderPipelineStateWithDescriptor:completionHandler:);
        Hook(cls, s2, ^id(IMP o) {
            return ^void(id self, MTLRenderPipelineDescriptor *d, id h) {
                LogPipeline(d);
                ((void (*)(id, SEL, id, id))o)(self, s2, d, h);
            };
        });
        SEL s3 = @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:);
        Hook(cls, s3, ^id(IMP o) {
            return ^id(id self, MTLRenderPipelineDescriptor *d, NSUInteger op, void *r, NSError **e) {
                LogPipeline(d);
                return ((id (*)(id, SEL, id, NSUInteger, void *, NSError **))o)(self, s3, d, op, r, e);
            };
        });
        SEL s4 = @selector(newLibraryWithData:error:);
        Hook(cls, s4, ^id(IMP o) {
            return ^id(id self, dispatch_data_t data, NSError **e) {
                id<MTLLibrary> lib = ((id (*)(id, SEL, dispatch_data_t, NSError **))o)(self, s4, data, e);
                LogLibrary(lib);
                return lib;
            };
        });
        SEL s5 = @selector(newLibraryWithURL:error:);
        Hook(cls, s5, ^id(IMP o) {
            return ^id(id self, NSURL *url, NSError **e) {
                id<MTLLibrary> lib = ((id (*)(id, SEL, NSURL *, NSError **))o)(self, s5, url, e);
                Log([@"LIB " stringByAppendingString:url.lastPathComponent ?: @"?"]);
                LogLibrary(lib);
                return lib;
            };
        });
        LogLibrary([dev newDefaultLibrary]);
    }
}
