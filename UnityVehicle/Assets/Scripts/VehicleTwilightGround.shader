Shader "K5Garage/Vehicle Twilight Ground"
{
    Properties
    {
        _VehicleScale("Vehicle scale", Float) = 4
        _ContactX("Tire X", Vector) = (99,99,99,99)
        _ContactZ("Tire Z", Vector) = (99,99,99,99)
    }

    SubShader
    {
        Tags { "RenderPipeline"="UniversalPipeline" "RenderType"="Opaque" }
        Pass
        {
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #pragma multi_compile _ _ADDITIONAL_LIGHTS
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            CBUFFER_START(UnityPerMaterial)
                float _VehicleScale;
                float4 _ContactX, _ContactZ;
            CBUFFER_END

            float _K5Day;
            TEXTURE2D(_K5VehicleReflection);
            SAMPLER(sampler_K5VehicleReflection);
            float4x4 _K5MirrorVP;
            float4 _K5BeamLeft, _K5BeamRight, _K5LampFront;
            float _K5Wetness;
            float _K5SnowCover;
            float _K5FogDensity;
            float4 _K5FogColor;
            #include "VehicleStudio.hlsl"

            struct Input { float4 positionOS : POSITION; };
            struct Varying
            {
                float4 positionCS : SV_POSITION;
                float3 positionWS : TEXCOORD0;
                float4 screenPosition : TEXCOORD1;
            };

            float Hash21(float2 p)
            {
                p = frac(p * float2(123.34, 456.21));
                p += dot(p, p + 45.32);
                return frac(p.x * p.y);
            }

            float ValueNoise(float2 p)
            {
                float2 i = floor(p);
                float2 f = frac(p);
                f = f * f * (3.0 - 2.0 * f);
                float a = Hash21(i);
                float b = Hash21(i + float2(1.0, 0.0));
                float c = Hash21(i + float2(0.0, 1.0));
                float d = Hash21(i + float2(1.0, 1.0));
                return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
            }

            float Fbm3(float2 p)
            {
                float sum = 0.0;
                float amp = 0.54;
                sum += amp * ValueNoise(p); p = p * 2.07 + float2(17.1, 9.2); amp *= 0.5;
                sum += amp * ValueNoise(p); p = p * 2.03 + float2(5.4, 23.8); amp *= 0.5;
                sum += amp * ValueNoise(p);
                return sum;
            }

            // 1 while a feature of this frequency is resolved by the screen, 0 once it would alias.
            float DetailFade(float2 uv)
            {
                return 1.0 - smoothstep(0.35, 1.1, length(fwidth(uv)));
            }

            Varying Vertex(Input input)
            {
                Varying output;
                VertexPositionInputs positions = GetVertexPositionInputs(input.positionOS.xyz);
                output.positionCS = positions.positionCS;
                output.positionWS = positions.positionWS;
                output.screenPosition = ComputeScreenPos(positions.positionCS);
                return output;
            }

            float BeamFootprint(float2 groundPoint, float4 emitter, float wetness)
            {
                float2 gap = groundPoint - emitter.xy;
                float reach = dot(gap, emitter.zw);
                float lateral = dot(gap, float2(-emitter.w,emitter.z));
                float width = .068 + max(reach,0) * lerp(.32,.20,_K5LampFront.w);
                float falloff = 1 - smoothstep(.25,lerp(1.05,1.85,_K5LampFront.w),reach);
                float pool = exp2(-2.6*lateral*lateral/(width*width)) * smoothstep(.052,.24,reach);
                float streak = exp2(-560*lateral*lateral) * smoothstep(.04,.14,reach);
                return (pool + .55 * wetness * streak) * falloff;
            }

            half4 Fragment(Varying input) : SV_Target
            {
                float scale = max(_VehicleScale, 0.01);
                float distanceInCarLengths = length(input.positionWS.xz) / scale;
                float veil = smoothstep(0.8, 13.0, distanceInCarLengths);
                float nearFade = 1.0 - veil;
                float2 p = input.positionWS.xz / scale;
                float wet = saturate(_K5Wetness);

                // Derivative-based fades are computed up front, outside any branch.
                float fadeFine = DetailFade(p * 320.0);
                float fadeStone = DetailFade(p * 46.0);
                float fadeRelief = DetailFade(p * 9.0);
                float fadeRipple = DetailFade(p * 8.0);
                float fadeSparkle = DetailFade(p * 120.0);

                half3 ground = lerp(half3(0.026, 0.033, 0.043), half3(0.106, 0.097, 0.091), veil);
                ground = lerp(ground, lerp(half3(0.28, 0.31, 0.35), half3(0.54, 0.59, 0.64), veil), _K5Day);

                // Compacted gravel and asphalt: broad tonal patches, aggregate speckle and fine grain.
                float macro = Fbm3(p * 0.55 + 3.7);
                float patch = Fbm3(p * 2.3 + 9.1);
                float stones = ValueNoise(p * 46.0);
                float fineGrain = Hash21(floor(p * 320.0));
                ground *= 0.80 + 0.40 * macro;
                ground *= 1.0 + (patch - 0.5) * 0.22 * nearFade;
                ground *= 1.0 + (stones - 0.5) * 0.34 * fadeStone * nearFade;
                ground *= 1.0 + (fineGrain - 0.5) * 0.12 * fadeFine;

                #if defined(_MAIN_LIGHT_SHADOWS_SCREEN)
                    float4 shadowCoord = input.screenPosition;
                #else
                    float4 shadowCoord = TransformWorldToShadowCoord(input.positionWS);
                #endif
                Light key = GetMainLight(shadowCoord, true, false);

                // Micro relief lit by the key light. Flat ground reads as zero, so only bumps change shading.
                float2 q = p * 9.0;
                float h0 = ValueNoise(q);
                float2 g = float2(ValueNoise(q + float2(0.35, 0.0)) - h0, ValueNoise(q + float2(0.0, 0.35)) - h0);
                float3 relief = normalize(float3(-g.x * 0.9 * fadeRelief, 1.0, -g.y * 0.9 * fadeRelief));
                float reliefLight = dot(relief, key.direction) - key.direction.y;
                ground *= (half)saturate(1.0 + reliefLight * 2.2 * (1.0 - wet * 0.7) * nearFade);

                // All foreground detail is attached to the plane in vehicle lengths.
                float3 ray = input.positionWS - _WorldSpaceCameraPos;
                if (_K5Studio > .5)
                {
                    float2 fromLight = (p - float2(-.14, .02)) * float2(1.25, .96);
                    float poolLight = exp2(-1.6 * dot(fromLight, fromLight));
                    half3 floorTint = lerp(half3(.012,.018,.029), half3(.22,.256,.30), _K5Day);
                    ground = floorTint + poolLight * lerp(half3(.08,.10,.14),half3(.27,.284,.30),_K5Day);
                }
                // Rain: the whole surface darkens, low spots collect water.
                float puddleField = Fbm3(p * 0.85 + 11.3);
                float puddle = smoothstep(0.66 - 0.14 * wet, 0.74 - 0.14 * wet, puddleField) * step(0.01, wet) * (1.0 - veil * 0.5);
                ground *= lerp(1.0h, 0.68h, (half)wet);
                ground *= (half)lerp(1.0, 0.62, puddle);

                // Snow: patchy cover that thins out under the car, lit by the key light across soft drifts.
                float2 footprint = p * float2(4.9, 2.25);
                float outsideCar = smoothstep(0.45, 1.34, length(footprint));
                float snowNoise = Fbm3(p * 2.6 + 21.7);
                float snowMask = saturate(_K5SnowCover * (0.34 + 0.66 * outsideCar) * (0.82 + (snowNoise - 0.45) * 1.5));
                half3 snowTint = lerp(half3(0.22, 0.27, 0.36), half3(0.76, 0.81, 0.87), (half)_K5Day);
                float2 sq = p * 5.0;
                float s0 = ValueNoise(sq);
                float2 sg = float2(ValueNoise(sq + float2(0.4, 0.0)) - s0, ValueNoise(sq + float2(0.0, 0.4)) - s0);
                float3 snowNormal = normalize(float3(-sg.x * 1.1, 1.0, -sg.y * 1.1));
                float snowLit = saturate(0.86 + 0.5 * (dot(snowNormal, key.direction) - key.direction.y));
                float sparkle = step(0.992, Hash21(floor(p * 120.0))) * fadeSparkle * nearFade * 0.35 * _K5Day;
                half3 snowColor = snowTint * (half)snowLit + (half)sparkle;
                ground = lerp(ground, snowColor, (half)snowMask);

                // Soft directional skylight, with occlusion directly beneath the chassis.
                float2 pool = (p - float2(-0.38, 0.25)) * float2(1.25, 0.85);
                if (_K5Studio < .5)
                    ground *= 0.68 + 0.68 * exp2(-dot(pool, pool)) + 0.32 * veil;
                // Broad chassis occlusion and a tight second lobe at the tire patches.
                float2 chassis = max(abs(p) - float2(.13,.37), 0);
                ground *= 1 - .54 * exp2(-95 * dot(chassis,chassis));
                ground *= .58 + .42 * outsideCar;
                float4 deltaX = (p.x - _ContactX) * 34.0;
                float4 deltaZ = (p.y - _ContactZ) * 27.0;
                float4 radius = deltaX * deltaX + deltaZ * deltaZ;
                float2 nearest = min(radius.xy, radius.zw);
                float tread = min(nearest.x, nearest.y);
                ground *= (1.0 - .87 * exp2(-tread)) * (1.0 - .47 * exp2(-tread*.15));
                ground *= lerp(0.50h, 1.0h, key.shadowAttenuation);

                // A satin floor reflects the car without enabling rain or puddles.
                if (_K5Studio > .5)
                {
                    float4 reflectedPos = mul(_K5MirrorVP, float4(input.positionWS, 1));
                    float2 uv = reflectedPos.xy / max(.001,reflectedPos.w) * .5 + .5;
                    float2 stepUV = float2(.0025,.0035);
                    half4 bounce = SAMPLE_TEXTURE2D(_K5VehicleReflection,sampler_K5VehicleReflection,uv) * .4;
                    bounce += SAMPLE_TEXTURE2D(_K5VehicleReflection,sampler_K5VehicleReflection,uv+stepUV) * .15;
                    bounce += SAMPLE_TEXTURE2D(_K5VehicleReflection,sampler_K5VehicleReflection,uv-stepUV) * .15;
                    stepUV.x = -stepUV.x;
                    bounce += SAMPLE_TEXTURE2D(_K5VehicleReflection,sampler_K5VehicleReflection,uv+stepUV) * .15;
                    bounce += SAMPLE_TEXTURE2D(_K5VehicleReflection,sampler_K5VehicleReflection,uv-stepUV) * .15;
                    float2 edge = min(uv, 1-uv);
                    float fade = smoothstep(.0,.02,min(edge.x,edge.y)) * (1-smoothstep(.24,1.08,length(p)));
                    ground += (bounce.rgb - ground*bounce.a) * (.19 * fade);
                }

                // Wet surface: Fresnel sky reflection, near-mirror in puddles, with drop rings on the water.
                if (_K5Wetness > 0.01)
                {
                    float3 viewDir = GetWorldSpaceNormalizeViewDir(input.positionWS);
                    float3 halfDir = normalize(key.direction + viewDir);
                    float spec = pow(saturate(halfDir.y), 24.0) * key.shadowAttenuation;
                    ground += (half3)key.color * (half)(spec * wet * 0.08 * (1.0 - veil * 0.7));

                    float3 normal = float3(0.0, 1.0, 0.0);
                    float2 rp = p * 8.0;
                    float2 cell = floor(rp);
                    float2 cellUV = frac(rp) - 0.5;
                    float2 center = (float2(Hash21(cell), Hash21(cell + 17.31)) - 0.5) * 0.6;
                    float age = frac(_Time.y * 0.7 + Hash21(cell + 5.7));
                    float2 toCenter = cellUV - center;
                    float ringDistance = length(toCenter);
                    float ring = sin((ringDistance - age * 0.42) * 64.0) * exp(-abs(ringDistance - age * 0.42) * 20.0) * (1.0 - age);
                    normal.xz += (toCenter / max(ringDistance, 0.001)) * ring * 0.22 * puddle * nearFade * fadeRipple;
                    normal = normalize(normal);

                    float3 reflected = reflect(-viewDir, normal);
                    float roughness = lerp(0.55, 0.06, puddle);
                    half3 environment = GlossyEnvironmentReflection(reflected, input.positionWS, roughness, 1.0h, float2(0.0, 0.0), true);
                    float fresnel = 0.04 + 0.96 * pow(1.0 - saturate(dot(normal, viewDir)), 5.0);
                    float reflectivity = saturate(fresnel * lerp(0.6, 1.0, puddle) * 1.15) * wet * lerp(0.55, 1.0, puddle);
                    ground = lerp(ground, environment, (half)(reflectivity * lerp(0.15, 1.0, outsideCar)));
                    float4 projected = mul(_K5MirrorVP, float4(input.positionWS, 1));
                    float2 mirrorUV = projected.xy / max(projected.w,.001) * .5 + .5;
                    mirrorUV += normal.xz * .023 + g * .003 * (1-puddle);
                    float2 spread = float2(.0012,.0018) * lerp(1.35,.6,puddle);
                    half4 reflectedCar = SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV) * .28;
                    float2 axis = float2(0,spread.y);
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV + axis) * .18;
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV - axis) * .18;
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV + spread) * .09;
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV - spread) * .09;
                    spread.x = -spread.x;
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV + spread) * .09;
                    reflectedCar += SAMPLE_TEXTURE2D(_K5VehicleReflection, sampler_K5VehicleReflection, mirrorUV - spread) * .09;
                    float strength = wet * lerp(.32,.76,puddle) * (.58 + .42 * fresnel) * (1-smoothstep(.65,1.6,length(p)));
                    float2 margin = min(mirrorUV,1-mirrorUV);
                    strength *= smoothstep(0,.012,min(margin.x,margin.y)) * step(.001,projected.w);
                    ground += (reflectedCar.rgb - ground * reflectedCar.a) * strength;
                }

                #if defined(_ADDITIONAL_LIGHTS)
                    uint count = GetAdditionalLightsCount();
                    half lampBoost = lerp(.16h, .23h, (half)_K5Wetness);
                    for (uint i = 0; i < count; ++i)
                    {
                        Light lamp = GetAdditionalLight(i, input.positionWS);
                        ground += lamp.color * lamp.distanceAttenuation * saturate(lamp.direction.y) * lampBoost;
                        float3 mirrorRay = reflect(-GetWorldSpaceNormalizeViewDir(input.positionWS), float3(0,1,0));
                        float3 delta = mirrorRay - lamp.direction;
                        float streak = exp2(-170 * dot(delta.xz, delta.xz) - 12 * delta.y * delta.y);
                        ground += lamp.color * lamp.distanceAttenuation * (streak * wet * .048);
                    }
                #endif

                if (_K5LampFront.x > 0)
                {
                    float poolLight = BeamFootprint(p,_K5BeamLeft,wet) + BeamFootprint(p,_K5BeamRight,wet);
                    ground += half3(.72,.84,1) * poolLight * lerp(.095,.035,_K5Day) * (1 + .35*_K5LampFront.w);
                }
                if (_K5FogDensity > 0.01 && _K5Studio < .5)
                {
                    float groundFog = smoothstep(0.6, lerp(11.0, 3.6, _K5FogDensity), distanceInCarLengths) * _K5FogDensity;
                    ground = lerp(ground, (half3)_K5FogColor.rgb, (half)saturate(groundFog));
                }

                if (_K5Studio > .5)
                    return half4(lerp(ground, StudioWall(ray), smoothstep(.78, 2.85, distanceInCarLengths)), 1);
                half3 horizon = lerp(half3(0.092, 0.084, 0.086), half3(0.54, 0.59, 0.64), (half)_K5Day);
                horizon = lerp(horizon, (half3)_K5FogColor.rgb, (half)_K5FogDensity);
                return half4(lerp(ground, horizon, smoothstep(4.0, 22.0, distanceInCarLengths)), 1);
            }
            ENDHLSL
        }
    }
}
