#include <metal_stdlib>
using namespace metal;

// Ground, table top and pedestal of the chess garden, as fills for GraphicsContext.Shading.shader.
// All are filled in the canvas' own space, without the camera roll, and undo the roll here.
//
//   camera = x, y, z, focal length in points
//   view   = canvas width, canvas height, GardenCamera.centre in points from the top, points per screen pixel
//   lens   = cos(roll), sin(roll), overscan, unused
//   tilt   = sin(pitch), cos(pitch)

namespace garden {

constant float gutter = 8.0;  // GardenAtlas.gutter

/// Canvas position to the level picture the camera math works in (GardenScene.unrolled).
static float2 unrolled(float2 position, float4 view, float4 lens) {
    float2 centre = view.xy * 0.5;
    float2 q = (position - centre) / lens.z;
    return centre + float2(lens.x * q.x + lens.y * q.y, lens.x * q.y - lens.y * q.x);
}

/// Where the ray through a point of the level picture meets the plane at `height`:
/// x, z and the depth in front of the camera (GardenScene.surfacePoint).
static float3 surface(float2 p, float4 camera, float4 view, float2 tilt, float height) {
    float up = (view.z - p.y) / camera.w;
    float d = (camera.y - height) / max(tilt.x - up * tilt.y, 0.0008);
    return float3(camera.x + (p.x - view.x * 0.5) * d / camera.w, camera.z + (tilt.y + up * tilt.x) * d, d);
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
                                   float4 camera, float4 view, float4 lens, float2 tilt,
                                   float4 pathTile, float4 lawnTile, float2 atlasSize) {
    float2 p = garden::unrolled(position, view, lens);
    float3 at = garden::surface(p, camera, view, tilt, 0.0);
    float x = at.x;
    float z = at.y;
    float d = at.z;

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
                                      float4 camera, float4 view, float4 lens, float2 tilt,
                                      float4 table) {
    constexpr sampler blended(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 p = garden::unrolled(position, view, lens);
    float3 at = garden::surface(p, camera, view, tilt, table.y);
    float x = at.x;
    float z = at.y;
    float deep = at.z * at.z / (camera.w * (camera.y - table.y)) * view.w;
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

namespace garden {

// The pedestal in its own space: x right, y up, z towards the player, origin on the ground under the
// middle of the table. A turned column of 16 rings (radius, height)...
constant int ringCount = 17;
constant float2 rings[ringCount] = {
    float2(1.86, 0.00), float2(1.86, 0.13), float2(1.82, 0.16), float2(1.52, 0.16), float2(1.52, 0.27),
    float2(1.48, 0.30), float2(1.06, 0.30), float2(1.11, 0.34), float2(1.11, 0.38), float2(1.04, 0.42),
    float2(0.82, 0.44), float2(0.72, 0.50), float2(0.68, 0.60), float2(0.68, 0.70), float2(0.74, 0.78),
    float2(0.88, 0.83), float2(0.94, 0.86)
};
// ...under two square steps in line with the board: half width, bottom, top.
constant int blockCount = 2;
constant float3 blocks[blockCount] = { float3(1.26, 0.86, 0.97), float3(1.58, 0.97, 1.105) };

/// Nearest hit so far. `block` is 0 on the column.
struct Hit {
    float t;
    float3 normal;
    float3 block;
};

/// One ring of the column: a flat annulus or a piece of a cone.
static void meetRing(float3 origin, float3 ray, float2 low, float2 high, thread Hit &hit) {
    float rise = high.y - low.y;
    if (rise < 0.0001) {
        float t = (low.y - origin.y) / ray.y;
        float2 q = origin.xz + ray.xz * t;
        float radius = length(q);
        if (t > 0.0 && t < hit.t && radius <= max(low.x, high.x) && radius >= min(low.x, high.x)) {
            hit.t = t;
            hit.normal = float3(0.0, 1.0, 0.0);
            hit.block = float3(0.0);
        }
        return;
    }
    float slope = (high.x - low.x) / rise;
    float start = low.x + slope * (origin.y - low.y);
    float a = dot(ray.xz, ray.xz) - slope * slope * ray.y * ray.y;
    float b = dot(origin.xz, ray.xz) - slope * start * ray.y;
    float c = dot(origin.xz, origin.xz) - start * start;
    float inside = b * b - a * c;
    if (inside < 0.0 || fabs(a) < 0.000001) { return; }
    float root = sqrt(inside);
    for (int i = 0; i < 2; i++) {
        float t = (-b + (i == 0 ? -root : root)) / a;
        float3 at = origin + ray * t;
        if (t > 0.0 && t < hit.t && at.y >= low.y && at.y <= high.y) {
            float2 outward = normalize(at.xz);
            float2 profile = normalize(float2(1.0, -slope));
            hit.t = t;
            hit.normal = float3(outward.x * profile.x, profile.y, outward.y * profile.x);
            hit.block = float3(0.0);
        }
    }
}

static void meetBlock(float3 origin, float3 ray, float3 block, thread Hit &hit) {
    float3 low = float3(-block.x, block.y, -block.x);
    float3 high = float3(block.x, block.z, block.x);
    float3 one = (low - origin) / ray;
    float3 two = (high - origin) / ray;
    float3 enter = min(one, two);
    float3 leave = max(one, two);
    float t = max(max(enter.x, enter.y), enter.z);
    if (t <= 0.0 || t >= hit.t || t > min(min(leave.x, leave.y), leave.z)) { return; }
    hit.t = t;
    hit.block = block;
    if (t == enter.x) {
        hit.normal = float3(-sign(ray.x), 0.0, 0.0);
    } else if (t == enter.y) {
        hit.normal = float3(0.0, -sign(ray.y), 0.0);
    } else {
        hit.normal = float3(0.0, 0.0, -sign(ray.z));
    }
}

/// 1 on a drawn line `width` wide, 0 beside it.
static float line(float distance, float width) {
    return 1.0 - smoothstep(0.0, width, distance);
}

static float3 stone(texture2d<half> image, float2 uv) {
    constexpr sampler tiled(coord::normalized, address::mirrored_repeat, filter::linear);
    return float3(image.sample(tiled, uv, level(0.0)).rgb);
}

/// Painted marble: soft light from the front left, the table's shade, thin ink lines on the edges.
static float3 marble(texture2d<half> image, float3 at, float3 n, float3 block) {
    float3 ink = float3(0.36, 0.31, 0.22);
    if (block.x > 0.0) {
        float3 colour = stone(image, float2((at.x + at.z) * 0.42, at.y * 0.9 + block.x));
        bool under = n.y < -0.5;
        colour *= under ? 0.62 : 0.90 + 0.06 * n.z - 0.05 * n.x - 0.10 * smoothstep(block.z - 0.05, block.z, at.y);
        float corner = block.x - (fabs(n.x) > 0.5 ? fabs(at.z) : fabs(at.x));
        float drawn = max(line(at.y - block.y, 0.012), fabs(n.y) <= 0.5 ? line(corner, 0.014) : 0.0);
        return mix(colour, ink, drawn * 0.55);
    }
    float radius = length(at.xz);
    float around = atan2(at.x, at.z);
    bool side = fabs(n.y) <= 0.75;
    float2 uv = fabs(n.y) > 0.7 ? at.xz * 0.42 : float2(around * 0.55, at.y * 0.8 + radius * 0.2);
    float3 colour = stone(image, uv);
    float light = 0.80 + 0.20 * dot(n, normalize(float3(-0.55, 0.75, 0.45)));
    float slab = 1.0 - smoothstep(1.35, 2.25, max(fabs(at.x - 0.08), fabs(at.z - 0.05)));
    light *= 1.0 - 0.36 * slab * (1.0 - smoothstep(0.0, 0.95, 1.1 - at.y));
    if (side && at.y >= 0.47 && at.y <= 0.80) {
        light *= 1.0 - 0.13 * smoothstep(0.25, 0.95, fabs(sin(around * 12.0)));  // fluting
    }
    colour *= light;
    if (radius <= 1.14 && fabs(n.y) <= 0.8) {
        float gilt = 1.0 - smoothstep(0.008, 0.016, fabs(at.y - 0.36));
        colour = mix(colour, float3(0.82, 0.64, 0.31) * light * 1.05, gilt * 0.85);
    }
    float drawn = radius >= 1.78 ? line(fabs(at.y - 0.012), 0.012) : 0.0;
    if (fabs(at.y - 0.16) <= 0.03) { drawn = max(drawn, line(fabs(radius - 1.52), 0.02)); }
    if (fabs(at.y - 0.30) <= 0.03) { drawn = max(drawn, line(fabs(radius - 1.06), 0.02)); }
    return mix(colour, ink, drawn * 0.55);
}

}  // namespace garden

/// The stone column under the table. `middle` = z of the table's middle.
[[ stitchable ]] half4 gardenPedestal(float2 position, texture2d<half> image,
                                      float4 camera, float4 view, float4 lens, float2 tilt, float middle) {
    float3 origin = float3(camera.x, camera.y, middle - camera.z);
    float3 colour = float3(0.0);
    float covered = 0.0;
    // Four rays per pixel for smooth edges.
    for (int i = 0; i < 4; i++) {
        float2 offset = float2(i < 2 ? -0.25 : 0.25, (i % 2) == 0 ? -0.25 : 0.25) * view.w * lens.z;
        float2 p = garden::unrolled(position + offset, view, lens);
        float up = (view.z - p.y) / camera.w;
        float3 ray = float3((p.x - view.x * 0.5) / camera.w, up * tilt.y - tilt.x, -(tilt.y + up * tilt.x));
        garden::Hit hit;
        hit.t = 1000.0;
        hit.normal = float3(0.0);
        hit.block = float3(0.0);
        for (int k = 0; k + 1 < garden::ringCount; k++) {
            garden::meetRing(origin, ray, garden::rings[k], garden::rings[k + 1], hit);
        }
        for (int k = 0; k < garden::blockCount; k++) {
            garden::meetBlock(origin, ray, garden::blocks[k], hit);
        }
        if (hit.t < 1000.0) {
            colour += garden::marble(image, origin + ray * hit.t, hit.normal, hit.block);
            covered += 1.0;
        }
    }
    return half4(half3(colour * 0.25), half(covered * 0.25));
}
