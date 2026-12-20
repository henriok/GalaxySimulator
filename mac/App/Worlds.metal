#include <metal_stdlib>
using namespace metal;

// Shared by the system, planet and surface views (WorldRenderer.swift). Layouts must match the Swift structs.
// No textures anywhere: everything is meshes plus procedural noise evaluated here.

struct WorldUniforms {
    float4x4 viewProjection;
    float4 cameraPosition;   // xyz world, w = time (s)
    float4 lightPosition;    // xyz world position of the star, w = star radius (world)
    float4 lightColor;       // rgb, w = ambient
    float4 viewport;         // width, height, pixel scale, exposure
};

struct ObjectUniforms {
    float4x4 model;          // object -> world (rotation, tilt, scale, translation)
    float4x4 spin;           // object rotation only (for normals and the planet frame)
    float4 center;           // xyz world centre, w = radius (world)
    float4 color0;           // base colour / band colour A, w = mode
    float4 color1;           // band colour B / cloud colour, w = cloud cover
    float4 color2;           // band colour C / atmosphere colour, w = atmosphere thickness
    float4 params;           // x band count, y turbulence, z seed, w emissive strength
    float4 storm;            // xyz object-space storm direction, w = angular size (rad)
    float4 stormColor;       // rgb, w = ring tilt shadow on (1)
    float4 ringNormal;       // xyz world ring-plane normal, w = ring inner radius (world)
    float4 ringInfo;         // x outer radius (world), y opacity, z gap inner, w gap outer (world)
    float4 occluder;         // xyz world centre and w radius of a body that can shadow this one (or w = 0)
};

struct WorldVertex { float4 position; float4 normal; float4 color; };

struct PlanetOut {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float3 local;            // object-space unit direction (planet frame)
    float4 color;
    float water;
};

// ---------- Procedural noise (hash-based value noise; deterministic, texture-free) ----------

static float hash31(float3 p) {
    p = fract(p * 0.1031f);
    p += dot(p, p.zyx + 31.32f);
    return fract((p.x + p.y) * p.z);
}

static float valueNoise(float3 p) {
    float3 i = floor(p), f = fract(p);
    float3 u = f * f * (3 - 2 * f);
    float a = hash31(i), b = hash31(i + float3(1, 0, 0)), c = hash31(i + float3(0, 1, 0)), d = hash31(i + float3(1, 1, 0));
    float e = hash31(i + float3(0, 0, 1)), g = hash31(i + float3(1, 0, 1)), h = hash31(i + float3(0, 1, 1)), k = hash31(i + float3(1, 1, 1));
    return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y), mix(mix(e, g, u.x), mix(h, k, u.x), u.y), u.z) * 2 - 1;
}

static float fbm(float3 p, int octaves) {
    float sum = 0, amplitude = 0.5f, norm = 0;
    for (int i = 0; i < octaves; i++) {
        sum += valueNoise(p) * amplitude;
        norm += amplitude; amplitude *= 0.5f; p = p * 2.02f + 1.7f;
    }
    return sum / norm;
}

// ---------- Analytic shadows ----------

// Fraction of light reaching `p` past a sphere (centre, radius) in front of the light: soft-edged.
static float sphereShadow(float3 p, float3 lightPos, float lightRadius, float4 sphere) {
    if (sphere.w <= 0) return 1;
    float3 toLight = lightPos - p;
    float distanceToLight = length(toLight);
    float3 dir = toLight / distanceToLight;
    float3 oc = sphere.xyz - p;
    float along = dot(oc, dir);
    if (along <= 0 || along >= distanceToLight) return 1;
    float closest = length(oc - dir * along);
    // Penumbra width from the apparent size of the star at the occluder.
    float penumbra = max(lightRadius * along / distanceToLight, sphere.w * 0.02f);
    return smoothstep(sphere.w - penumbra, sphere.w + penumbra, closest);
}

// Transmission through the ring plane towards the light (ring shadow on the planet).
static float ringShadow(float3 p, float3 lightPos, constant ObjectUniforms &o) {
    if (o.ringInfo.x <= 0) return 1;
    float3 dir = normalize(lightPos - p);
    float3 n = o.ringNormal.xyz;
    float denominator = dot(dir, n);
    if (abs(denominator) < 1e-5f) return 1;
    float t = dot(o.center.xyz - p, n) / denominator;
    if (t <= 0) return 1;
    float r = length(p + dir * t - o.center.xyz);
    if (r < o.ringNormal.w || r > o.ringInfo.x) return 1;
    if (r > o.ringInfo.z && r < o.ringInfo.w) return 1;
    float band = 0.75f + 0.25f * sin(r / o.center.w * 40);
    return 1 - o.ringInfo.y * band * 0.85f;
}

