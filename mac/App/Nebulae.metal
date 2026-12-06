#include <metal_stdlib>
using namespace metal;

// Layout must match GPUNebula and NebulaUniforms in NebulaRenderer.swift.
struct NebulaGPU {
    float4 high;      // xyz: scene position (high float), w: bounding radius (ly)
    float4 low;       // xyz: low float part, w: type index
    float4 radii;     // xyz: ellipsoid semi-axes (ly), w: shell flag
    float4 rotation;  // unit quaternion, deterministic per object
    float4 params;    // x: seed, y: selected flag, z: light count, w: catalog index (into the light buffer)
};
// Up to kMaxLights illuminating stars per nebula, see NebulaRenderer.swift.
constant int kMaxLights = 4;
struct NebulaLight {
    float4 position;  // xyz: star position relative to the nebula center (ly), w: unused
    float4 color;     // rgb: linear star color, a: intensity (1 = absolute magnitude -2)
};
struct NebulaUniforms {
    float4x4 matrix;
    float4 right;     // xyz: camera right, w: aspect * tan(fov / 2)
    float4 up;        // xyz: camera up, w: tan(fov / 2)
    float4 forward;   // xyz: camera forward, w: background red
    float4 originHigh;
    float4 originLow;
    float4 camera;    // xyz: camera position relative to target, w: brightness
    float4 viewport;  // xy: drawable size, zw: background green, blue
};
struct NebulaOut {
    float4 position [[position]];
    float3 center;    // object center relative to camera target
    uint instance [[flat]];
};

