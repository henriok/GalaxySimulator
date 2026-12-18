#include <metal_stdlib>
using namespace metal;

// Layout must match GPUStar and Uniforms in MetalView.swift (48 and 160 bytes).
// info = (render index, flags, rgba, extinction A_G as float bits).
struct Star { float4 high; float4 low; uint4 info; };
struct Uniforms { float4x4 matrix; float4 originHigh; float4 originLow; float4 viewport; float4 filters; uint4 options; uint4 layers; };
struct VertexOut { float4 position [[position]]; float2 uv; float3 color; float alpha; };

// Mirror of keepsInThinnedCore in SceneMath.swift; fullRadius < 0 disables thinning.
// Magnitude is +inf for stars without one. `distance` is from the Sun; the taper runs on the distance to the
// nearest centre: the Sun or one of `count` homeworld centres (scene coordinates, xyz).
constant int maxThinningCentres = 8;
static bool keepsInThinnedCore(float distance, float3 position, float magnitude, float extinction, bool named, float fullRadius,
                               constant float4 *centres, uint count) {
    if (fullRadius < 0) return true;
    float full = max(fullRadius, 1.0f);
    const float edge = 326.156f;
    float radial = distance;
    for (uint i = 0; i < min(count, uint(maxThinningCentres)); i++) radial = min(radial, length(position - centres[i].xyz));
    if (radial <= full || radial >= edge || named) return true;
    if (isinf(magnitude)) return false;
    if (magnitude <= 6.5f) return true;
    float absolute = magnitude - 5 * log10(distance / 32.6156f) - extinction;
    float t = log(radial / full) / log(edge / full);
    return absolute <= 16.0f + (0.5f - 16.0f) * t;
}

vertex VertexOut starVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                            constant Star *stars [[buffer(0)]], constant Uniforms &u [[buffer(1)]],
                            constant float4 *centres [[buffer(2)]], constant float4 &focus [[buffer(3)]]) {
    Star star = stars[instanceID];
    uint flags = star.info.y;
    // Filters run per frame on the GPU: distance, magnitude, reliable distance and name mode.
    bool visible = star.low.w <= u.filters.x && star.high.w <= u.filters.y
        && (!u.options.x || (flags & 1))
        // Catalogue layers (bits 8...31): visible when any of the star's layers is on; no layer bits = always.
        && ((flags >> 8) == 0 || ((flags >> 8) & u.layers.x) != 0)
        && (!u.options.y || (u.options.y == 1 ? (flags & 2) : (flags & 4)))
        && keepsInThinnedCore(star.low.w, star.high.xyz + star.low.xyz, star.high.w, as_type<float>(star.info.w), flags & 18, u.filters.z, centres, uint(u.filters.w));
    // High/low float pairs keep precision relative to the double-precision camera target.
    float3 relative = (star.high.xyz - u.originHigh.xyz) + (star.low.xyz - u.originLow.xyz);
    float4 clip = u.matrix * float4(relative, 1);
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    float2 corner = corners[vertexID];
    VertexOut out;
    if (!visible || clip.w <= 0 || clip.z < 0) {
        out.position = float4(2,2,2,1); out.uv = corner; out.color = 0; out.alpha = 0; return out;
    }
    float brightness = 1.0f;
    if (u.options.z) {
        // "Jordsynlighet": apparent magnitude from the focus point (w = 1) or the Sun. M_G0 is recovered from the
        // Earth magnitude, distance and Earth-line extinction; no extinction is applied along the focus line.
        float magnitude = star.high.w;
        if (focus.w > 0 && !isinf(magnitude)) {
            float absolute = star.low.w < 0.001f ? 4.83f : magnitude - 5 * log10(star.low.w / 32.6156f) - as_type<float>(star.info.w);
            float3 position = star.high.xyz + star.low.xyz;
            magnitude = absolute + 5 * log10(max(length(position - focus.xyz), 1e-4f) / 32.6156f);
        }
        brightness = clamp((8 - magnitude) / 12, 0.08f, 1.0f);
    }
    float radius = clamp(90.0f / clip.w, 1.2f, 7.0f) * u.viewport.z;
    if (star.info.x == u.options.w) radius = max(radius, 5.0f * u.viewport.z);
    clip.xy += corner * radius * 2 / u.viewport.xy * clip.w;
    out.position = clip; out.uv = corner;
    uint rgba = star.info.z;
    float3 srgb = float3(rgba & 255, (rgba >> 8) & 255, (rgba >> 16) & 255) / 255;
    out.color = pow(srgb, float3(2.2f)); out.alpha = brightness;
    return out;
}

fragment float4 starFragment(VertexOut in [[stage_in]]) {
    float radius = length(in.uv);
    if (radius > 1) discard_fragment();
    float profile = exp(-radius * radius * 5) * (1 - smoothstep(0.75f, 1.0f, radius));
    return float4(in.color, profile * in.alpha);
}

// Smoke-test probe for keepsInThinnedCore: every kept star adds 1 to a 1x1 r32Float target.
struct ProbeOut { float4 position [[position]]; float size [[point_size]]; };
vertex ProbeOut starThinningProbe(uint id [[vertex_id]], constant Star *stars [[buffer(0)]], constant float &fullRadius [[buffer(1)]],
                                  constant float4 *centres [[buffer(2)]], constant uint &count [[buffer(3)]]) {
    Star star = stars[id];
    bool kept = keepsInThinnedCore(star.low.w, star.high.xyz + star.low.xyz, star.high.w, as_type<float>(star.info.w), star.info.y & 18, fullRadius, centres, count);
    ProbeOut out; out.position = kept ? float4(0, 0, 0.5f, 1) : float4(2, 2, 2, 1); out.size = 1; return out;
}
fragment float4 starThinningCount() { return float4(1, 0, 0, 1); }
