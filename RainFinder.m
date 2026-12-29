// RainFinder: ve giot nuoc de len tung shader de tim kinh xe.
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "overlay_src.h"

typedef struct { float time, amount, tiling, refract; } RainParams;

@interface RainInfo : NSObject
@property (nonatomic, strong) MTLRenderPipelineDescriptor *desc;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, strong) id<MTLRenderPipelineState> overlay;
@property (nonatomic) BOOL built;
@end
@implementation RainInfo
@end

static id<MTLDevice> gDev;
static id<MTLLibrary> gRain;
static NSMutableArray *gDrawn;       // shader dang duoc ve
static NSString *gSel;               // shader dang thu
static float gTiling = 1.0f;
static uint32_t gZW = 0;
static double gStart;
static char kInfo, kCur;
static __thread int gDepth;

static char kHash;

// Ma bam cua shader, de nho lua chon giua cac lan mo game
static NSString *Hash(const void *bytes, size_t len) {
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < len; i++) { h ^= ((const uint8_t *)bytes)[i]; h *= 1099511628211ULL; }
    return [NSString stringWithFormat:@"%016llx", h];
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

static void Hook(Class cls, SEL sel, id (^make)(IMP orig)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    method_setImplementation(m, imp_implementationWithBlock(make(method_getImplementation(m))));
}


static void Register(id state, MTLRenderPipelineDescriptor *d) {
    // Kinh xe la vat trong suot: chi lay pipeline co blend
    if (!state || !d.fragmentFunction || !d.colorAttachments[0].blendingEnabled) return;
    NSString *v = objc_getAssociatedObject(d.vertexFunction, &kHash);
    NSString *f = objc_getAssociatedObject(d.fragmentFunction, &kHash);
    if (!v || !f) return;
    RainInfo *i = [RainInfo new];
    i.desc = [d copy];
    i.key = [NSString stringWithFormat:@"%@_%@", v, f];
    objc_setAssociatedObject(state, &kInfo, i, OBJC_ASSOCIATION_RETAIN);
}

static id<MTLRenderPipelineState> Overlay(RainInfo *i) {
    @synchronized (i) {
        if (i.built) return i.overlay;
        i.built = YES;
        for (NSString *name in @[@"ov4", @"ov2", @"ov3"]) {   // thu tung kieu UV
            MTLRenderPipelineDescriptor *d = [i.desc copy];
            d.fragmentFunction = [gRain newFunctionWithName:name];
            MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
            c.blendingEnabled = YES;
            c.rgbBlendOperation = MTLBlendOperationAdd;
            c.alphaBlendOperation = MTLBlendOperationAdd;
            c.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            c.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            c.sourceAlphaBlendFactor = MTLBlendFactorZero;
            c.destinationAlphaBlendFactor = MTLBlendFactorOne;
            for (int k = 1; k < 8; k++) d.colorAttachments[k].writeMask = MTLColorWriteMaskNone;
            NSError *e = nil;
            i.overlay = [gDev newRenderPipelineStateWithDescriptor:d error:&e];
            if (i.overlay) break;
        }
        return i.overlay;
    }
}

static void Draw(id<MTLRenderCommandEncoder> enc, void (^orig)(void)) {
    if (gDepth) { orig(); return; }
    gDepth++;
    orig();
    id cur = objc_getAssociatedObject(enc, &kCur);
    RainInfo *i = cur ? objc_getAssociatedObject(cur, &kInfo) : nil;
    if (i) {
        @synchronized (gDrawn) { if (![gDrawn containsObject:cur]) [gDrawn addObject:cur]; }
        if ([i.key isEqualToString:gSel]) {
            id<MTLRenderPipelineState> o = Overlay(i);
            if (o) {
                RainParams p = { (float)(CACurrentMediaTime() - gStart), 1.0f, gTiling, 0.02f };
                uint32_t zw = gZW;
                [enc setRenderPipelineState:o];
                [enc setFragmentBytes:&p length:sizeof(p) atIndex:30];
                [enc setFragmentBytes:&zw length:sizeof(zw) atIndex:29];
                orig();
                [enc setRenderPipelineState:cur];
            }
        }
    }
    gDepth--;
}

