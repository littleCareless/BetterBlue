Shader "K5Garage/Vehicle Weather Particle"
{
    Properties
    {
        _BaseColor("Base Color", Color) = (1, 1, 1, 0.5)
        _Softness("Edge Softness", Range(0.05, 0.5)) = 0.38
    }

    SubShader
    {
        Tags { "RenderPipeline"="UniversalPipeline" "Queue"="Transparent" "RenderType"="Transparent" "IgnoreProjector"="True" }
        Blend SrcAlpha OneMinusSrcAlpha
        Cull Off
        ZWrite Off

        Pass
        {
            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            CBUFFER_START(UnityPerMaterial)
                half4 _BaseColor;
                half _Softness;
            CBUFFER_END

            struct Input
            {
                float4 positionOS : POSITION;
                half4 color : COLOR;
                float2 uv : TEXCOORD0;
            };

            struct Varying
            {
                float4 positionCS : SV_POSITION;
                half4 color : COLOR;
                float2 uv : TEXCOORD0;
            };

            Varying Vertex(Input input)
            {
                Varying output;
                output.positionCS = TransformObjectToHClip(input.positionOS.xyz);
                output.color = input.color;
                output.uv = input.uv;
                return output;
            }

            half4 Fragment(Varying input) : SV_Target
            {
                float dist = length(input.uv - 0.5) * 2.0;
                half radial = saturate(1.0 - smoothstep(1.0 - _Softness * 2.0, 1.0, dist));
                half4 col = input.color * _BaseColor;
                col.a *= radial;
                return col;
            }
            ENDHLSL
        }
    }
}
