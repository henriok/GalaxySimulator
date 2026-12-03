import Foundation

// Runtime compilation keeps local development independent of the optional Metal toolchain.
enum ShaderSource {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Star { float4 high; float4 low; uint4 info; };
    struct Uniforms { float4x4 matrix; float4 originHigh; float4 originLow; float4 viewport; float4 filters; uint4 options; };
    struct VertexOut { float4 position [[position]]; float2 uv; float3 color; float alpha; };
    vertex VertexOut starVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                constant Star *stars [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Star star = stars[instanceID];
        uint flags = star.info.y;
        bool visible = star.low.w <= u.filters.x && star.high.w <= u.filters.y
            && (!u.options.x || (flags & 1))
            && (!u.options.y || (u.options.y == 1 ? (flags & 2) : (flags & 4)));
        float3 relative = (star.high.xyz - u.originHigh.xyz) + (star.low.xyz - u.originLow.xyz);
        float4 clip = u.matrix * float4(relative, 1);
        const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
        float2 corner = corners[vertexID];
        VertexOut out;
        if (!visible || clip.w <= 0 || clip.z < 0) {
            out.position = float4(2,2,2,1); out.uv = corner; out.color = 0; out.alpha = 0; return out;
        }
        float brightness = u.options.z ? clamp((8 - star.high.w) / 12, 0.08f, 1.0f) : 1.0f;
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
    """
}
