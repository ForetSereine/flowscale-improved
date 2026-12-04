// FrameGen pass: per-pixel vector selection + bidirectional warp + blend.
//
// The flow grid stores, for each cell, where the content of the CURRENT frame
// came from. A pixel of the generated frame at time t is generally not covered
// by the cell it sits in (moving objects are elsewhere at time t), so reading
// one bilinear vector there misplaces edges. Instead, for each output pixel:
//   1. candidates = zero + the vectors of the 3x3 neighbouring cells;
//   2. keep the one whose two warps agree best (prev at uv + F*t versus cur at
//      uv - F*(1-t)), measured on a small luma cross (5 taps, ±2 px);
//   3. blend prev/cur by time; where they still disagree (occlusion), show the
//      temporally nearest *warped* frame — never the un-warped current frame,
//      which would make the object jump back to its final position (judder).
// t may exceed 1 (predictive mode): the current frame is then extrapolated.
Texture2D<float4> texPrev : register(t0);
Texture2D<float4> texCur  : register(t1);
Texture2D<float>  prevY   : register(t2);
Texture2D<float>  curY    : register(t3);
Texture2D<float2> flowTex : register(t4);
SamplerState samPoint     : register(s0);
SamplerState samLinear    : register(s1);
RWTexture2D<float4> dst   : register(u0);

cbuffer FgParams : register(b0)
{
    uint2 srcSize;      // frame size in px
    uint2 dstSize;      // output size in px (== srcSize for this pass)
    float tParam;       // sub-frame position 0..1(+)
    float tau;          // occlusion luma tolerance
    float kOcc;         // occlusion falloff
    float flowClamp;    // max |flow| in px
    int   searchR;      // unused here
    int   refineR;      // unused here
    int   gridStep;     // flow grid step in source px
    float sharpen;      // reserved
}

static const float2 kTaps[5] = { float2(0, 0), float2(2, 0), float2(-2, 0), float2(0, 2), float2(0, -2) };

float WarpCost(float2 px, float2 F, float t, float2 tex)
{
    float c = 0;
    [unroll] for (int i = 0; i < 5; ++i)
    {
        const float a = prevY.SampleLevel(samLinear, (px + kTaps[i] + F * t) * tex, 0);
        const float b = curY.SampleLevel(samLinear, (px + kTaps[i] - F * (1.0 - t)) * tex, 0);
        c += abs(a - b);
    }
    return c + 0.000125 * (abs(F.x) + abs(F.y));   // tie-break towards short vectors
}

[numthreads(8, 8, 1)]
void main(uint3 dt : SV_DispatchThreadID)
{
    if (dt.x >= dstSize.x || dt.y >= dstSize.y) return;

    const float2 px  = float2(dt.x, dt.y) + 0.5;
    const float2 tex = 1.0 / float2(srcSize);
    const float  t   = clamp(tParam, 0.0, 2.0);

    uint gw, gh;
    flowTex.GetDimensions(gw, gh);
    const int2 gmax = int2(gw, gh) - 1;
    const int2 cell = int2(floor(px / float(max(gridStep, 1))));

    float2 bestF = float2(0, 0);
    float  best  = WarpCost(px, bestF, t, tex);
    [loop]
    for (int n = 0; n < 9; ++n)
    {
        const int2 c = clamp(cell + int2(n % 3 - 1, n / 3 - 1), int2(0, 0), gmax);
        const float2 F = clamp(flowTex.Load(int3(c, 0)), -flowClamp, flowClamp);
        const float cost = WarpCost(px, F, t, tex);
        if (cost < best) { best = cost; bestF = F; }
    }

    const float2 uvPrev = (px + bestF * t) * tex;
    const float2 uvCur  = (px - bestF * (1.0 - t)) * tex;
    const float3 cPrev = texPrev.SampleLevel(samLinear, uvPrev, 0).rgb;
    const float3 cCur  = texCur.SampleLevel(samLinear, uvCur, 0).rgb;
    const float  yPrev = prevY.SampleLevel(samLinear, uvPrev, 0);
    const float  yCur  = curY.SampleLevel(samLinear, uvCur, 0);

    // Agreement of the two warps (1 = same content, 0 = occlusion / bad vector).
    const float agree = exp(-abs(yPrev - yCur) / max(tau, 1e-4) * (kOcc * 0.5));
    const float3 mixC  = lerp(cPrev, cCur, saturate(t));
    const float3 nearC = (t < 0.5) ? cPrev : cCur;
    const float3 outC  = lerp(nearC, mixC, agree);

    dst[dt.xy] = float4(saturate(outC), 1.0);
}
