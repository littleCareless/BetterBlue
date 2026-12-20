Shader "K5Garage/Vehicle Twilight"
{
    SubShader
    {
        Tags { "Queue"="Background" "RenderType"="Background" "PreviewType"="Skybox" }
        Cull Off ZWrite Off
        Pass
        {
            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            float _K5Day;
            float _K5Twilight;
            float3 _K5KeyDirection;
            float _K5CloudCover;
            float _K5FogDensity;
            float _K5WeatherRain;
            float _K5WeatherSnow;
            float4 _K5FogColor;
            #include "VehicleStudio.hlsl"

            struct Input { float4 positionOS : POSITION; };
            struct Varying { float4 positionCS : SV_POSITION; float3 ray : TEXCOORD0; };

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

            float CloudFbm(float2 p)
            {
                float sum = 0.0;
                float amp = 0.54;
                sum += amp * ValueNoise(p); p = p * 2.07 + float2(17.1, 9.2); amp *= 0.5;
                sum += amp * ValueNoise(p); p = p * 2.03 + float2(5.4, 23.8); amp *= 0.5;
                sum += amp * ValueNoise(p);
                return sum;
            }

            Varying Vertex(Input input)
            {
                Varying output;
                output.positionCS = TransformObjectToHClip(input.positionOS.xyz);
                output.ray = input.positionOS.xyz;
                return output;
            }

            half4 Fragment(Varying input) : SV_Target
            {
                float3 ray = normalize(input.ray);
                if (_K5Studio > .5) return half4(StudioWall(ray), 1);
                float3 dusk = lerp(float3(.036,.054,.098),float3(.33,.133,.075),_K5Twilight);
                float3 zenith = float3(0.009, 0.018, 0.052);
                float3 earth = float3(0.092, 0.084, 0.086);
                dusk = lerp(dusk, float3(0.89, 0.81, 0.69), _K5Day);
                zenith = lerp(zenith, float3(0.105, 0.32, 0.64), _K5Day);
                earth = lerp(earth, float3(0.54, 0.59, 0.64), _K5Day);

                // Weather mood tinting for overcast, rain, snow and fog.
                float overcast = saturate(_K5CloudCover * 0.72 + _K5FogDensity * 0.65);
                float3 moodyHorizon = lerp(float3(0.14, 0.16, 0.22), float3(0.68, 0.73, 0.79), _K5Day);
                float3 moodyZenith = lerp(float3(0.035, 0.048, 0.082), float3(0.36, 0.44, 0.54), _K5Day);
                moodyHorizon = lerp(moodyHorizon, lerp(float3(0.09, 0.11, 0.16), float3(0.49, 0.55, 0.63), _K5Day), _K5WeatherRain);
                moodyZenith = lerp(moodyZenith, lerp(float3(0.025, 0.035, 0.058), float3(0.24, 0.31, 0.40), _K5Day), _K5WeatherRain);
                moodyHorizon = lerp(moodyHorizon, lerp(float3(0.18, 0.21, 0.28), float3(0.76, 0.81, 0.87), _K5Day), _K5WeatherSnow);
                moodyZenith = lerp(moodyZenith, lerp(float3(0.06, 0.08, 0.13), float3(0.52, 0.60, 0.70), _K5Day), _K5WeatherSnow);

                dusk = lerp(dusk, moodyHorizon, overcast);
                zenith = lerp(zenith, moodyZenith, overcast);
                earth = lerp(earth, _K5FogColor.rgb, _K5FogDensity);

                float elevation = ray.y;
                float azimuth = atan2(ray.x, ray.z);
                float3 sky = lerp(dusk, zenith, smoothstep(0, 0.30, elevation));

                float sun = saturate(dot(ray, _K5KeyDirection));
                float sunVisibility = saturate(1.0 - _K5CloudCover * 0.75) * saturate(1.0 - _K5FogDensity * 0.85);
                sky += pow(sun, 26) * sunVisibility * lerp(float3(0.09,0.025,0.01),float3(0.29,0.23,0.16),_K5Day);

                // Sun by day, moon by night, both along the same key light that casts the vehicle shadow.
                float disc = smoothstep(0.99935, 0.99965, sun) * smoothstep(0.0, 0.05, elevation);
                float3 discColor = lerp(float3(0.34, 0.37, 0.45), float3(1.2, 1.06, 0.88), _K5Day);
                sky = lerp(sky, discColor, disc * sunVisibility);

                // Procedural drifting cloud deck on the upper dome. Clear skies keep a thin, sparse veil of high cloud.
                float cover = max(_K5CloudCover, 0.18 * (1.0 - _K5FogDensity));
                if (cover > 0.01 && elevation > 0.0)
                {
                    float2 cloudUV = ray.xz / (elevation + 0.22) * 1.45 + float2(_Time.y * 0.012, _Time.y * 0.004);
                    float n = CloudFbm(cloudUV);
                    float threshold = lerp(0.72, 0.24, saturate(cover));
                    float cloudMask = smoothstep(threshold, threshold + 0.34, n) * smoothstep(0.02, 0.22, elevation);
                    float3 cloudBright = lerp(float3(0.15, 0.18, 0.25), float3(0.88, 0.90, 0.94), _K5Day);
                    float3 cloudDark = lerp(float3(0.05, 0.06, 0.10), float3(0.52, 0.58, 0.66), _K5Day);
                    // Low clouds pick up the horizon glow, high clouds stay neutral.
                    cloudBright = lerp(cloudBright, dusk * 1.15 + 0.04, 0.55 * (1.0 - smoothstep(0.0, 0.30, elevation)) * (1.0 - overcast * 0.7));
                    cloudBright = lerp(cloudBright, lerp(float3(0.10, 0.12, 0.17), float3(0.60, 0.65, 0.72), _K5Day), _K5WeatherRain);
                    cloudDark = lerp(cloudDark, lerp(float3(0.03, 0.04, 0.07), float3(0.32, 0.37, 0.44), _K5Day), _K5WeatherRain);
                    float3 cloudColor = lerp(cloudDark, cloudBright, smoothstep(0.25, 0.80, n));
                    sky = lerp(sky, cloudColor, cloudMask * saturate(cover * 1.2 + 0.18));
                }

                // Stable stars in world directions so orbiting the camera does not reseed them.
                float2 grid = float2(azimuth * 194, elevation * 216);
                float2 cell = floor(grid);
                float seed = frac(sin(dot(cell, float2(127.1, 311.7))) * 43758.5453);
                float sparkle = (1 - smoothstep(0.05, 0.31, length(frac(grid) - 0.5))) *
                                step(0.975, seed) * smoothstep(0.11, 0.32, elevation);
                float starVisibility = (1 - _K5Day) * saturate(1.0 - _K5CloudCover * 1.15) * saturate(1.0 - _K5FogDensity * 1.2);
                sky += starVisibility * sparkle * float3(0.25, 0.34, 0.52);

                // Horizon fog veil blending into ground mist.
                if (_K5FogDensity > 0.01)
                {
                    float fogBand = (1.0 - smoothstep(0.0, lerp(0.16, 0.52, _K5FogDensity), max(0.0, elevation))) * _K5FogDensity;
                    sky = lerp(sky, _K5FogColor.rgb, saturate(fogBand));
                }

                return half4(lerp(earth, sky, smoothstep(0.0, 0.0025, elevation)), 1);
            }
            ENDHLSL
        }
    }
}
