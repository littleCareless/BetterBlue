float _K5Studio;

// Both sides of the horizon sample the same seamless cyclorama.
half3 StudioWall(float3 direction)
{
    float3 d = normalize(direction);
    float elevation = d.y + .025;
    float side = dot(d.xz, float2(.79,.613));
    float glow = exp2(-11.0 * elevation * elevation - 2.8 * side * side);
    half3 base = lerp(half3(.007,.010,.018), half3(.24,.29,.35), _K5Day);
    half3 wash = lerp(half3(.07,.105,.16), half3(.52,.55,.59), _K5Day);
    return base + glow * wash;
}
