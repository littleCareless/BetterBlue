Shader "K5Garage/Vehicle Highlands"
{
    Properties { _Scale("Length", Float) = 5 }
    SubShader
    {
        Tags { "RenderPipeline"="UniversalPipeline" }
        Pass
        {
            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            CBUFFER_START(UnityPerMaterial)
                float _Scale;
            CBUFFER_END
            float _K5Studio;
            float _K5Day, _K5FogDensity, _K5SnowCover, _K5CloudCover;
            float3 _K5KeyDirection;
            float4 _K5FogColor;
            struct Varying { float4 clipPos:SV_POSITION; float3 world:TEXCOORD0; float3 normal:TEXCOORD1; };
            Varying Vertex(float3 position:POSITION, float3 normal:NORMAL)
            {
                Varying output;
                output.clipPos = TransformObjectToHClip(position);
                output.world = TransformObjectToWorld(position);
                output.normal = TransformObjectToWorldNormal(normal);
                return output;
            }
            half4 Fragment(Varying input):SV_Target
            {
                clip(.5 - _K5Studio);
                float3 normal = normalize(input.normal);
                float distance = length(input.world - _WorldSpaceCameraPos) / _Scale;
                float height = max(0,input.world.y / _Scale);
                float3 horizon = lerp(float3(.092,.084,.086),float3(.54,.59,.64),_K5Day);
                horizon = lerp(horizon,_K5FogColor.rgb,_K5FogDensity);
                float3 rock = lerp(float3(.021,.027,.046),float3(.17,.23,.30),_K5Day);
                rock *= .70 + .52 * saturate(dot(normal,_K5KeyDirection));
                rock = lerp(rock,horizon*1.1,_K5SnowCover * smoothstep(.74,.97,normal.y));
                float air = exp2(-distance * (.018 + .011*_K5CloudCover + .085*_K5FogDensity*exp2(-height*.6)));
                return half4(lerp(horizon,rock,air*smoothstep(0,.64,height)),1);
            }
            ENDHLSL
        }
    }
}
