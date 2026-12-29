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

static NSString *gDir;
static char kHash;

// Luu moi shader mot lan, ten file = ma bam cua noi dung
static NSString *Save(const void *bytes, size_t len, NSString *ext) {
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < len; i++) { h ^= ((const uint8_t *)bytes)[i]; h *= 1099511628211ULL; }
    NSString *name = [NSString stringWithFormat:@"%016llx", h];
    NSString *path = [gDir stringByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path])
        [[NSData dataWithBytes:bytes length:len] writeToFile:path atomically:YES];
    return name;
}

static void Hook(Class cls, SEL sel, id (^make)(IMP orig));

// Gan ma bam cua library vao tung function de biet pipeline dung shader nao
static void Tag(id<MTLLibrary> lib, NSString *hash) {
    if (!lib) return;
    objc_setAssociatedObject(lib, &kHash, hash, OBJC_ASSOCIATION_COPY);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = object_getClass(lib);
        SEL a = @selector(newFunctionWithName:);
        Hook(cls, a, ^id(IMP o) {
            return ^id(id self, NSString *n) {
                id f = ((id (*)(id, SEL, NSString *))o)(self, a, n);
                if (f) objc_setAssociatedObject(f, &kHash, objc_getAssociatedObject(self, &kHash), OBJC_ASSOCIATION_COPY);
                return f;
            };
        });
        SEL b = @selector(newFunctionWithName:constantValues:error:);
        Hook(cls, b, ^id(IMP o) {
            return ^id(id self, NSString *n, id cv, NSError **e) {
                id f = ((id (*)(id, SEL, NSString *, id, NSError **))o)(self, b, n, cv, e);
                if (f) objc_setAssociatedObject(f, &kHash, objc_getAssociatedObject(self, &kHash), OBJC_ASSOCIATION_COPY);
                return f;
            };
        });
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
         d.label,
         objc_getAssociatedObject(d.vertexFunction, &kHash) ?: d.vertexFunction.name,
         objc_getAssociatedObject(d.fragmentFunction, &kHash) ?: d.fragmentFunction.name, fmt]);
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

        gDir = [docs stringByAppendingPathComponent:@"raindrop_dump"];
        [[NSFileManager defaultManager] createDirectoryAtPath:gDir withIntermediateDirectories:YES attributes:nil error:nil];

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
                NSData *copy = data ? (NSData *)(id)data : nil;
                if (copy) Tag(lib, Save(copy.bytes, copy.length, @"metallib"));
                return lib;
            };
        });
        SEL s6 = @selector(newLibraryWithSource:options:error:);
        Hook(cls, s6, ^id(IMP o) {
            return ^id(id self, NSString *src, id opt, NSError **e) {
                id<MTLLibrary> lib = ((id (*)(id, SEL, NSString *, id, NSError **))o)(self, s6, src, opt, e);
                NSData *u = [src dataUsingEncoding:NSUTF8StringEncoding];
                Tag(lib, Save(u.bytes, u.length, @"metal"));
                return lib;
            };
        });
        SEL s7 = @selector(newLibraryWithSource:options:completionHandler:);
        Hook(cls, s7, ^id(IMP o) {
            return ^void(id self, NSString *src, id opt, void (^done)(id<MTLLibrary>, NSError *)) {
                NSData *u = [src dataUsingEncoding:NSUTF8StringEncoding];
                NSString *h = Save(u.bytes, u.length, @"metal");
                void (^wrapped)(id<MTLLibrary>, NSError *) = ^(id<MTLLibrary> lib, NSError *err) {
                    Tag(lib, h);
                    done(lib, err);
                };
                ((void (*)(id, SEL, NSString *, id, id))o)(self, s7, src, opt, wrapped);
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
