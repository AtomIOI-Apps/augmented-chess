#include <metal_stdlib>
using namespace metal;

// Ground and table top of the chess garden, as fills for GraphicsContext.Shading.shader.
// Both are filled in the canvas' own space, without the camera roll, and undo the roll here.
//
//   camera = x, y, z, focal length in points
//   view   = canvas width, canvas height, horizon in points from the top, points per screen pixel
//   lens   = cos(roll), sin(roll), overscan, unused

namespace garden {

constant float gutter = 8.0;  // GardenAtlas.gutter

/// Canvas position to the level picture the camera math works in (GardenScene.unrolled).
static float2 unrolled(float2 position, float4 view, float4 lens) {
    float2 centre = view.xy * 0.5;
    float2 q = (position - centre) / lens.z;
    return centre + float2(lens.x * q.x + lens.y * q.y, lens.x * q.y - lens.y * q.x);
}

/// One bilinear read of a stored level (GardenAtlas.coordinate).
static float3 texel(texture2d<half> atlas, float4 tile, float2 atlasSize, float2 uv, int stage) {
    constexpr sampler blended(coord::normalized, address::clamp_to_edge, filter::linear);
    float shrink = 1.0 / float(1 << (2 * stage));
    float above = tile.w * (1.0 - shrink) * 4.0 / 3.0 + 2.0 * gutter * float(stage);
    float2 inside = (uv - floor(uv)) * tile.zw * shrink;
    float2 at = float2(tile.x, tile.y + above) + inside;
    return float3(atlas.sample(blended, at / atlasSize, level(0.0)).rgb);
}

/// Blends the two stored levels that fit the size of a screen pixel (GardenAtlas.level).
static float3 filtered(texture2d<half> atlas, float4 tile, float2 atlasSize, float2 uv, float texelsPerPixel) {
    float wanted = clamp(0.5 * log2(max(texelsPerPixel, 1.0)), 0.0, 2.0);
    int lower = int(wanted);
    float between = wanted - float(lower);
    float3 colour = texel(atlas, tile, atlasSize, uv, lower);
    if (between > 0.01) {
        colour = mix(colour, texel(atlas, tile, atlasSize, uv, min(lower + 1, 2)), between);
    }
    return colour;
}

static float brightness(float3 colour) {
    return dot(colour, float3(0.3333));
}

}  // namespace garden

[[ stitchable ]] half4 gardenFloor(float2 position, texture2d<half> atlas,
                                   float4 camera, float4 view, float4 lens,
                                   float4 pathTile, float4 lawnTile, float2 atlasSize) {
    float2 p = garden::unrolled(position, view, lens);
    float below = max(p.y - view.z, 0.4);
    float d = camera.w * camera.y / below;
    float x = camera.x + (p.x - view.x * 0.5) * d / camera.w;
    float z = camera.z + d;

    // Ground covered by one screen pixel, across and in depth.
    float across = d / camera.w * view.w;
    float deep = d * d / (camera.w * camera.y) * view.w;

    float side = fabs(x);
    float softness = 0.02 + d * 0.002;
    // Outside this band there is only stone or only grass.
    bool stone = side < 2.05 + softness;
    bool grass = side > 1.40 - softness;

    // Far rows: four reads along the depth of the pixel instead of one.
    int reads = deep * 200.0 > 1.5 ? 4 : 1;
    float mainSize = max(across, deep / float(reads));
    float softSize = max(across, deep * 0.5);

    float3 path = float3(0.0);
    float3 lawn = float3(0.0);
    for (int i = 0; i < reads; i++) {
        float zi = z + ((float(i) + 0.5) / float(reads) - 0.5) * deep;
        if (stone) {
            float2 uv = float2((x + 1.63) / 3.26, -zi / 6.4);
            path += garden::filtered(atlas, pathTile, atlasSize, uv, mainSize * pathTile.w / 6.4);
        }
        if (grass) {
            float2 uv = float2(x, -zi) / 3.2;
            lawn += garden::filtered(atlas, lawnTile, atlasSize, uv, mainSize * lawnTile.z / 3.2);
        }
    }
    path /= float(reads);
    lawn /= float(reads);

    // 0 on the path, 1 on the lawn; grass grows over the edge of the stone unevenly.
    float cover = 0.0;
    if (grass) {
        float2 ground = float2(x, -z);
        float grain = softSize * lawnTile.z;
        // A second, larger copy and broad light patches hide the repeat.
        float3 wide = garden::filtered(atlas, lawnTile, atlasSize, ground / 3.2 * 0.23 + 0.37, grain * 0.23 / 3.2);
        lawn = mix(lawn, wide, 0.18);
        float3 patches = garden::filtered(atlas, lawnTile, atlasSize, ground * 0.045, grain * 0.045);
        lawn *= 0.80 + 0.62 * garden::brightness(patches);
        cover = 1.0;
        if (stone) {
            float fine = garden::brightness(garden::filtered(atlas, lawnTile, atlasSize, ground * 0.55, grain * 0.55));
            float tufts = garden::brightness(garden::filtered(atlas, lawnTile, atlasSize, ground / 1.7, grain / 1.7));
            float edge = side - 1.60 + (fine - 0.44) * 0.35 - (tufts - 0.44) * 0.45;
            cover = smoothstep(-softness, softness, edge);
            lawn *= 1.0 - 0.30 * (1.0 - smoothstep(0.0, 0.22, edge)) * cover;
        }
    }
    path *= 1.0 - 0.28 * smoothstep(-0.32, 0.0, side - 1.6);

    float3 colour = mix(path, lawn, cover);
    float haze = clamp((d - 1.0) / 30.0, 0.0, 1.0);
    colour = mix(colour, float3(0.925, 0.885, 0.755), haze * 0.72);
    return half4(half3(colour), half(1.0));
}

/// `table` = half width, height above the ground, z of the front edge, z of the back edge.
[[ stitchable ]] half4 gardenTableTop(float2 position, texture2d<half> image,
                                      float4 camera, float4 view, float4 lens, float4 table) {
    constexpr sampler blended(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 p = garden::unrolled(position, view, lens);
    float drop = camera.y - table.y;
    float d = camera.w * drop / max(p.y - view.z, 0.4);
    float x = camera.x + (p.x - view.x * 0.5) * d / camera.w;
    float z = camera.z + d;
    float deep = d * d / (camera.w * drop) * view.w;
    float u = (x + table.x) / (2.0 * table.x);

    // Averaged over the depth of the pixel so the far squares do not shimmer.
    float3 colour = float3(0.0);
    for (int i = 0; i < 4; i++) {
        float zi = z + ((float(i) + 0.5) / 4.0 - 0.5) * deep;
        float v = (table.w - zi) / (table.w - table.z);
        colour += float3(image.sample(blended, float2(u, v), level(0.0)).rgb);
    }
    return half4(half3(colour * 0.25), half(1.0));
}