// ---------- Planet bodies ----------
// Modes (color0.w): 0 terrain mesh with vertex colours, 1 banded giant, 2 plain body, 3 emissive star.

vertex PlanetOut planetVertex(uint id [[vertex_id]], constant WorldVertex *vertices [[buffer(0)]],
                              constant WorldUniforms &u [[buffer(1)]], constant ObjectUniforms &o [[buffer(2)]]) {
    WorldVertex v = vertices[id];
    float4 world = o.model * float4(v.position.xyz, 1);
    PlanetOut out;
    out.position = u.viewProjection * world;
    out.world = world.xyz;
    out.normal = normalize((o.spin * float4(v.normal.xyz, 0)).xyz);
    out.local = normalize(v.position.xyz);
    out.color = v.color;
    out.water = v.normal.w;
    return out;
}

static float3 giantColor(float3 local, constant ObjectUniforms &o, float time) {
    float lat = local.y;
    float turbulence = o.params.y;
    float warp = fbm(local * 3.0f + o.params.z, 4) * turbulence * 0.35f
               + fbm(float3(local.x * 6, lat * 30, local.z * 6) + float3(time * 0.002f, 0, 0), 3) * turbulence * 0.08f;
    float band = sin((lat + warp) * o.params.x * 1.5708f);
    float fine = fbm(float3(local.x * 2, (lat + warp) * 60, local.z * 2), 3);
    float3 color = mix(o.color0.rgb, o.color1.rgb, smoothstep(-0.6f, 0.6f, band));
    color = mix(color, o.color2.rgb, smoothstep(0.55f, 1.0f, abs(fine)) * 0.6f);
    // Darker, desaturated poles.
    color *= 1 - 0.35f * smoothstep(0.7f, 0.98f, abs(lat));
    if (o.storm.w > 0) {
        float d = acos(clamp(dot(local, normalize(o.storm.xyz)), -1.0f, 1.0f)) / o.storm.w;
        // Oval storm, a little wider east-west.
        float swirl = fbm(local * 25 + time * 0.01f, 3) * 0.25f;
        color = mix(color, o.stormColor.rgb, (1 - smoothstep(0.5f, 1.0f, d + swirl)) * 0.9f);
    }
    return color;
}

fragment float4 planetFragment(PlanetOut in [[stage_in]], constant WorldUniforms &u [[buffer(1)]],
                               constant ObjectUniforms &o [[buffer(2)]]) {
    int mode = int(o.color0.w + 0.5f);
    float3 n = normalize(in.normal);
    float3 toLight = u.lightPosition.xyz - in.world;
    float3 l = normalize(toLight);
    float3 v = normalize(u.cameraPosition.xyz - in.world);
    if (mode == 3) {
        // Star: limb-darkened emissive disk with slowly boiling granulation.
        float mu = max(dot(n, v), 0.0f);
        float granulation = 0.9f + 0.1f * fbm(in.local * 18 + u.cameraPosition.w * 0.05f, 4);
        float3 color = o.color0.rgb * (0.45f + 0.55f * pow(mu, 0.6f)) * granulation * o.params.w;
        return float4(color, 1);
    }
    float3 albedo = mode == 0 ? in.color.rgb : mode == 1 ? giantColor(in.local, o, u.cameraPosition.w) : o.color0.rgb;
    if (mode == 2) albedo *= 0.85f + 0.15f * fbm(in.local * 6 + o.params.z, 4);
    // Self-shadowing (terminator) plus analytic ring and moon/planet shadows.
    float diffuse = max(dot(n, l), 0.0f);
    float sphereTerm = smoothstep(-0.05f, 0.1f, dot(normalize(in.world - o.center.xyz), l));
    float shadow = ringShadow(in.world, u.lightPosition.xyz, o) * sphereShadow(in.world, u.lightPosition.xyz, u.lightPosition.w, o.occluder);
    // Cloud shadows on the ground, from the same procedural field as the cloud shell.
    float cloudCover = o.color1.w;
    if (mode == 0 && cloudCover > 0) {
        float3 spun = in.local + float3(u.cameraPosition.w * 0.004f, 0, 0);
        float c = smoothstep(1 - cloudCover * 1.25f, 1.15f - cloudCover, fbm(spun * 4.2f + o.params.z, 5) * 0.5f + 0.5f);
        shadow *= 1 - c * 0.45f;
    }
    float3 light = u.lightColor.rgb * diffuse * sphereTerm * shadow;
    float3 color = albedo * (light + u.lightColor.w);
    if (in.water > 0.5f) {
        float3 h = normalize(l + v);
        float spec = pow(max(dot(n, h), 0.0f), 90.0f) * 0.9f + pow(max(dot(n, h), 0.0f), 12.0f) * 0.06f;
        color += u.lightColor.rgb * spec * sphereTerm * shadow;
    }
    return float4(color * u.viewport.w, 1);
}