static float3 rotate(float4 q, float3 v) { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
static float3 unrotate(float4 q, float3 v) { return rotate(float4(-q.xyz, q.w), v); }

// Cheap 3D value noise and fbm; evaluated in object space so the cloud looks different from every angle.
static float hash3(float3 p) { p = fract(p * 0.3183099f + 0.1f); p *= 17; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
static float noise3(float3 x) {
    float3 i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
    return mix(mix(mix(hash3(i), hash3(i + float3(1,0,0)), f.x), mix(hash3(i + float3(0,1,0)), hash3(i + float3(1,1,0)), f.x), f.y),
               mix(mix(hash3(i + float3(0,0,1)), hash3(i + float3(1,0,1)), f.x), mix(hash3(i + float3(0,1,1)), hash3(i + float3(1,1,1)), f.x), f.y), f.z);
}
static float fbm(float3 p) { float v = 0, a = 0.5f; for (int i = 0; i < 4; i++) { v += a * noise3(p); p = p * 2.03f + 7.1f; a *= 0.5f; } return v; }
// Ridged noise: thin bright ridges where the noise crosses 0.5, giving thread-like filaments.
static float ridged(float3 p) {
    float a = 1 - abs(2 * noise3(p) - 1), b = 1 - abs(2 * noise3(p * 2.1f + 3.3f) - 1);
    return pow(a, 5.0f) * 0.7f + pow(b, 7.0f) * 0.3f;
}

vertex NebulaOut nebulaVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                              constant NebulaGPU *nebulae [[buffer(0)]], constant NebulaUniforms &u [[buffer(1)]]) {
    NebulaGPU n = nebulae[instanceID];
    float3 center = (n.high.xyz - u.originHigh.xyz) + (n.low.xyz - u.originLow.xyz);
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    float2 corner = corners[vertexID];
    NebulaOut out; out.center = center; out.instance = instanceID;
    float3 toCamera = u.camera.xyz - center;
    float distance = length(toCamera);
    float radius = n.high.w * 1.05f;
    if (distance < radius * 1.2f) {
        // Camera is inside or very near the volume: cover the whole screen and march from the eye.
        out.position = float4(corner, 0.0f, 1); return out;
    }
    // Camera-facing quad enlarged so the projected sphere always fits inside it.
    float3 forward = toCamera / distance;
    float3 right = normalize(cross(abs(forward.y) > 0.99f ? float3(1,0,0) : float3(0,1,0), forward));
    float3 up = cross(forward, right);
    float scale = radius * distance / sqrt(max(distance * distance - radius * radius, 1e-6f));
    float3 world = center + (right * corner.x + up * corner.y) * scale + forward * radius;
    out.position = u.matrix * float4(world, 1);
    return out;
}

// Returns the [near, far] ray parameters of a unit sphere hit, or near > far on a miss.
static float2 sphereHit(float3 origin, float3 direction) {
    float b = dot(origin, direction), c = dot(origin, origin) - 1;
    float h = b * b - c;
    if (h < 0) return float2(1, -1);
    h = sqrt(h);
    return float2(-b - h, -b + h);
}

fragment float4 nebulaFragment(NebulaOut in [[stage_in]], constant NebulaGPU *nebulae [[buffer(0)]],
                               constant NebulaUniforms &u [[buffer(1)]], constant NebulaLight *lights [[buffer(2)]]) {
    NebulaGPU n = nebulae[in.instance];
    // Build the view ray from the camera basis; unprojecting near the tiny near plane loses float precision.
    float2 ndc = float2(in.position.x / u.viewport.x * 2 - 1, 1 - in.position.y / u.viewport.y * 2);
    float3 eye = u.camera.xyz;
    float3 direction = normalize(u.forward.xyz + ndc.x * u.right.w * u.right.xyz + ndc.y * u.up.w * u.up.xyz);
    // Transform to unit-sphere object space (rotation, then non-uniform scale).
    float3 radii = max(n.radii.xyz, 1e-3f);
    float3 origin = unrotate(n.rotation, eye - in.center) / radii;
    float3 localDir = unrotate(n.rotation, direction) / radii;
    float worldPerLocal = 1 / length(localDir);
    localDir *= worldPerLocal;
    float2 hit = sphereHit(origin, localDir);
    hit.x = max(hit.x, 0.0f);
    if (hit.x >= hit.y) discard_fragment();

    uint type = uint(n.low.w);
    bool shell = n.radii.w > 0.5f;
    float seed = n.params.x;
    float3 offset = float3(fract(seed * 0.000123f), fract(seed * 0.000371f), fract(seed * 0.000713f)) * 50;
    int lightCount = min(int(n.params.z), kMaxLights);
    float lightSoftening = max(n.high.w * 0.35f, 0.3f);
    const int steps = 28;
    float stepLength = (hit.y - hit.x) / steps;
    float3 emission = 0;
    float opticalDepth = 0;
    // Shell thickness relative to the radius; SNR shells are thin and filamentary.
    float thickness = type == 4 ? 0.08f : 0.16f;
    for (int i = 0; i < steps; i++) {
        float t = hit.x + (i + 0.5f) * stepLength;
        float3 p = origin + localDir * t;
        float r = length(p);
        float density;
        float3 color;
        if (shell) {
            // Limb-brightened spherical shell: density only near r = 1 - thickness / 2, so path length
            // through the shell is longest at the projected edge and a ring appears from any direction.
            float shellRadius = 1 - thickness;
            if (type == 4) {
                // SNR: the shock front is torn and uneven, so the shell radius itself wanders with
                // (single-octave, cheap) noise. Large SNRs fill the screen, so keep this light.
                shellRadius -= (noise3(p * 2.5f + offset + 41) - 0.5f) * 0.25f;
            }
            float d = abs(r - shellRadius) / thickness;
            density = exp(-d * d * (type == 4 ? 1.5f : 3.0f));
            if (density < 0.01f) continue;
            float filament = fbm(p * (type == 4 ? 6.0f : 3.0f) + offset);
            density *= type == 4 ? (smoothstep(0.35f, 0.75f, filament) + pow(1 - abs(2 * filament - 1), 6.0f) * 1.5f) * 2.0f : 0.5f + filament;
            if (type == 3) {
                // PN: teal [O III] interior, red H-alpha / [N II] rim.
                float inner = exp(-r * r * 4) * 0.35f;
                color = mix(float3(0.15f, 0.9f, 0.75f), float3(1.0f, 0.25f, 0.2f), smoothstep(0.55f, 0.9f, r));
                density += inner;
            } else {
                // SNR: filaments shifting between H-alpha red and [O III] blue.
                float hue = fbm(p * 2 + offset + 13);
                color = mix(float3(1.0f, 0.22f, 0.25f), float3(0.3f, 0.55f, 1.0f), smoothstep(0.35f, 0.65f, hue));
            }
        } else {
            // Irregular cloud. The boundary radius is displaced by noise so the edge is ragged and soft,
            // the body mixes broad domain-warped fbm with ridged filaments that reach past the bulk.
            float3 w = float3(fbm(p * 1.5f + offset), fbm(p * 1.5f + offset + 5), fbm(p * 1.5f + offset + 9));
            float3 warp = p + 0.7f * w;
            float noise = fbm(warp * 2.2f + offset);
            // Reuse the warp noise to displace the boundary (no extra fbm per sample).
            float edge = r + (w.x + w.y - 1.0f) * 0.6f;
            float body = smoothstep(0.95f, 0.15f, edge);
            float reach = smoothstep(1.0f, 0.55f, r);
            float gate = smoothstep(0.3f, 0.6f, noise) * reach;
            float filament = gate > 0.01f ? ridged(warp * 3.2f + offset + 31) : 0.0f;
            density = body * body * smoothstep(0.35f, 0.9f, noise + body * 0.25f) * 1.3f + gate * filament * 1.6f;
            if (type == 0) {
                // Emission: pink-red H-alpha with teal [O III] in the hot core.
                color = mix(float3(0.25f, 0.85f, 0.8f), float3(1.0f, 0.28f, 0.42f), smoothstep(0.0f, 0.55f, r + noise * 0.3f));
            } else if (type == 1) {
                color = float3(0.35f, 0.55f, 1.0f);
            } else {
                // Dark: pure absorber, no own light.
                color = 0;
            }
            if (lightCount > 0 && type != 2) {
                // Illumination by nearby catalog stars (inverse-square, softened by the cloud size).
                float3 world = rotate(n.rotation, p * radii);
                float3 lit = 0;
                for (int k = 0; k < lightCount; k++) {
                    NebulaLight light = lights[in.instance * kMaxLights + k];
                    float3 delta = light.position.xyz - world;
                    float falloff = 1 / (1 + dot(delta, delta) / (lightSoftening * lightSoftening));
                    // Reflection nebulae take the star's color; emission gas keeps its line colors.
                    lit += (type == 1 ? light.color.rgb : float3(1)) * light.color.a * falloff;
                }
                color *= 0.3f + 1.7f * (1 - exp(-lit));
            }
        }
        float worldStep = stepLength * worldPerLocal;
        emission += color * density * worldStep;
        opticalDepth += density * worldStep;
    }
    // Normalize per object so large and small nebulae get comparable surface brightness,
    // then exaggerate with the user slider.
    float scale = 1 / max(n.radii.x + n.radii.y + n.radii.z, 1e-3f) * 1.5f;
    float brightness = u.camera.w * (n.params.y > 0.5f ? 1.8f : 1.0f);
    // Fade when the camera is close to or inside the volume so it does not wash out the view.
    float eyeDistance = length(eye - in.center);
    float nearFade = smoothstep(0.0f, 1.5f, eyeDistance / max(n.high.w, 1e-3f)) * 0.65f + 0.35f;
    // Soft exponential tonemap: strong exaggeration without clipping bright cores.
    float3 rgb = 1 - exp(-emission * scale * brightness * nearFade * 3.5f);
    if (type == 2) {
        // Pure absorber, not tied to the emission gain. Premultiplied: the result blends what is behind
        // towards the scene background colour, so an opaque cloud matches empty sky instead of being blacker.
        float alpha = saturate((1 - exp(-opticalDepth * scale * 9.0f)) * nearFade) * 0.9f;
        float3 background = float3(u.forward.w, u.viewport.z, u.viewport.w);
        return float4(background * alpha, alpha);
    }
    return float4(rgb, 0);
}
