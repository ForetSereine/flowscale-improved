// FrameGen pass: coarse optical flow — block matching on the 1/4 luma pyramid.
//
// One thread per flow-grid cell (gridStep source px). The block is CENTRED on
// the cell (the warp pass samples cells at their centres) and is 4x4 quarter-res
// px = 16 source px, which is far less ambiguous on textured content than 3x3.
// Full search inside ±searchR level px, with a tiny bias towards short vectors
// that only breaks ties (flat areas stay still instead of picking noise).
// Output flow is in SOURCE pixels and points cur -> prev.
//   t0 prev luma (1/4), t1 cur luma (1/4), u0 R16G16 flow, b0 FgParams
Texture2D<float>  texPrev : register(t0);
Texture2D<float>  texCur  : register(t1);
RWTexture2D<float2> dstF  : register(u0);

cbuffer FgParams : register(b0)
{
    uint2 srcSize;
    uint2 dstSize;      // flow grid size
    float tParam;
    float tau;
    float kOcc;
    float flowClamp;
    int   searchR;
    int   refineR;
    int   gridStep;
    float sharpen;
}

static const float kTieBias = 0.0002;   // per level px, on the per-pixel mean SAD

[numthreads(8, 8, 1)]
void main(uint3 dt : SV_DispatchThreadID)
{
    if (dt.x >= dstSize.x || dt.y >= dstSize.y) return;

    const int2 lim    = max(int2(srcSize) / 4 - 1, int2(0, 0));
    const int2 center = int2(dt.xy) * (gridStep / 4) + gridStep / 8;   // cell centre, quarter res

    // Cache the current block once.
    float blk[16];
    [unroll] for (int j = 0; j < 4; ++j)
        [unroll] for (int i = 0; i < 4; ++i)
            blk[j * 4 + i] = texCur.Load(int3(clamp(center + int2(i - 2, j - 2), int2(0, 0), lim), 0));

    float best = 1e9;
    int2 bestD = int2(0, 0);
    [loop]
    for (int dy = -searchR; dy <= searchR; ++dy)
        [loop]
        for (int dx = -searchR; dx <= searchR; ++dx)
        {
            float sad = 0;
            [unroll] for (int y = 0; y < 4; ++y)
                [unroll] for (int x = 0; x < 4; ++x)
                {
                    const int2 p = clamp(center + int2(x - 2 + dx, y - 2 + dy), int2(0, 0), lim);
                    sad += abs(texPrev.Load(int3(p, 0)) - blk[y * 4 + x]);
                }
            const float cost = sad * (1.0 / 16.0) + kTieBias * float(abs(dx) + abs(dy));
            if (cost < best) { best = cost; bestD = int2(dx, dy); }
        }

    // Flow cur->prev in source px: quarter-res offsets scale by 4.
    dstF[dt.xy] = float2(bestD) * 4.0;
}
