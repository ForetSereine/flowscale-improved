// FrameGen pass: flow refinement on the 1/2 luma pyramid.
//
// Candidates (all cell-centred, 6x6 half-res block = 12 source px):
//   * the zero vector,
//   * this cell's coarse vector, refined by ±refineR level px,
//   * the 8 NEIGHBOURING coarse vectors, refined by ±1 px.
// Testing the neighbours' vectors is what lets small or thin moving objects
// survive: their block at the coarse level is often dominated by background,
// but a neighbour usually carries the right motion.
// The winner gets a parabola fit for sub-pixel precision (identical formula to
// fs::flow::ParabolaSubPixel in the tested CPU reference).
//   t0 prev luma (1/2), t1 cur luma (1/2), t2 coarse flow, u0 R16G16 flow
Texture2D<float>  texPrev : register(t0);
Texture2D<float>  texCur  : register(t1);
Texture2D<float2> texFlowA: register(t2);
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

static const float kTieBias = 0.0001;   // per level px, on the per-pixel mean SAD

float Sad6(float blk[36], int2 center, int2 d, int2 lim)
{
    float sad = 0;
    [unroll] for (int y = 0; y < 6; ++y)
        [unroll] for (int x = 0; x < 6; ++x)
        {
            const int2 p = clamp(center + d + int2(x - 3, y - 3), int2(0, 0), lim);
            sad += abs(texPrev.Load(int3(p, 0)) - blk[y * 6 + x]);
        }
    return sad * (1.0 / 36.0);
}

[numthreads(8, 8, 1)]
void main(uint3 dt : SV_DispatchThreadID)
{
    if (dt.x >= dstSize.x || dt.y >= dstSize.y) return;

    const int2 lim    = max(int2(srcSize) / 2 - 1, int2(0, 0));
    const int2 center = int2(dt.xy) * (gridStep / 2) + gridStep / 4;   // cell centre, half res
    const int2 gmax   = int2(dstSize) - 1;

    float blk[36];
    [unroll] for (int j = 0; j < 6; ++j)
        [unroll] for (int i = 0; i < 6; ++i)
            blk[j * 6 + i] = texCur.Load(int3(clamp(center + int2(i - 3, j - 3), int2(0, 0), lim), 0));

    float best  = Sad6(blk, center, int2(0, 0), lim);   // zero vector, no bias
    float bestS = best;
    int2  bestD = int2(0, 0);

    [loop]
    for (int n = 0; n < 9; ++n)
    {
        const int2 cell  = clamp(int2(dt.xy) + int2(n % 3 - 1, n / 3 - 1), int2(0, 0), gmax);
        const float2 pr  = texFlowA.Load(int3(cell, 0)) * 0.5;          // source px -> half-res px
        const int2 seed  = int2(round(pr.x), round(pr.y));
        const int  r     = (n == 4) ? refineR : 1;                      // n == 4: this cell
        [loop]
        for (int dy = -r; dy <= r; ++dy)
            [loop]
            for (int dx = -r; dx <= r; ++dx)
            {
                const int2 d = seed + int2(dx, dy);
                const float s = Sad6(blk, center, d, lim);
                const float cost = s + kTieBias * float(abs(d.x) + abs(d.y));
                if (cost < best) { best = cost; bestS = s; bestD = d; }
            }
    }

    // Sub-pixel parabola through the SAD neighbourhood of the winner.
    const float s0 = bestS;
    float subX = 0, subY = 0;
    {
        const float s1 = Sad6(blk, center, bestD + int2(-1, 0), lim);
        const float s2 = Sad6(blk, center, bestD + int2( 1, 0), lim);
        const float den = s1 - 2 * s0 + s2;
        if (den > 1e-6) subX = clamp(0.5 * (s1 - s2) / den, -0.5, 0.5);
    }
    {
        const float t1 = Sad6(blk, center, bestD + int2(0, -1), lim);
        const float t2 = Sad6(blk, center, bestD + int2(0,  1), lim);
        const float den = t1 - 2 * s0 + t2;
        if (den > 1e-6) subY = clamp(0.5 * (t1 - t2) / den, -0.5, 0.5);
    }

    dstF[dt.xy] = (float2(bestD) + float2(subX, subY)) * 2.0;   // back to source px
}