@interface RainPanel : UIView
@property (nonatomic, strong) UILabel *label;
@property (nonatomic) NSInteger index;
@end
@implementation RainPanel
- (instancetype)init {
    self = [super initWithFrame:CGRectMake(60, 40, 330, 84)];
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    self.index = -1;
    self.label = [[UILabel alloc] initWithFrame:CGRectMake(6, 2, 318, 36)];
    self.label.textColor = UIColor.whiteColor;
    self.label.font = [UIFont systemFontOfSize:12];
    self.label.numberOfLines = 2;
    self.label.text = @"Dung canh xe roi bam >";
    [self addSubview:self.label];
    NSArray *titles = @[@"<", @">", @"Co", @"UV", @"Tat", @"Quet"];
    for (NSUInteger n = 0; n < titles.count; n++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(n * 55, 40, 55, 42);
        b.tag = n;
        [b setTitle:titles[n] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:b];
    }
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    return self;
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.superview];
    self.center = CGPointMake(self.center.x + t.x, self.center.y + t.y);
    [g setTranslation:CGPointZero inView:self.superview];
}
- (void)tap:(UIButton *)b {
    NSArray *list;
    @synchronized (gDrawn) { list = [gDrawn copy]; }
    if (b.tag <= 1 && list.count) {
        NSInteger n = list.count;
        self.index = self.index < 0 ? 0 : (self.index + (b.tag ? 1 : n - 1)) % n;
        RainInfo *i = objc_getAssociatedObject(list[self.index % n], &kInfo);
        gSel = i.key;
    }
    if (b.tag == 2) gTiling = gTiling >= 8 ? 0.25f : gTiling * 2;
    if (b.tag == 3) gZW = !gZW;
    if (b.tag == 4) gSel = nil;
    if (b.tag == 5) { @synchronized (gDrawn) { [gDrawn removeAllObjects]; } self.index = -1; }
    NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
    [u setObject:gSel forKey:@"rainKey"];
    [u setFloat:gTiling forKey:@"rainTiling"];
    [u setInteger:gZW forKey:@"rainZW"];
    self.label.text = [NSString stringWithFormat:@"%ld/%lu  co %.2f  uv %@\n%@",
        (long)self.index + 1, (unsigned long)list.count, gTiling, gZW ? @"zw" : @"xy", gSel ?: @"tat"];
}
@end

static void ShowPanel(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UIWindow *win = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class])
                for (UIWindow *w in ((UIWindowScene *)s).windows) if (!win || w.isKeyWindow) win = w;
        if (win) [win addSubview:[RainPanel new]]; else ShowPanel();
    });
}

