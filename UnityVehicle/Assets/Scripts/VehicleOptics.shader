Shader "K5Garage/Vehicle Optics"
{
    Properties
    {
        _Channel("Channel", Float) = 0
        _Center("Center", Vector) = (0,0,0,0)
        _Size("Size", Vector) = (1,1,1,0)
    }
    SubShader
    {
        Tags { "RenderPipeline"="UniversalPipeline" "Queue"="Transparent+10" }
        Pass
        {
            Blend One One
            ColorMask RGB
            ZWrite Off
            Offset -1, -1
            HLSLPROGRAM
            #pragma vertex Vertex
            #pragma fragment Fragment
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            CBUFFER_START(UnityPerMaterial)
                float4 _Center, _Size;
                float _Channel;
            CBUFFER_END
            float4 _K5LampFront, _K5LampRear, _K5Indicators;
            struct Varying { float4 clipPos:SV_POSITION; float2 lens:TEXCOORD0; float2 plane:TEXCOORD1; };
            Varying Vertex(float3 position:POSITION)
            {
                Varying output;
                output.clipPos = TransformObjectToHClip(position);
                float3 world = TransformObjectToWorld(position);
                output.plane = world.xy;
                output.lens = (world.xy - _Center.xy) / max(_Size.xy,.0001);
                output.lens.x *= sign(_Center.x);
                return output;
            }
            float Guide(float distanceToPath, float width)
            {
                float edge = max(.001, fwidth(distanceToPath));
                return 1 - smoothstep(width-edge, width+edge, abs(distanceToPath));
            }

            half4 Fragment(Varying input):SV_Target
            {
                float2 lens = input.lens;
                float strip = 1 - smoothstep(.035,.11,abs(lens.y - .18*lens.x - .09));
                float core = 1 - smoothstep(.10,.32,length(lens * float2(1.3,1)));
                float blink = 1 - step(.5, frac(_Time.y * 1.5));
                float side = abs(input.plane.x);
                float height = input.plane.y;
                float signal = blink * (input.plane.x > 0 ? _K5Indicators.x : _K5Indicators.y);
                half3 lightColor = 0;
                if (_Channel == 1)
                {
                    float projector = 1 - smoothstep(.14,.42,length(lens * float2(.94,1.35)));
                    lightColor = half3(.78,.91,1) * ((projector + .44*strip) * _K5LampFront.x * (4 + 2*_K5LampFront.w) + strip * _K5LampFront.y * 2);
                }
                else if (_Channel == 2)
                    lightColor = half3(1,.022,.008) * (strip * _K5LampRear.x + core * _K5LampRear.y * 2.6);
                else if (_Channel == 3 || _Channel == 4)
                    lightColor = half3(3,.76,.018) * blink * max(core,strip) * (_Channel == 3 ? _K5Indicators.x : _K5Indicators.y);
                else if (_Channel == 5) lightColor = half3(3,.045,.01) * strip * _K5LampRear.y;
                else if (_Channel == 6) lightColor = half3(2,2,1.9) * core * _K5LampRear.z;
                else if (_Channel == 7) lightColor = half3(2,1.85,1.6) * core * _K5LampFront.z;
                else if (_Channel == 8)
                {
                    float cutoff = smoothstep(.52,.56,side) * (1-smoothstep(.86,.91,side));
                    float ribbon = Guide(height - (.685 + .50 * (side-.52)), .009) * cutoff;
                    float2 center = float2(side-.657, height-.725-.22*(side-.657));
                    float emitter = exp2(-dot(center*float2(14,43),center*float2(14,43)));
                    float2 halo = center * float2(9,20);
                    float intensity = (4.6*emitter + .32*exp2(-dot(halo,halo))) * _K5LampFront.x;
                    intensity += ribbon * max(_K5LampFront.y * 2.8, _K5LampFront.x * 1.65);
                    lightColor = half3(.78,.91,1) * intensity;
                    float lower = Guide(height-.457,.011) * smoothstep(.67,.73,side);
                    lightColor += lower * (half3(3,.68,.012)*signal + half3(1.8,1.72,1.54)*_K5LampFront.z);
                }
                else if (_Channel == 9)
                {
                    float top = Guide(height - (1.014 + .02*smoothstep(.46,.72,side)), .012);
                    float bottom = Guide(height - (.938 - .049*smoothstep(.53,.79,side)), .010);
                    float endCap = Guide(side-.834,.013) * smoothstep(.883,.906,height) * (1-smoothstep(1.013,1.04,height));
                    float outline = max(top,max(bottom,endCap)) * smoothstep(.438,.5,side);
                    float stop = Guide(height-.997,.023) * smoothstep(.64,.72,side);
                    float inner = Guide(height-.967,.013) * smoothstep(.455,.49,side) * (1-smoothstep(.656,.69,side));
                    lightColor = half3(1,.012,.004) * (outline * 2.3 * _K5LampRear.x + (outline*2.7 + stop*4.5)*_K5LampRear.y);
                    lightColor += inner * (half3(4,.88,.015)*signal + half3(3.1,3.3,3.6)*_K5LampRear.z);
                }
                return half4(lightColor,0);
            }
            ENDHLSL
        }
    }
}