// PlanetKit summary map (equirectangular, clouds baked in) on the app's sphere, lit like planetFragment.
// The map's frame is PlanetKit's planet frame: lon = atan2(z, x), v = 0 at the north pole.
fragment float4 summaryFragment(PlanetOut in [[stage_in]], constant WorldUniforms &u [[buffer(1)]],
                                constant ObjectUniforms &o [[buffer(2)]],
                                texture2d<float> map [[texture(0)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    float3 d = normalize(in.local);
    float2 uv = float2(atan2(d.z, d.x) / (2 * M_PI_F) + 0.5f, 0.5f - asin(clamp(d.y, -1.0f, 1.0f)) / M_PI_F);
    float3 albedo = map.sample(s, uv).rgb;
    float3 n = normalize(in.normal);
    float3 l = normalize(u.lightPosition.xyz - in.world);
    float diffuse = max(dot(n, l), 0.0f);
    float sphereTerm = smoothstep(-0.05f, 0.1f, dot(normalize(in.world - o.center.xyz), l));
    float shadow = ringShadow(in.world, u.lightPosition.xyz, o) * sphereShadow(in.world, u.lightPosition.xyz, u.lightPosition.w, o.occluder);
    float3 color = albedo * (u.lightColor.rgb * diffuse * sphereTerm * shadow + u.lightColor.w);
    return float4(color * u.viewport.w, 1);
}

// ---------- Cloud and atmosphere shells (same sphere mesh, scaled) ----------
// Clouds: procedural fBm coverage, lit by the star, with alpha blending.

fragment float4 cloudFragment(PlanetOut in [[stage_in]], constant WorldUniforms &u [[buffer(1)]],
                              constant ObjectUniforms &o [[buffer(2)]]) {
    float cover = o.color1.w;
    float3 spun = in.local + float3(u.cameraPosition.w * 0.004f, 0, 0);
    float base = fbm(spun * 4.2f + o.params.z, 5) * 0.5f + 0.5f;
    // Latitude belts: storm tracks at mid-latitudes, clearer subtropics.
    float lat = abs(in.local.y);
    float belts = 0.12f * smoothstep(0.55f, 0.8f, lat) - 0.08f * (1 - smoothstep(0.08f, 0.25f, abs(lat - 0.45f)));
    // Cover maps to a threshold on the noise: 0.55 (Earth) leaves roughly two thirds of the globe clear.
    float threshold = 0.74f - cover * 0.36f;
    float density = smoothstep(threshold, threshold + 0.13f, base + belts);
    density *= 0.55f + 0.45f * (fbm(spun * 16, 3) * 0.5f + 0.5f);
    float3 n = normalize(in.normal);
    float3 l = normalize(u.lightPosition.xyz - in.world);
    float sphereTerm = smoothstep(-0.1f, 0.15f, dot(normalize(in.world - o.center.xyz), l));
    float shadow = ringShadow(in.world, u.lightPosition.xyz, o) * sphereShadow(in.world, u.lightPosition.xyz, u.lightPosition.w, o.occluder);
    float lit = max(dot(n, l), 0.0f) * sphereTerm * shadow;
    float3 color = o.color1.rgb * (u.lightColor.rgb * lit + u.lightColor.w * 0.5f);
    return float4(color * u.viewport.w, density * 0.85f);
}

// Atmosphere: rim glow that is strongest at the limb and on the day side, reddened at the terminator.
fragment float4 atmosphereFragment(PlanetOut in [[stage_in]], constant WorldUniforms &u [[buffer(1)]],
                                   constant ObjectUniforms &o [[buffer(2)]]) {
    float3 n = normalize(in.world - o.center.xyz);
    float3 v = normalize(u.cameraPosition.xyz - in.world);
    float3 l = normalize(u.lightPosition.xyz - in.world);
    float rim = 1 - abs(dot(n, v));
    float day = dot(n, l);
    float glow = pow(rim, 3.0f) * smoothstep(-0.25f, 0.35f, day);
    float3 sunset = float3(1.0f, 0.45f, 0.2f);
    float3 color = mix(o.color2.rgb, sunset, (1 - smoothstep(-0.1f, 0.3f, day)) * 0.6f);
    float shadow = sphereShadow(in.world, u.lightPosition.xyz, u.lightPosition.w, o.occluder);
    return float4(color * glow * o.color2.w * 1.6f * shadow * u.viewport.w, 0);
}

// ---------- Rings: a flat annulus mesh (position.xy in units of the ring outer radius) ----------

struct RingOut { float4 position [[position]]; float3 world; float radius; };

vertex RingOut ringVertex(uint id [[vertex_id]], constant float4 *vertices [[buffer(0)]],
                          constant WorldUniforms &u [[buffer(1)]], constant ObjectUniforms &o [[buffer(2)]]) {
    float4 world = o.model * float4(vertices[id].x, 0, vertices[id].y, 1);
    RingOut out;
    out.position = u.viewProjection * world;
    out.world = world.xyz;
    out.radius = length(world.xyz - o.center.xyz);
    return out;
}

fragment float4 ringFragment(RingOut in [[stage_in]], constant WorldUniforms &u [[buffer(1)]], constant ObjectUniforms &o [[buffer(2)]]) {
    float inner = o.ringNormal.w, outer = o.ringInfo.x;
    if (in.radius < inner || in.radius > outer) discard_fragment();
    float t = (in.radius - inner) / (outer - inner);
    // Ringlets from layered sines and 1D noise; the configured gap is nearly empty.
    float ringlets = 0.6f + 0.25f * sin(t * 140) + 0.15f * sin(t * 37 + 1.3f) + 0.2f * valueNoise(float3(t * 220, 0, 0));
    float density = clamp(ringlets, 0.0f, 1.0f) * o.ringInfo.y * smoothstep(0.0f, 0.05f, t) * (1 - smoothstep(0.93f, 1.0f, t));
    if (in.radius > o.ringInfo.z && in.radius < o.ringInfo.w) density *= 0.08f;
    // Planet shadow on the rings.
    float shadow = sphereShadow(in.world, u.lightPosition.xyz, u.lightPosition.w, float4(o.center.xyz, o.center.w));
    float3 l = normalize(u.lightPosition.xyz - in.world);
    float3 v = normalize(u.cameraPosition.xyz - in.world);
    // Lit side vs. unlit side: light diffusing through the ring is dimmer.
    float sameSide = sign(dot(l, o.ringNormal.xyz)) == sign(dot(v, o.ringNormal.xyz)) ? 1.0f : 0.45f;
    float3 color = o.color0.rgb * (0.9f + 0.2f * valueNoise(float3(t * 60, 3, 0))) * (u.lightColor.rgb * shadow * sameSide + u.lightColor.w);
    return float4(color * u.viewport.w, density);
}

// ---------- Screen-facing glow sprites (star corona, planet markers) ----------

struct GlowOut { float4 position [[position]]; float2 uv; float4 color; };
struct Glow { float4 center; float4 color; };   // center.w = radius in world units; color.w = intensity

vertex GlowOut glowVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant Glow *glows [[buffer(0)]],
                          constant WorldUniforms &u [[buffer(1)]], constant float4x4 &billboard [[buffer(2)]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    Glow g = glows[instance];
    float2 c = corners[id];
    float3 offset = (billboard * float4(c * g.center.w, 0, 0)).xyz;
    GlowOut out;
    out.position = u.viewProjection * float4(g.center.xyz + offset, 1);
    out.uv = c;
    out.color = g.color;
    return out;
}

fragment float4 glowFragment(GlowOut in [[stage_in]]) {
    float r = length(in.uv);
    if (r > 1) discard_fragment();
    float profile = exp(-r * r * 6) * 0.6f + pow(max(1 - r, 0.0f), 3.0f) * 0.4f;
    return float4(in.color.rgb * profile * in.color.w, 0);
}

// ---------- Lines (orbits): line-strip vertices with a per-vertex alpha ----------

struct LineOut { float4 position [[position]]; float4 color; };

vertex LineOut lineVertex(uint id [[vertex_id]], constant float4 *points [[buffer(0)]], constant WorldUniforms &u [[buffer(1)]],
                          constant float4 &color [[buffer(2)]]) {
    LineOut out;
    out.position = u.viewProjection * float4(points[id].xyz, 1);
    out.color = float4(color.rgb, color.a * points[id].w);
    return out;
}

fragment float4 lineFragment(LineOut in [[stage_in]]) { return in.color; }

// ---------- Belts and debris disks (PlanetKit 0.12 orbits): Kepler on the GPU, schematic radius ----------

// One particle: a (AU), e, inclination, node (rad); periapsis, mean anomaly at t = 0 (rad), period (days), size 0…1.
struct BeltParticle { float4 orbit; float4 phase; };
// x innermost AU (schematic scale), y days, z point size (px), w alpha; color.rgb.
struct BeltUniforms { float4 info; float4 color; };

struct BeltOut { float4 position [[position]]; float size [[point_size]]; float4 color; };

vertex BeltOut beltVertex(uint id [[vertex_id]], constant BeltParticle *particles [[buffer(0)]],
                          constant WorldUniforms &u [[buffer(1)]], constant BeltUniforms &b [[buffer(2)]]) {
    BeltParticle p = particles[id];
    float a = p.orbit.x, e = p.orbit.y;
    // Mean anomaly now; float precision is enough for the display clock (days mod period).
    float M = p.phase.y + 2 * M_PI_F * fract(b.info.y / p.phase.z);
    float E = M;
    for (int i = 0; i < 5; i++) E -= (E - e * sin(E) - M) / (1 - e * cos(E));
    float2 q = float2(cos(E) - e, sqrt(1 - e * e) * sin(E));   // orbital plane, units of a
    float rAU = a * length(q);
    // Same log compression as the planets (SchematicScale.orbitRadius).
    float r = 3 + 4 * log2(1 + rAU / max(b.info.x, 1e-4f));
    float2 d = normalize(q);
    // Rotate by the argument of periapsis, tilt by the inclination about the node line, turn by the node.
    float w = p.phase.x, inc = p.orbit.z, node = p.orbit.w;
    float2 v = float2(d.x * cos(w) - d.y * sin(w), d.x * sin(w) + d.y * cos(w)) * r;
    float3 orbitPlane = float3(v.x, v.y * sin(inc), v.y * cos(inc));
    float3 world = float3(orbitPlane.x * cos(node) - orbitPlane.z * sin(node), -orbitPlane.y,
                          -(orbitPlane.x * sin(node) + orbitPlane.z * cos(node)));
    BeltOut out;
    out.position = u.viewProjection * float4(world, 1);
    out.size = b.info.z * (0.6 + 1.4 * p.phase.w) * u.viewport.z;
    out.color = float4(b.color.rgb, b.info.w * (0.5 + 0.5 * p.phase.w));
    return out;
}

fragment float4 beltFragment(BeltOut in [[stage_in]], float2 c [[point_coord]]) {
    float r = length(c - 0.5) * 2;
    if (r > 1) discard_fragment();
    return float4(in.color.rgb, in.color.a * (1 - r * r));
}

// ---------- Habitable zone: a soft annulus in the ecliptic (Kopparapu et al. 2014 limits) ----------

// Schematic radii (world units): x optimistic inner, y conservative inner, z conservative outer, w optimistic outer.
struct ZoneUniforms { float4 radii; float4 info; };   // info.x intensity

struct ZoneOut { float4 position [[position]]; float2 plane; };

vertex ZoneOut zoneVertex(uint id [[vertex_id]], constant WorldUniforms &u [[buffer(1)]], constant ZoneUniforms &z [[buffer(2)]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    float2 c = corners[id] * z.radii.w * 1.05;
    ZoneOut out;
    out.position = u.viewProjection * float4(c.x, 0, c.y, 1);
    out.plane = c;
    return out;
}

fragment float4 zoneFragment(ZoneOut in [[stage_in]], constant ZoneUniforms &z [[buffer(2)]]) {
    float r = length(in.plane);
    float4 R = z.radii;
    if (r < R.x || r > R.w) discard_fragment();
    // Warm at the inner edge, green in the middle, cool at the outer edge.
    float t = saturate((r - R.x) / max(R.w - R.x, 1e-4f));
    float3 warm = float3(1.0, 0.45, 0.2), green = float3(0.25, 1.0, 0.45), cool = float3(0.3, 0.55, 1.0);
    float3 color = t < 0.5 ? mix(warm, green, t * 2) : mix(green, cool, t * 2 - 1);
    bool conservative = r >= R.y && r <= R.z;
    float alpha = z.info.x * (conservative ? 1.0 : 0.45);
    // Soft optimistic edges; thin lines at the conservative limits.
    float edge = min(r - R.x, R.w - r) / max(R.w - R.x, 1e-4f);
    alpha *= smoothstep(0.0, 0.08, edge);
    float px = fwidth(r) * 1.2;
    float line = max(1 - abs(r - R.y) / px, 1 - abs(r - R.z) / px);
    alpha += saturate(line) * 0.35;
    return float4(color, alpha);
}
// ---------- Surface sky: a fullscreen sky gradient and the catalog stars as points ----------

struct SkyUniforms {
    float4 milkyPole;               // xyz galactic north pole in the render frame, w = Milky Way strength
    float4 milkyCenter;             // xyz galactic centre direction in the render frame, w = 1 when a ground is drawn
    float4x4 inverseViewProjection; // clip -> world direction (camera at origin)
    float4 sunDirection;            // xyz local horizon frame (y up), w = sun angular radius (rad)
    float4 zenithColor;             // rgb, w = daylight factor (0 night ... 1 day)
    float4 horizonColor;            // rgb, w = star visibility multiplier
    float4 groundColor;             // rgb, w = exposure
    float4 sunColor;                // rgb, w = magnitude limit
    float4 viewport;                // width, height, pixel scale, time
};

struct SkyOut { float4 position [[position]]; float2 ndc; };

vertex SkyOut skyVertex(uint id [[vertex_id]]) {
    const float2 corners[] = {float2(-1,-1), float2(3,-1), float2(-1,3)};
    SkyOut out; out.position = float4(corners[id], 0, 1); out.ndc = corners[id]; return out;
}

fragment float4 skyFragment(SkyOut in [[stage_in]], constant SkyUniforms &s [[buffer(0)]]) {
    float4 world = s.inverseViewProjection * float4(in.ndc, 1, 1);
    float3 dir = normalize(world.xyz / world.w);
    float3 sun = normalize(s.sunDirection.xyz);
    float altitude = dir.y;
    float daylight = s.zenithColor.w;
    float3 color;
    // Faint Milky Way: a procedural band along the galactic plane, brighter towards the centre.
    float b = dot(dir, normalize(s.milkyPole.xyz));
    float centre = dot(dir, normalize(s.milkyCenter.xyz)) * 0.5f + 0.5f;
    float clumps = fbm(dir * 9, 5) * 0.5f + 0.5f;
    float dust = smoothstep(0.35f, 0.75f, fbm(dir * 14 + 3, 4) * 0.5f + 0.5f) * (1 - smoothstep(0.0f, 0.05f, abs(b)));
    float band = exp(-b * b * 160) * (0.35f + 0.65f * pow(centre, 3.0f)) * (0.55f + 0.6f * clumps) * (1 - dust * 0.7f);
    float3 milky = float3(0.75f, 0.78f, 0.9f) * band * s.milkyPole.w;
    if (s.milkyCenter.w < 0.5f) return float4((milky * (1 - s.zenithColor.w)) * s.groundColor.w, 1);
    if (altitude >= 0) {
        float t = pow(1 - altitude, 4.0f);
        color = mix(s.zenithColor.rgb, s.horizonColor.rgb, t);
        // Mie-like glow around the sun and a warm horizon band toward it at twilight. The aureole scales with
        // the disc's angular radius so the disc keeps its true size; the wide glow is unchanged.
        float cosAngle = dot(dir, sun);
        float angle = acos(clamp(cosAngle, -1.0f, 1.0f));
        float aureole = exp(-pow(angle / 0.025f, 2.0f)) * 0.3f + exp(-angle / 0.1f) * 0.15f;
        color += s.sunColor.rgb * (aureole + pow(max(cosAngle, 0.0f), 12.0f) * 0.25f) * smoothstep(-0.15f, 0.05f, sun.y);
        float twilight = (1 - smoothstep(0.0f, 0.25f, abs(sun.y + 0.03f))) * t;
        color += float3(0.9f, 0.4f, 0.15f) * twilight * pow(max(cosAngle * 0.5f + 0.5f, 0.0f), 3.0f) * 0.6f;
        // Sun disk: bright but hue-preserving (a red dwarf stays red instead of clipping to yellow-white).
        float disk = smoothstep(cos(s.sunDirection.w * 1.08f), cos(s.sunDirection.w * 0.92f), cosAngle);
        float3 diskColor = s.sunColor.rgb / max(max(s.sunColor.r, max(s.sunColor.g, s.sunColor.b)), 1e-4f);
        color = mix(color, diskColor, disk);
        color += milky * smoothstep(0.0f, 0.2f, altitude) * (1 - smoothstep(0.0f, 0.4f, daylight));
    } else {
        // Ground: procedural, gently varied terrain colour, lit by the sky; darker towards the nadir.
        float3 groundPoint = dir / max(-dir.y, 0.02f);
        float variation = fbm(float3(groundPoint.x * 0.6f, 0, groundPoint.z * 0.6f), 4) * 0.25f;
        float lit = 0.04f + daylight * 0.6f * max(sun.y + 0.1f, 0.0f) + 0.015f;
        color = s.groundColor.rgb * (1 + variation) * lit;
        color = mix(color, s.horizonColor.rgb * 0.5f, pow(1 + altitude, 30.0f) * 0.6f);
    }
    return float4(color * s.groundColor.w, 1);
}

struct SkyStar { float4 direction; float4 color; };   // direction.w = apparent magnitude
struct SkyStarOut { float4 position [[position]]; float2 uv; float4 color; };

vertex SkyStarOut skyStarVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant SkyStar *stars [[buffer(0)]],
                                constant float4x4 &viewProjection [[buffer(1)]], constant SkyUniforms &s [[buffer(2)]],
                                constant float4x4 &frame [[buffer(3)]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    SkyStar star = stars[instance];
    float2 c = corners[id];
    SkyStarOut out;
    float magnitude = star.direction.w;
    float limit = s.sunColor.w;
    float3 direction = (frame * float4(star.direction.xyz, 0)).xyz;
    float4 clip = viewProjection * float4(direction, 1);
    // frame[3].x > 0 means a horizon: stars below it are hidden by the ground.
    bool belowHorizon = frame[3].x > 0 && direction.y < -0.02f;
    // Hidden behind the star's disc (surface view: sunDirection is in the same frame).
    bool behindSun = frame[3].x > 0 && dot(direction, normalize(s.sunDirection.xyz)) > cos(s.sunDirection.w * 1.1f);
    if (magnitude > limit || belowHorizon || behindSun || clip.w <= 0) {
        out.position = float4(2, 2, 2, 1); out.uv = c; out.color = 0; return out;
    }
    // Flux relative to the limit; bright stars grow a little instead of saturating.
    float flux = pow(10.0f, -0.4f * (magnitude - limit));
    float size = clamp(1.2f + 1.6f * log10(max(flux, 1.0f)), 1.2f, 6.0f) * s.viewport.z;
    // Extinction near the horizon.
    float airmass = frame[3].x > 0 ? smoothstep(-0.02f, 0.25f, direction.y) : 1.0f;
    clip.xy += c * size * 2 / s.viewport.xy * clip.w;
    out.position = float4(clip.xy, clip.w * 0.99999f, clip.w);
    out.uv = c;
    float twinkle = 0.85f + 0.15f * sin(s.viewport.w * 7 + float(instance) * 1.7f);
    out.color = float4(star.color.rgb, clamp(flux, 0.0f, 1.0f) * 0.9f + 0.1f) * float4(1, 1, 1, airmass * s.horizonColor.w * twinkle);
    return out;
}

fragment float4 skyStarFragment(SkyStarOut in [[stage_in]]) {
    float r = length(in.uv);
    if (r > 1) discard_fragment();
    float profile = exp(-r * r * 4.5f);
    return float4(in.color.rgb * profile * in.color.a, 0);
}

// ---------- Background nebulae: billboards at infinity with their true angular size ----------

struct SkyNebulaSprite { float4 direction; float4 color; float4 shape; };  // direction.w = angular radius (rad); color.w = strength; shape: seed, type, aspect, angle
struct SkyNebulaOut { float4 position [[position]]; float2 uv; float4 color; float4 shape; float3 direction; float horizon; };

vertex SkyNebulaOut skyNebulaVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant SkyNebulaSprite *sprites [[buffer(0)]],
                                    constant float4x4 &viewProjection [[buffer(1)]], constant SkyUniforms &s [[buffer(2)]],
                                    constant float4x4 &frame [[buffer(3)]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    SkyNebulaSprite n = sprites[instance];
    float2 c = corners[id];
    float3 forward = normalize((frame * float4(n.direction.xyz, 0)).xyz);
    float3 right = normalize(cross(abs(forward.y) > 0.99f ? float3(1,0,0) : float3(0,1,0), forward));
    float3 up = cross(forward, right);
    // Rotated, elongated quad; the half-width is the tangent of the angular radius (quad at distance 1).
    float angle = n.shape.w;
    float2 axes = float2(1, n.shape.z) * tan(min(n.direction.w, 1.2f)) * 1.15f;
    float2 rc = float2(c.x * cos(angle) - c.y * sin(angle), c.x * sin(angle) + c.y * cos(angle));
    float2 e = float2(rc.x * axes.x, rc.y * axes.y);
    float3 p = forward + right * e.x + up * e.y;
    SkyNebulaOut out;
    float4 clip = viewProjection * float4(p, 1);
    // With a horizon, a nebula entirely below it is skipped; the rest is clipped per pixel in the fragment.
    bool below = frame[3].x > 0 && forward.y < -sin(min(n.direction.w * 1.15f * max(1.0f, n.shape.z), 1.5f)) - 0.05f;
    out.position = below ? float4(2, 2, 2, 1) : float4(clip.xy, clip.w * 0.99998f, clip.w);
    out.direction = p;
    out.horizon = frame[3].x;
    out.uv = c;
    out.color = n.color;
    out.shape = n.shape;
    return out;
}

fragment float4 skyNebulaFragment(SkyNebulaOut in [[stage_in]]) {
    float r = length(in.uv);
    if (r > 1) discard_fragment();
    float seed = in.shape.x;
    int type = int(in.shape.y + 0.5f);
    float3 q = float3(in.uv * 2.2f, seed * 0.37f);
    float noise = fbm(q + float3(seed * 0.013f, seed * 0.029f, 0), 5) * 0.5f + 0.5f;
    float wisps = fbm(q * 2.3f + 7, 4) * 0.5f + 0.5f;
    float density;
    if (type == 3) {
        // Planetary nebula: a bright ring with a faint centre.
        density = exp(-pow((r - 0.55f) / 0.18f, 2.0f)) * (0.7f + 0.5f * noise) + exp(-r * r * 12) * 0.25f;
    } else if (type == 4) {
        // Supernova remnant: filamentary shell.
        density = exp(-pow((r - 0.75f) / 0.12f, 2.0f)) * smoothstep(0.45f, 0.75f, wisps) * 1.4f;
    } else {
        density = smoothstep(0.35f, 0.85f, noise) * (1 - smoothstep(0.35f, 1.0f, r)) * (0.6f + 0.6f * wisps);
    }
    density = clamp(density, 0.0f, 1.0f) * in.color.w;
    // The ground hides the sky below the horizon; extinction fades the nebula just above it (like the stars).
    if (in.horizon > 0) {
        float altitude = normalize(in.direction).y;
        if (altitude < -0.02f) discard_fragment();
        density *= smoothstep(-0.02f, 0.25f, altitude);
    }
    // Dark nebulae absorb: black with alpha. Others glow: colour with alpha (alpha blending).
    return type == 2 ? float4(0, 0, 0, density * 0.8f) : float4(in.color.rgb, density);
}

// ---------- Moons in the surface sky: lit discs at their true angular size and phase ----------

struct SkyMoon { float4 direction; float4 toStar; float4 color; };  // direction.w = angular radius; toStar.w = brightness
struct SkyMoonOut { float4 position [[position]]; float2 uv; float3 right; float3 up; float3 forward; float3 toStar; float4 color; float altitude; };

vertex SkyMoonOut skyMoonVertex(uint id [[vertex_id]], uint instance [[instance_id]], constant SkyMoon *moons [[buffer(0)]],
                                constant float4x4 &viewProjection [[buffer(1)]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    SkyMoon m = moons[instance];
    float2 c = corners[id];
    float3 forward = normalize(m.direction.xyz);
    float3 right = normalize(cross(abs(forward.y) > 0.99f ? float3(1,0,0) : float3(0,1,0), forward));
    float3 up = cross(forward, right);
    // A floor of ~0.15° keeps small moons visible as a disc.
    float r = tan(max(m.direction.w, 0.0026f));
    float3 p = forward + (right * c.x + up * c.y) * r;
    float4 clip = viewProjection * float4(p, 1);
    SkyMoonOut out;
    out.position = float4(clip.xy, clip.w * 0.99997f, clip.w);
    out.uv = c; out.right = right; out.up = up; out.forward = forward;
    out.toStar = normalize(m.toStar.xyz); out.color = float4(m.color.rgb, m.toStar.w); out.altitude = forward.y;
    return out;
}

fragment float4 skyMoonFragment(SkyMoonOut in [[stage_in]]) {
    float r2 = dot(in.uv, in.uv);
    if (r2 > 1 || in.altitude < -0.02f) discard_fragment();
    // Sphere normal of the visible hemisphere (facing the observer, i.e. -forward).
    float3 n = normalize(in.right * in.uv.x + in.up * in.uv.y - in.forward * sqrt(1 - r2));
    float lit = max(dot(n, in.toStar), 0.0f);
    float3 color = in.color.rgb * (lit * in.color.a + 0.004f);
    return float4(color, 1);
}