static void HookEncoder(void) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = [gDev newTextureWithDescriptor:td];
    id<MTLCommandBuffer> cb = [[gDev newCommandQueue] commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    Class cls = object_getClass(enc);
    [enc endEncoding];

    SEL sp = @selector(setRenderPipelineState:);
    Hook(cls, sp, ^id(IMP o) {
        return ^void(id self, id state) {
            objc_setAssociatedObject(self, &kCur, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, id))o)(self, sp, state);
        };
    });
    SEL a = @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:);
    Hook(cls, a, ^id(IMP o) {
        return ^void(id self, NSUInteger t, NSUInteger n, NSUInteger it, id buf, NSUInteger off) {
            Draw(self, ^{ ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger))o)(self, a, t, n, it, buf, off); });
        };
    });
    SEL b = @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:);
    Hook(cls, b, ^id(IMP o) {
        return ^void(id self, NSUInteger t, NSUInteger n, NSUInteger it, id buf, NSUInteger off, NSUInteger ic) {
            Draw(self, ^{ ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger, NSUInteger))o)(self, b, t, n, it, buf, off, ic); });
        };
    });
    SEL c = @selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:);
    Hook(cls, c, ^id(IMP o) {
        return ^void(id self, NSUInteger t, NSUInteger n, NSUInteger it, id buf, NSUInteger off, NSUInteger ic, NSInteger bv, NSUInteger bi) {
            Draw(self, ^{ ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger, id, NSUInteger, NSUInteger, NSInteger, NSUInteger))o)(self, c, t, n, it, buf, off, ic, bv, bi); });
        };
    });
    SEL d = @selector(drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:);
    Hook(cls, d, ^id(IMP o) {
        return ^void(id self, NSUInteger t, NSUInteger it, id buf, NSUInteger off, id ib, NSUInteger io) {
            Draw(self, ^{ ((void (*)(id, SEL, NSUInteger, NSUInteger, id, NSUInteger, id, NSUInteger))o)(self, d, t, it, buf, off, ib, io); });
        };
    });
}

__attribute__((constructor)) static void RainFinderInit(void) {
    @autoreleasepool {
        gDev = MTLCreateSystemDefaultDevice();
        if (!gDev) return;
        gDrawn = [NSMutableArray array];
        gStart = CACurrentMediaTime();
        NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
        gSel = [u stringForKey:@"rainKey"];
        if ([u floatForKey:@"rainTiling"] > 0) gTiling = [u floatForKey:@"rainTiling"];
        gZW = (uint32_t)[u integerForKey:@"rainZW"];
        NSString *src = [[NSString alloc] initWithBytes:Overlay_metal length:Overlay_metal_len encoding:NSUTF8StringEncoding];
        NSError *err = nil;
        gRain = [gDev newLibraryWithSource:src options:nil error:&err];
        if (!gRain) { NSLog(@"RainFinder: %@", err); return; }

        Class cls = object_getClass(gDev);
        SEL s1 = @selector(newRenderPipelineStateWithDescriptor:error:);
        Hook(cls, s1, ^id(IMP o) {
            return ^id(id self, MTLRenderPipelineDescriptor *d, NSError **e) {
                id st = ((id (*)(id, SEL, id, NSError **))o)(self, s1, d, e);
                if (!gDepth) Register(st, d);
                return st;
            };
        });
        SEL s2 = @selector(newRenderPipelineStateWithDescriptor:completionHandler:);
        Hook(cls, s2, ^id(IMP o) {
            return ^void(id self, MTLRenderPipelineDescriptor *d, void (^done)(id, NSError *)) {
                MTLRenderPipelineDescriptor *keep = [d copy];
                void (^w)(id, NSError *) = ^(id st, NSError *e) { Register(st, keep); done(st, e); };
                ((void (*)(id, SEL, id, id))o)(self, s2, d, w);
            };
        });
        SEL s3 = @selector(newRenderPipelineStateWithDescriptor:options:reflection:error:);
        Hook(cls, s3, ^id(IMP o) {
            return ^id(id self, MTLRenderPipelineDescriptor *d, NSUInteger op, void *r, NSError **e) {
                id st = ((id (*)(id, SEL, id, NSUInteger, void *, NSError **))o)(self, s3, d, op, r, e);
                Register(st, d);
                return st;
            };
        });
        SEL s4 = @selector(newLibraryWithData:error:);
        Hook(cls, s4, ^id(IMP o) {
            return ^id(id self, dispatch_data_t data, NSError **e) {
                id<MTLLibrary> lib = ((id (*)(id, SEL, dispatch_data_t, NSError **))o)(self, s4, data, e);
                NSData *copy = (NSData *)(id)data;
                if (copy) Tag(lib, Hash(copy.bytes, copy.length));
                return lib;
            };
        });
        HookEncoder();
        ShowPanel();
    }
}
