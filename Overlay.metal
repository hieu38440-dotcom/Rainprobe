// Giot nuoc bam tren xe (Metal). Ban viet moi, mo phong hieu ung giot dong + giot chay.
// Dung UV CUA MODEL XE (khong dung UV man hinh) de giot bam theo xe.
#include <metal_stdlib>
using namespace metal;

struct RainParams {
    float time;     // giay
    float amount;   // 0 = kho, 1 = mua to
    float tiling;   // co giot: UV cang lon giot cang nho (thu 1.0)
    float refract;  // do be cong nhin qua giot (thu 0.02)
};

struct Drops {
    float2 n;       // do nghieng be mat giot
    float  mask;    // vung co giot
    float  trail;   // vet nuoc sau giot chay
};

static float3 hash3(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yxz + 33.33);
    return fract((q.xxy + q.yzz) * q.zyx);
}

// Giot nho dung yen, hien roi kho dan
static Drops staticDrops(float2 uv, float density, constant RainParams &p) {
    float2 g = uv * density;
    float2 id = floor(g);
    float3 h = hash3(id);
    float3 k = hash3(id + 71.7);
    float2 d = fract(g) - 0.5 - (h.xy - 0.5) * 0.5;
    float r = 0.08 + 0.14 * h.z;
    float life = fract(p.time * 0.05 + k.x);
    float fade = smoothstep(0.0, 0.05, life) * (1.0 - smoothstep(0.6, 1.0, life));
    float m = (1.0 - smoothstep(0.75, 1.0, length(d) / r)) * fade * step(k.y, p.amount);
    return { d / r * m, m, 0.0 };
}

// Giot to chay xuong theo tung cot, chay - khung - chay
static Drops slidingDrops(float2 uv, constant RainParams &p) {
    const float2 cells = float2(12.0, 2.0);
    float column = floor(uv.x * cells.x);
    float3 c = hash3(float2(column, 3.1));

    float2 g = uv * cells;
    g.y += c.x * 7.0 - p.time * (0.15 + 0.25 * c.y);
    float2 id = float2(column, floor(g.y));
    float2 f = fract(g);
    float3 h = hash3(id + 19.3);

    float t = p.time * (0.8 + h.y) + h.z * 6.2831;
    float cy = 0.55 + 0.3 * sin(t + sin(t + 0.5 * sin(t)) * 0.5);
    float cx = 0.3 + 0.4 * h.x + 0.05 * sin(uv.y * 40.0 + h.z * 6.0);

    float2 d = float2(f.x - cx, f.y - cy) / cells;   // don vi UV
    float r = 0.012 + 0.006 * h.z;
    float on = step(h.y, p.amount);
    float m = (1.0 - smoothstep(0.75, 1.0, length(d * float2(1.0, 0.8)) / r)) * on;

    float above = step(f.y, cy) * smoothstep(0.0, cy, f.y);
    float trail = (1.0 - smoothstep(r * 0.3, r * 0.6, abs(d.x))) * above * on;

    // hat nuoc nho rot lai trong vet
    float2 bd = float2(d.x, (fract(f.y * 10.0) - 0.5) / (10.0 * cells.y));
    float bead = (1.0 - smoothstep(0.6, 1.0, length(bd) / (r * 0.45))) * above * on;

    return { d / r * m + bd / (r * 0.45) * bead * (1.0 - m), max(m, bead), trail };
}

static Drops vehicleDrops(float2 meshUV, constant RainParams &p) {
    float2 uv = meshUV * p.tiling;
    Drops a = staticDrops(uv, 55.0, p);
    Drops b = staticDrops(uv + 0.37, 110.0, p);
    Drops s = slidingDrops(uv, p);

    float keep = (1.0 - s.trail) * (1.0 - s.mask);   // giot chay quet sach giot nho
    Drops o;
    o.n = s.n + (a.n + b.n * (1.0 - a.mask)) * keep;
    o.mask = max(s.mask, max(a.mask, b.mask) * keep);
    o.trail = s.trail;
    return o;
}

// KINH XE: sceneColor = anh phia sau kinh, screenUV = toa do man hinh cua pixel
static float4 applyGlass(float4 glass, float2 meshUV, float2 screenUV,
                         texture2d<float> sceneColor, sampler smp,
                         constant RainParams &p) {
    Drops d = vehicleDrops(meshUV, p);
    float3 behind = sceneColor.sample(smp, screenUV - d.n * p.refract).rgb;
    float light = saturate(dot(d.n, float2(-0.5, -0.8))) * d.mask;
    float rim = smoothstep(0.55, 1.0, length(d.n)) * d.mask;
    float3 water = behind * (1.0 - 0.35 * rim) + light * 0.5;
    float3 color = mix(glass.rgb, water, d.mask);
    color += d.trail * 0.03;
    return float4(color, max(glass.a, d.mask * 0.9));
}

// SON XE: goi TRUOC khi tinh anh sang de giot bat sang theo den va troi
static float3 applyPaintNormal(float3 N, float3 T, float3 B, float2 meshUV,
                               constant RainParams &p) {
    Drops d = vehicleDrops(meshUV, p);
    return normalize(N + (T * d.n.x + B * d.n.y) * 0.8);
}

struct VOut { float4 pos [[position]]; };
static float4 shade(float2 uv, constant RainParams &p) {
    Drops d = vehicleDrops(uv, p);
    float light = saturate(dot(d.n, float2(-0.5, -0.8)));
    float rim = smoothstep(0.5, 1.0, length(d.n));
    float3 c = mix(float3(0.55, 0.62, 0.68), float3(1.0), light);
    c *= 1.0 - 0.6 * rim * (1.0 - light);
    float a = max(d.mask * (0.25 + 0.55 * max(light, rim)), d.trail * 0.12);
    return float4(c, a);
}
#define OVERLAY(NAME, TYPE) \
struct In##NAME { TYPE uv [[user(locn0)]]; }; \
fragment float4 NAME(In##NAME in [[stage_in]], constant RainParams &p [[buffer(30)]], constant uint &zw [[buffer(29)]]) { \
    float4 v = float4(PAD_##NAME); \
    return shade(zw ? v.zw : v.xy, p); }
#define PAD_ov4 in.uv
#define PAD_ov3 in.uv, 0.0
#define PAD_ov2 in.uv, in.uv
OVERLAY(ov4, float4)
OVERLAY(ov3, float3)
OVERLAY(ov2, float2)
