Shader "K5Garage/Vehicle Finish"
{
    Properties
    {
        _Glass("Glass", Float) = 0
        _WriteDepth("Depth", Float) = 1
        _Dest("Destination", Float) = 0
        _Scale("Length", Float) = 5
        roughnessFactor("Roughness", Float) = 0.39
        clearcoatRoughnessFactor("Coat", Float) = 0.22
    }
    SubShader
    {
        Tags { "RenderPipeline"="UniversalPipeline" }
        Pass
        {
            Tags { "LightMode"="UniversalForwardOnly" }
            Cull Off
            Blend One [_Dest]
            ZWrite [_WriteDepth]
            HLSLPROGRAM
            #pragma target 3.5
            #pragma vertex Vertex
            #pragma fragment Fragment
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
            CBUFFER_START(UnityPerMaterial)
                float _Glass, _Scale, roughnessFactor, clearcoatRoughnessFactor;
            CBUFFER_END
            float _K5WeatherRain, _K5SnowCover, _K5FogDensity;
            float4 _K5FogColor;
            struct Varying { float4 clipPos:SV_POSITION; float3 world:TEXCOORD0; float3 normal:TEXCOORD1; };
            Varying Vertex(float3 position:POSITION, float3 normal:NORMAL)
            {
                Varying output;
                output.world = TransformObjectToWorld(position);
                output.clipPos = TransformWorldToHClip(output.world);
                output.normal = TransformObjectToWorldNormal(normal);
                return output;
            }
            float HashCell(float3 cellPosition)
            {
                cellPosition = frac(cellPosition * float3(.1031,.11369,.13787));
                cellPosition += dot(cellPosition, cellPosition.yzx + 19.19);
                return frac((cellPosition.x + cellPosition.y) * cellPosition.z);
            }
            half4 Fragment(Varying input, FRONT_FACE_TYPE front:FRONT_FACE_SEMANTIC):SV_Target
            {
                float3 pos = input.world / _Scale;
                float3 outward = normalize(input.normal);
                float3 normal = IS_FRONT_VFACE(front, outward, -outward);
                float3 view = GetWorldSpaceNormalizeViewDir(input.world);
                float footprint = length(fwidth(pos));
                float3 cells = floor(pos * 850);
                float grain = HashCell(cells) - .5;
                float detail = (1 - smoothstep(.0003,.0013,footprint)) * (1 - _Glass);
                float3 perturb = float3(grain, HashCell(cells+17)-.5, HashCell(cells+37)-.5) * detail * .035;
                float2 projected = abs(outward.x) > abs(outward.z) ? pos.zy : pos.xy;
                if (abs(outward.y) > .72) projected = pos.xz;
                float2 uv = projected * 82;
                uv += .41 * sin(uv.yx * float2(.47,.33) + sin(uv * .19));
                float pixelWidth = max(length(ddx(uv)), length(ddy(uv)));
                float column = HashCell(float3(floor(uv.x),1,2));
                uv.y += _Time.y * (column > .72 ? .35 + column : 0) * _Glass;
                float2 cell = floor(uv);
                float seed = HashCell(float3(cell,3));
                float2 jitter = float2(HashCell(float3(cell,7)),HashCell(float3(cell,13)));
                float2 offset = frac(uv) - .5 + .60 * (jitter - .5);
                float sizeNoise = HashCell(float3(cell,29));
                float radius = lerp(.065,.17,sizeNoise * sizeNoise);
                offset.y *= lerp(1,.67,_Glass * step(.72,column));
                float edge = clamp(pixelWidth * .55,.025,.14);
                float cluster = .46 + .14 * sin(uv.x * .37 + sin(uv.y * .29));
                float bead = (1-smoothstep(radius-edge,radius+edge,length(offset))) * smoothstep(cluster-.04,cluster+.04,seed) * _K5WeatherRain * (1-smoothstep(.28,.65,pixelWidth));
                perturb += float3(offset.x, offset.y, offset.x) * bead * 2;
                normal = normalize(normal + perturb);
                float snow = _K5SnowCover * smoothstep(.51,.94,outward.y) * smoothstep(.09,.20,pos.y);
                snow *= (1 - .82 * _Glass) * .92;
                float fresnel = pow(1-saturate(dot(normal,view)),5);
                SurfaceData surface = (SurfaceData)0;
                surface.albedo = lerp(lerp(half3(.78,.785,.795),half3(.10,.15,.18),_Glass),half3(.87,.91,.96),snow);
                surface.metallic = (.16 + grain * detail * .10) * (1-_Glass) * (1-snow);
                surface.smoothness = lerp(1-roughnessFactor,.22,snow);
                surface.clearCoatMask = .96 * (1-_Glass) * (1-snow);
                surface.clearCoatSmoothness = 1-clearcoatRoughnessFactor;
                surface.occlusion = 1;
                surface.alpha = lerp(1,saturate(.39 + .48*fresnel + .18*bead + .4*snow),_Glass);
                InputData lighting = (InputData)0;
                lighting.positionWS = input.world;
                lighting.normalWS = normal;
                lighting.viewDirectionWS = view;
                lighting.bakedGI = EvaluateAmbientProbe(normal);
                lighting.shadowCoord = TransformWorldToShadowCoord(input.world);
                lighting.shadowMask = 1;
                lighting.normalizedScreenSpaceUV = GetNormalizedScreenSpaceUV(input.clipPos);
                half4 color = UniversalFragmentPBR(lighting,surface,false,true,_Glass>0,_Glass<.5,true,_Glass>0,true);
                float glint = 1-smoothstep(.015,.115+edge,length(offset-float2(-.05,.065)));
                half3 beadLight = half3(.022,.033,.044) + .22 * lighting.bakedGI;
                color.rgb = color.rgb * (1-.14*bead) + beadLight*glint*bead;
                color.rgb = lerp(color.rgb,_K5FogColor.rgb * surface.alpha, .045 * _K5FogDensity);
                half transmission = IS_FRONT_VFACE(front, 1.0h, 1.0h - .65h * _Glass);
                return half4(color.rgb,surface.alpha) * transmission;
            }
            ENDHLSL
        }
        UsePass "Universal Render Pipeline/Lit/ShadowCaster"
        UsePass "Universal Render Pipeline/Lit/DepthOnly"
    }
}
