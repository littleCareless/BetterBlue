using System;
using System.Runtime.InteropServices;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.Scripting;

namespace K5Garage.VehicleRendering
{
    [DisallowMultipleComponent]
    public sealed class VehicleRenderBridge : MonoBehaviour
    {
        private const int ProtocolVersion = 3;
        [SerializeField] private Camera vehicleCamera;
        [SerializeField] private Transform vehicle;
        [SerializeField] private Light lampLeft;
        [SerializeField] private Light lampRight;
        [SerializeField] private Light key, fill;
        [SerializeField] private Material weatherParticleMaterial;

        private enum WeatherKind
        {
            Sunny = 0,
            Cloudy = 1,
            Rainy = 2,
            Snowy = 3,
            Foggy = 4
        }

        private bool? daylight;
        private float displayHour;
        private bool chinaClock;
        [SerializeField] private Transform leftMirror;
        [SerializeField] private Transform rightMirror;
        private float foldProgress;
        private float foldTarget;
        private bool mirrorInitialized;

        public void ConfigureMirrors(Transform left, Transform right)
        {
            leftMirror = left;
            rightMirror = right;
        }

        private void SetMirrors(int pose, bool reset)
        {
            if (pose != 1 && pose != 2)
            {
                mirrorInitialized = false;
                if (reset)
                {
                    foldProgress = 0;
                    RotateMirrors();
                }
                foldTarget = foldProgress;
                return;
            }
            foldTarget = pose == 2 ? 1f : 0f;
            if (!mirrorInitialized || reset)
            {
                foldProgress = foldTarget;
                RotateMirrors();
            }
            mirrorInitialized = true;
        }

        private void RotateMirrors()
        {
            float angle = Mathf.SmoothStep(0f, 58f, foldProgress);
            if (leftMirror) leftMirror.rotation = Quaternion.AngleAxis(-angle, Vector3.up) * leftMirror.parent.rotation;
            if (rightMirror) rightMirror.rotation = Quaternion.AngleAxis(angle, Vector3.up) * rightMirror.parent.rotation;
        }
        private double nextClockCheck;
        private readonly System.Collections.Generic.Dictionary<Material, WetSurface> surfaces = new();

        private sealed class WetSurface
        {
            public Material instance;
            public int property;
            public float dry, wet;
        }

        private void BindSurfaces(Renderer[] parts)
        {
            if (surfaces.Count != 0) return;
            foreach (var part in parts)
            {
                var slots = part.sharedMaterials;
                bool changed = false;
                for (int index = 0; index < slots.Length; index++)
                {
                    var source = slots[index];
                    if (!source) continue;
                    if (!surfaces.TryGetValue(source, out var surface))
                    {
                        float wet = source.name switch {
                            "primary" => 0.14f,
                            "glass.0" or "glass.1" => 0.12f,
                            "wheels.3" => 0.51f,
                            _ => -1f
                        };
                        if (wet < 0f) continue;
                        int property = Shader.PropertyToID(source.name == "primary" ? "clearcoatRoughnessFactor" : "roughnessFactor");
                        if (!source.HasProperty(property))
                        {
                            Debug.LogWarning($"Wet surface property missing: {source.name}");
                            continue;
                        }
                        surface = new WetSurface { instance = new Material(source), property = property,
                            dry = source.GetFloat(property), wet = wet };
                        surfaces.Add(source, surface);
                    }
                    slots[index] = surface.instance;
                    changed = true;
                }
                if (changed) part.sharedMaterials = slots;
            }
        }

        private void ApplySurfaceWetness(float wetness)
        {
            foreach (var surface in surfaces.Values)
                surface.instance.SetFloat(surface.property, Mathf.Lerp(surface.dry, surface.wet, wetness));
        }
        private WeatherKind? currentWeather;
        private static readonly int[] ClimateFields = Array.ConvertAll(new[] {
            "_K5Twilight", "_K5Day", "_K5CloudCover", "_K5FogDensity", "_K5WeatherRain", "_K5WeatherSnow", "_K5Wetness", "_K5SnowCover"
        }, Shader.PropertyToID);
        private readonly float[] previousClimate = new float[ClimateFields.Length];
        private readonly float[] targetClimate = new float[ClimateFields.Length];
        private Coroutine transition;
        private Cubemap reflection;
        private Camera wetCamera;
        private const int ReflectionLayer = 30;
        private Texture reflectionSource;
        private RenderTexture reflectionBlend;
        private ParticleSystem rainParticles;
        private ParticleSystem snowParticles;
        private ParticleSystem fogParticles;
        private Material rainMat;
        private Material snowMat;
        private Material fogMat;
        private bool ready;
        private int requestedRevision;
        private int renderedRevision;
        private Bounds bounds;
        private float vehicleScale = 4f;
        private CameraState cameraState = new CameraState { zoom = 1.39f, panY = 0.06f };
        private Rect carSlot = new Rect(0, 0, 1, 1);
        private float pull;

        [Serializable]
        private sealed class Viewport
        {
            public float x, y, width, height;
        }

        [Serializable]
        private sealed class CameraState
        {
            public float yaw, zoom, panX, panY;
        }

        [Serializable]
        private sealed class Packet
        {
            public int version;
            public string kind;
            public Viewport viewport;
            public CameraState camera;
            public int revision;
            public bool daylight;
            public float hourPlusOne;
            public bool chinaClock;
            public bool runningLights;
            public int mirrorPose;
            public bool resetMirrors;
            public bool fogLights;
            public bool headlamps;
            public int frameInterval;
            public string timingRun;
            public float pull;
            public string weather;
            public string place;
            public string detail;
        }

#if UNITY_IOS && !UNITY_EDITOR
        [DllImport("__Internal", EntryPoint = "K5VehicleRenderEmit")]
        private static extern void SendToNative([MarshalAs(UnmanagedType.LPUTF8Str)] string json);
#endif

        public void Configure(Camera camera, Transform model, Light left, Light right, Light sun, Light bounce, Material particleMaterial = null)
        {
            vehicleCamera = camera;
            vehicle = model;
            key = sun;
            fill = bounce;
            lampLeft = left;
            lampRight = right;
            weatherParticleMaterial = particleMaterial;
        }

        private void OnEnable()
        {
            Application.targetFrameRate = 60;
            OnDemandRendering.renderFrameInterval = 1;
            var parts = vehicle ? vehicle.GetComponentsInChildren<Renderer>() : Array.Empty<Renderer>();
            if (!vehicleCamera || parts.Length == 0 || !(GraphicsSettings.currentRenderPipeline is UniversalRenderPipelineAsset))
            {
                Emit("failed", detail: "Vehicle camera, imported model or URP is missing");
                return;
            }
            BindSurfaces(parts);
            foreach (var part in parts) part.gameObject.layer = ReflectionLayer;
            vehicleCamera.cullingMask |= 1 << ReflectionLayer;
            bounds = parts[0].bounds;
            foreach (var part in parts) bounds.Encapsulate(part.bounds);
            vehicleScale = Mathf.Max(0.5f, Mathf.Max(bounds.size.x, bounds.size.z));
            SetEnvironment(false, WeatherKind.Sunny);
            FitCamera();
            RenderPipelineManager.endCameraRendering += OnCameraRendered;
        }

        private void OnDisable()
        {
            ReleaseWetCamera();
            RenderPipelineManager.endCameraRendering -= OnCameraRendered;
            if (transition != null) StopCoroutine(transition);
            transition = null;
            daylight = null;
        }

        [Serializable]
        private sealed class FrameCapture
        {
            public string run;
            public bool enabled;
            public int count;
            public Sample[] samples = new Sample[1200];
            private readonly FrameTiming[] timings = new FrameTiming[1];
            private double previous;
            private readonly double start = Time.realtimeSinceStartupAsDouble;
            private ulong lastStamp;

            [Serializable]
            public struct Sample
            {
                public double elapsed, intervalMs, gpuMs, mainMs, renderMs;
                public int cadence;
                public bool fresh;
            }

            public bool Record()
            {
                double now = Time.realtimeSinceStartupAsDouble;
                FrameTimingManager.CaptureFrameTimings();
                bool fresh = FrameTimingManager.GetLatestTimings(1, timings) == 1 && timings[0].frameStartTimestamp > lastStamp;
                var timing = fresh ? timings[0] : default;
                if (fresh) lastStamp = timing.frameStartTimestamp;
                if (previous > 0)
                    samples[count++] = new Sample {
                        elapsed = now - start, intervalMs = (now - previous) * 1000,
                        cadence = OnDemandRendering.renderFrameInterval, fresh = fresh,
                        gpuMs = timing.gpuFrameTime, mainMs = timing.cpuMainThreadFrameTime,
                        renderMs = timing.cpuRenderThreadFrameTime
                    };
                previous = now;
                if (count < samples.Length && now - start < 18) return false;
                Array.Resize(ref samples, count);
                try
                {
                    var path = System.IO.Path.Combine(Application.persistentDataPath, "vehicle-timing.json");
                    System.IO.File.WriteAllText(path, JsonUtility.ToJson(this));
                }
                catch (Exception error) { Debug.LogException(error); }
                return true;
            }
        }

        private FrameCapture capture;
        private string captureRun;

        private void OnCameraRendered(ScriptableRenderContext context, Camera renderedCamera)
        {
            if (renderedCamera != vehicleCamera) return;
            if (capture != null && capture.Record()) capture = null;
            if (!ready)
            {
                ready = true;
                Emit("ready");
            }
            if (requestedRevision != renderedRevision)
            {
                renderedRevision = requestedRevision;
                Emit("viewportRendered", renderedRevision);
            }
        }

        private bool studio;

        private void SelectPlace(string id)
        {
            // Legacy or missing selections fall back to the studio.
            bool next = id != "highlands";
            if (studio == next) return;
            studio = next;
            displayHour = -1f;
            Shader.SetGlobalFloat("_K5Studio", studio ? 1f : 0f);
        }

        [Preserve]
        public void Receive(string json)
        {
            if (string.IsNullOrEmpty(json)) return;
            Packet packet;
            try { packet = JsonUtility.FromJson<Packet>(json); }
            catch (ArgumentException) { Emit("failed", detail: "Invalid native message"); return; }
            if (packet == null || packet.version != ProtocolVersion)
            {
                Emit("failed", detail: "Unsupported native protocol version");
                return;
            }
            if (packet.kind == "trimResources")
            {
                Resources.UnloadUnusedAssets();
                return;
            }
            if (packet.kind != "renderState" || !ready || packet.viewport == null) return;

            var view = packet.viewport;
            if (!(view.width > 0 && view.height > 0 && view.x >= -0.002f && view.y >= -0.002f &&
                  view.x + view.width <= 1.002f && view.y + view.height <= 1.002f))
            {
                Emit("failed", detail: "Viewport is outside the Unity window");
                return;
            }

            SelectPlace(packet.place);
            chinaClock = packet.chinaClock;
            SetEnvironment(packet.daylight, studio ? WeatherKind.Sunny : ParseWeather(packet.weather), chinaClock ? ChinaHour() + 1f : packet.hourPlusOne);
            var refit = packet.revision != requestedRevision;
            if (refit)
            {
                carSlot = Rect.MinMaxRect(Mathf.Clamp01(view.x), Mathf.Clamp01(view.y),
                    Mathf.Clamp01(view.x + view.width), Mathf.Clamp01(view.y + view.height));
                requestedRevision = packet.revision;
            }
            var camera = packet.camera;
            if (camera != null && (camera.yaw != cameraState.yaw || camera.zoom != cameraState.zoom ||
                                   camera.panX != cameraState.panX || camera.panY != cameraState.panY))
            {
                cameraState = camera;
                refit = true;
            }
            var progress = Mathf.Clamp01(packet.pull);
            if (pull != progress)
            {
                pull = progress;
                refit = true;
            }
            if (refit) FitCamera();
            ApplyAutomaticLights(packet);
            SetMirrors(packet.mirrorPose, packet.resetMirrors);
            OnDemandRendering.renderFrameInterval = Mathf.Clamp(packet.frameInterval, 1, 4);
            if (captureRun != packet.timingRun && Guid.TryParse(packet.timingRun, out _))
            {
                captureRun = packet.timingRun;
                capture = new FrameCapture { run = captureRun, enabled = FrameTimingManager.IsFeatureEnabled() };
            }
        }

        private static WeatherKind ParseWeather(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return WeatherKind.Sunny;
            switch (raw.ToLowerInvariant())
            {
                case "cloudy": return WeatherKind.Cloudy;
                case "rainy": return WeatherKind.Rainy;
                case "snowy": return WeatherKind.Snowy;
                case "foggy": return WeatherKind.Foggy;
                default: return WeatherKind.Sunny;
            }
        }

        // Same world, slot and camera for all lighting/weather setups. No scene reload on appearance or weather changes.
        private void SetEnvironment(bool day, WeatherKind weather, float hourPlusOne = 0f)
        {
            float hour = hourPlusOne >= 1f && hourPlusOne < 25f ? hourPlusOne - 1f : (day ? 12f : 18.7f);
            if (daylight == day && currentWeather == weather && displayHour == hour) return;
            displayHour = hour;
            float phase = (hour - 12f) * Mathf.PI / 12f;
            float altitude = Mathf.Cos(phase);
            float sunlight = Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(-.18f, .36f, altitude));
            float twilight = 1f - Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(.17f, .48f, Mathf.Abs(altitude)));
            if (transition != null) StopCoroutine(transition);
            bool animate = ready && daylight.HasValue;
            var previous = CaptureLighting();
            for (int indexField = 0; indexField < ClimateFields.Length; indexField++)
                previousClimate[indexField] = Shader.GetGlobalFloat(ClimateFields[indexField]);
            daylight = day;
            currentWeather = weather;

            float cloudCover = weather switch
            {
                WeatherKind.Cloudy => 0.62f,
                WeatherKind.Rainy => 0.86f,
                WeatherKind.Snowy => 0.78f,
                WeatherKind.Foggy => 0.52f,
                _ => 0f
            };
            float fogDensity = weather switch
            {
                WeatherKind.Cloudy => 0f,
                WeatherKind.Rainy => 0.34f,
                WeatherKind.Snowy => 0.42f,
                WeatherKind.Foggy => 0.86f,
                _ => 0f
            };
            float wetness = weather == WeatherKind.Rainy ? 0.85f : 0f;
            float snowCover = weather == WeatherKind.Snowy ? 0.72f : 0f;

            Color fogColor = weather switch
            {
                WeatherKind.Rainy => Color.Lerp(new Color(0.08f, 0.10f, 0.15f), new Color(0.50f, 0.56f, 0.63f), sunlight),
                WeatherKind.Snowy => Color.Lerp(new Color(0.14f, 0.17f, 0.24f), new Color(0.75f, 0.80f, 0.86f), sunlight),
                WeatherKind.Foggy => Color.Lerp(new Color(0.13f, 0.15f, 0.19f), new Color(0.72f, 0.75f, 0.78f), sunlight),
                _ => Color.Lerp(new Color(0.11f, 0.13f, 0.18f), new Color(0.68f, 0.74f, 0.80f), sunlight)
            };

            Shader.SetGlobalFloat("_K5Twilight", twilight);
            Shader.SetGlobalFloat("_K5Day", sunlight);
            Shader.SetGlobalFloat("_K5CloudCover", cloudCover);
            Shader.SetGlobalFloat("_K5FogDensity", fogDensity);
            Shader.SetGlobalFloat("_K5WeatherRain", weather == WeatherKind.Rainy ? 1f : 0f);
            Shader.SetGlobalFloat("_K5WeatherSnow", weather == WeatherKind.Snowy ? 1f : 0f);
            Shader.SetGlobalFloat("_K5Wetness", wetness);
            Shader.SetGlobalFloat("_K5SnowCover", snowCover);
            Shader.SetGlobalColor("_K5FogColor", fogColor);

            // Key & fill directional lighting tuned per weather + day/night.
            Color baseKey = Color.Lerp(new Color(0.94f, 0.89f, 0.84f), new Color(1f, 0.96f, 0.89f), sunlight);
            float baseKeyIntensity = Mathf.Lerp(0.64f, 1.05f, sunlight);
            float baseFillIntensity = Mathf.Lerp(0.37f, 0.38f, sunlight);

            switch (weather)
            {
                case WeatherKind.Cloudy:
                    key.color = Color.Lerp(baseKey, Color.Lerp(new Color(0.66f, 0.74f, 0.88f), new Color(0.86f, 0.90f, 0.96f), sunlight), 0.55f);
                    key.intensity = baseKeyIntensity * 0.74f;
                    fill.intensity = baseFillIntensity * 1.15f;
                    break;
                case WeatherKind.Rainy:
                    key.color = Color.Lerp(new Color(0.55f, 0.66f, 0.85f), new Color(0.74f, 0.82f, 0.92f), sunlight);
                    key.intensity = baseKeyIntensity * 0.56f;
                    fill.intensity = baseFillIntensity * 1.22f;
                    break;
                case WeatherKind.Snowy:
                    key.color = Color.Lerp(new Color(0.68f, 0.78f, 0.95f), new Color(0.90f, 0.94f, 1.0f), sunlight);
                    key.intensity = baseKeyIntensity * 0.80f;
                    fill.intensity = baseFillIntensity * 1.32f;
                    break;
                case WeatherKind.Foggy:
                    key.color = Color.Lerp(new Color(0.62f, 0.68f, 0.78f), new Color(0.84f, 0.86f, 0.88f), sunlight);
                    key.intensity = baseKeyIntensity * 0.58f;
                    fill.intensity = baseFillIntensity * 1.18f;
                    break;
                default:
                    key.color = baseKey;
                    key.intensity = baseKeyIntensity;
                    fill.intensity = baseFillIntensity;
                    break;
            }
            key.transform.rotation = Quaternion.Euler(12f + 42f * Mathf.Abs(altitude), -50f + 76f * Mathf.Sin(phase), 0);
            key.shadowStrength = Mathf.Lerp(1f, 0.32f, cloudCover);
            if (studio)
            {
                key.transform.rotation = Quaternion.Euler(63f, -34f, 0f);
                key.color = new Color(.98f, .99f, 1f);
                key.intensity = Mathf.Lerp(.78f, 1.08f, sunlight);
                key.shadowStrength = .38f;
                fill.intensity = .32f;
            }
            Shader.SetGlobalVector("_K5KeyDirection", -key.transform.forward);

            Color skyAmb = Color.Lerp(new Color(0.26f, 0.32f, 0.49f), new Color(0.56f, 0.68f, 0.84f), sunlight);
            Color eqAmb = Color.Lerp(new Color(0.26f, 0.19f, 0.20f), new Color(0.49f, 0.53f, 0.58f), sunlight);
            Color gndAmb = Color.Lerp(new Color(0.10f, 0.11f, 0.15f), new Color(0.27f, 0.30f, 0.34f), sunlight);
            if (weather != WeatherKind.Sunny)
            {
                float blend = weather == WeatherKind.Cloudy ? 0.35f : 0.62f;
                skyAmb = Color.Lerp(skyAmb, fogColor * (Mathf.Lerp(1.35f, 0.88f, sunlight)), blend);
                eqAmb = Color.Lerp(eqAmb, fogColor * (Mathf.Lerp(1.15f, 0.78f, sunlight)), blend);
                if (weather == WeatherKind.Snowy)
                    gndAmb = Color.Lerp(gndAmb, Color.Lerp(new Color(0.18f, 0.21f, 0.28f), new Color(0.58f, 0.62f, 0.68f), sunlight), 0.55f);
            }
            var diffuseFill = fill.color * (fill.intensity * 0.38f);
            fill.enabled = false;
            RenderSettings.ambientSkyColor = skyAmb + diffuseFill;
            RenderSettings.ambientEquatorColor = eqAmb + diffuseFill;
            RenderSettings.ambientGroundColor = gndAmb;

            // Unity distance fog for atmospheric depth on the vehicle and environment.
            RenderSettings.fog = fogDensity > 0.25f;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogColor = fogColor;
            RenderSettings.fogDensity = weather switch
            {
                WeatherKind.Foggy => 0.032f / Mathf.Max(1f, vehicleScale * 0.25f),
                WeatherKind.Rainy => 0.014f / Mathf.Max(1f, vehicleScale * 0.25f),
                WeatherKind.Snowy => 0.016f / Mathf.Max(1f, vehicleScale * 0.25f),
                _ => 0f
            };

            var visibleReflection = RenderSettings.customReflectionTexture;
            if (reflectionSource && reflectionSource != visibleReflection) Destroy(reflectionSource);
            if (reflection && reflection != visibleReflection) Destroy(reflection);
            if (reflectionBlend && reflectionBlend != visibleReflection) Destroy(reflectionBlend);
            reflectionSource = animate && (visibleReflection == reflection || visibleReflection == reflectionBlend) ? visibleReflection : null;
            if (!animate && visibleReflection && (visibleReflection == reflection || visibleReflection == reflectionBlend)) Destroy(visibleReflection);
            reflectionBlend = null;
            reflection = SkyReflection(sunlight, twilight, weather, fogColor, -key.transform.forward);
            RenderSettings.defaultReflectionMode = DefaultReflectionMode.Custom;
            RenderSettings.customReflectionTexture = reflection;
            if (reflectionSource)
            {
                reflectionBlend = new RenderTexture(reflection.width, reflection.height, 0, RenderTextureFormat.ARGBHalf) {
                    dimension = TextureDimension.Cube, useMipMap = true, autoGenerateMips = false
                };
                reflectionBlend.Create();
            }
            RenderSettings.reflectionIntensity = weather switch
            {
                WeatherKind.Rainy => Mathf.Lerp(0.60f, 0.72f, sunlight),
                WeatherKind.Foggy => Mathf.Lerp(0.50f, 0.62f, sunlight),
                WeatherKind.Cloudy => Mathf.Lerp(0.58f, 0.74f, sunlight),
                WeatherKind.Snowy => Mathf.Lerp(0.62f, 0.78f, sunlight),
                _ => Mathf.Lerp(0.67f, 0.83f, sunlight)
            };

            UpdateWeatherParticles(sunlight > .5f, weather);
            if (animate)
            {
                for (int field = 0; field < ClimateFields.Length; field++)
                    targetClimate[field] = Shader.GetGlobalFloat(ClimateFields[field]);
                transition = StartCoroutine(BlendEnvironment(previous, CaptureLighting()));
            }
            else ApplySurfaceWetness(wetness);
        }

        private struct LightingState
        {
            public Color keyColor, sky, equator, ground, fog;
            public float direct, bounce, shadow, density, reflection;
            public Quaternion rotation;
        }

        private LightingState CaptureLighting() => new LightingState {
            keyColor = key.color, direct = key.intensity, bounce = fill.intensity,
            rotation = key.transform.rotation, shadow = key.shadowStrength,
            sky = RenderSettings.ambientSkyColor, equator = RenderSettings.ambientEquatorColor,
            ground = RenderSettings.ambientGroundColor, fog = RenderSettings.fogColor,
            density = RenderSettings.fogDensity, reflection = RenderSettings.reflectionIntensity
        };

        private System.Collections.IEnumerator BlendEnvironment(LightingState start, LightingState end)
        {
            float elapsed = 0f;
            while (true)
            {
                float weight = Mathf.SmoothStep(0f, 1f, elapsed / 1.2f);
                for (int field = 0; field < ClimateFields.Length; field++)
                    Shader.SetGlobalFloat(ClimateFields[field], Mathf.Lerp(previousClimate[field], targetClimate[field], weight));
                ApplySurfaceWetness(Shader.GetGlobalFloat("_K5Wetness"));
                key.color = Color.Lerp(start.keyColor, end.keyColor, weight);
                key.intensity = Mathf.Lerp(start.direct, end.direct, weight);
                fill.intensity = Mathf.Lerp(start.bounce, end.bounce, weight);
                key.shadowStrength = Mathf.Lerp(start.shadow, end.shadow, weight);
                key.transform.rotation = Quaternion.Slerp(start.rotation, end.rotation, weight);
                Shader.SetGlobalVector("_K5KeyDirection", -key.transform.forward);
                RenderSettings.ambientSkyColor = Color.Lerp(start.sky, end.sky, weight);
                RenderSettings.ambientEquatorColor = Color.Lerp(start.equator, end.equator, weight);
                RenderSettings.ambientGroundColor = Color.Lerp(start.ground, end.ground, weight);
                RenderSettings.fogColor = Color.Lerp(start.fog, end.fog, weight);
                Shader.SetGlobalColor("_K5FogColor", RenderSettings.fogColor);
                RenderSettings.fogDensity = Mathf.Lerp(start.density, end.density, weight);
                RenderSettings.fog = RenderSettings.fogDensity > 0f;
                RenderSettings.reflectionIntensity = Mathf.Lerp(start.reflection, end.reflection, weight);
                if (reflectionBlend && weight < 1f && ReflectionProbe.BlendCubemap(reflectionSource, reflection, weight, reflectionBlend))
                    RenderSettings.customReflectionTexture = reflectionBlend;
                else RenderSettings.customReflectionTexture = reflection;
                if (weight >= 1f) break;
                yield return null;
                elapsed += Time.unscaledDeltaTime;
            }
            if (reflectionSource) Destroy(reflectionSource);
            if (reflectionBlend) Destroy(reflectionBlend);
            reflectionSource = null;
            reflectionBlend = null;
            transition = null;
        }

        private void UpdateWeatherParticles(bool day, WeatherKind weather)
        {
            if (weather == WeatherKind.Rainy)
            {
                EnsureRainParticles();
                if (rainMat)
                    rainMat.SetColor("_BaseColor", day ? new Color(.88f, .93f, 1f, .54f) : new Color(.68f, .79f, .95f, .39f));
                ToggleParticles(rainParticles, true);
            }
            else
            {
                ToggleParticles(rainParticles, false);
            }

            if (weather == WeatherKind.Snowy)
            {
                EnsureSnowParticles();
                if (snowMat)
                    snowMat.SetColor("_BaseColor", day ? new Color(0.96f, 0.98f, 1.0f, 0.85f) : new Color(0.84f, 0.90f, 1.0f, 0.75f));
                ToggleParticles(snowParticles, true);
            }
            else
            {
                ToggleParticles(snowParticles, false);
            }

            if (weather == WeatherKind.Foggy)
            {
                EnsureFogParticles();
                if (fogMat)
                    fogMat.SetColor("_BaseColor", day ? new Color(0.84f, 0.87f, 0.90f, 0.10f) : new Color(0.32f, 0.37f, 0.45f, 0.11f));
                ToggleParticles(fogParticles, true);
            }
            else
            {
                ToggleParticles(fogParticles, false);
            }
        }

        private static void ToggleParticles(ParticleSystem ps, bool active)
        {
            if (!ps) return;
            if (active)
            {
                if (!ps.gameObject.activeSelf) ps.gameObject.SetActive(true);
                if (!ps.isPlaying) ps.Play(true);
            }
            else if (ps.gameObject.activeSelf)
            {
                ps.Stop(true, ParticleSystemStopBehavior.StopEmittingAndClear);
                ps.gameObject.SetActive(false);
            }
        }

        private Material CreateParticleMaterial(Color color, float softness)
        {
            Material mat;
            if (weatherParticleMaterial)
            {
                mat = new Material(weatherParticleMaterial);
            }
            else
            {
                var shader = Shader.Find("K5Garage/Vehicle Weather Particle")
                    ?? Shader.Find("Universal Render Pipeline/Particles/Unlit")
                    ?? Shader.Find("Sprites/Default");
                mat = new Material(shader);
            }
            mat.SetColor("_BaseColor", color);
            if (mat.HasProperty("_Softness")) mat.SetFloat("_Softness", softness);
            return mat;
        }

        private void EnsureRainParticles()
        {
            if (rainParticles) return;
            var go = new GameObject("WeatherRain");
            go.transform.SetParent(transform, false);
            go.transform.position = bounds.center + Vector3.up * (vehicleScale * .84f);
            var ps = go.AddComponent<ParticleSystem>();
            ps.Stop(true, ParticleSystemStopBehavior.StopEmittingAndClear);
            var main = ps.main;
            main.loop = true;
            main.prewarm = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = .52f;
            main.startSpeed = 0f;
            main.startSize = new ParticleSystem.MinMaxCurve(vehicleScale * .0016f, vehicleScale * .0032f);
            main.maxParticles = 512;
            main.startColor = Color.white;

            var emission = ps.emission;
            emission.rateOverTime = 820f;

            var shape = ps.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(vehicleScale * 2.4f, vehicleScale * .12f, vehicleScale * 2.4f);

            var velocity = ps.velocityOverLifetime;
            velocity.enabled = true;
            velocity.space = ParticleSystemSimulationSpace.World;
            velocity.x = new ParticleSystem.MinMaxCurve(vehicleScale * .22f, vehicleScale * .34f);
            velocity.y = new ParticleSystem.MinMaxCurve(-vehicleScale * 3.5f, -vehicleScale * 2.5f);
            velocity.z = new ParticleSystem.MinMaxCurve(-vehicleScale * .04f, vehicleScale * .04f);

            var renderer = ps.GetComponent<ParticleSystemRenderer>();
            renderer.renderMode = ParticleSystemRenderMode.Stretch;
            renderer.lengthScale = 6f;
            renderer.velocityScale = .004f;
            renderer.shadowCastingMode = ShadowCastingMode.Off;
            renderer.receiveShadows = false;
            rainMat = CreateParticleMaterial(new Color(0.76f, 0.85f, 0.95f, 0.40f), 0.25f);
            renderer.sharedMaterial = rainMat;
            rainParticles = ps;
        }

        private void EnsureSnowParticles()
        {
            if (snowParticles) return;
            var go = new GameObject("WeatherSnow");
            go.transform.SetParent(transform, false);
            go.transform.position = bounds.center + Vector3.up * (vehicleScale * 1.45f);
            var ps = go.AddComponent<ParticleSystem>();
            var main = ps.main;
            main.loop = true;
            main.prewarm = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(4.2f, 6.2f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(0.05f, 0.15f);
            main.startSize = new ParticleSystem.MinMaxCurve(vehicleScale * 0.014f, vehicleScale * 0.032f);
            main.maxParticles = 260;
            main.startColor = Color.white;

            var emission = ps.emission;
            emission.rateOverTime = 75f;

            var shape = ps.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(vehicleScale * 3.4f, vehicleScale * 0.35f, vehicleScale * 3.4f);

            var velocity = ps.velocityOverLifetime;
            velocity.enabled = true;
            velocity.space = ParticleSystemSimulationSpace.World;
            velocity.x = new ParticleSystem.MinMaxCurve(-vehicleScale * 0.06f, vehicleScale * 0.08f);
            velocity.y = new ParticleSystem.MinMaxCurve(-vehicleScale * 0.36f, -vehicleScale * 0.22f);
            velocity.z = new ParticleSystem.MinMaxCurve(-vehicleScale * 0.05f, vehicleScale * 0.05f);

            var noise = ps.noise;
            noise.enabled = true;
            noise.strength = vehicleScale * 0.14f;
            noise.frequency = 0.45f;
            noise.scrollSpeed = 0.2f;

            var colOverLife = ps.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(Color.white, 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(1f, 0.15f), new GradientAlphaKey(1f, 0.8f), new GradientAlphaKey(0f, 1f) }
            );
            colOverLife.color = grad;

            var renderer = ps.GetComponent<ParticleSystemRenderer>();
            renderer.renderMode = ParticleSystemRenderMode.Billboard;
            renderer.shadowCastingMode = ShadowCastingMode.Off;
            renderer.receiveShadows = false;
            snowMat = CreateParticleMaterial(new Color(0.95f, 0.98f, 1.0f, 0.82f), 0.45f);
            renderer.sharedMaterial = snowMat;
            snowParticles = ps;
        }

        private void EnsureFogParticles()
        {
            if (fogParticles) return;
            var go = new GameObject("WeatherFog");
            go.transform.SetParent(transform, false);
            go.transform.position = new Vector3(bounds.center.x, bounds.min.y + vehicleScale * 0.28f, bounds.center.z);
            var ps = go.AddComponent<ParticleSystem>();
            var main = ps.main;
            main.loop = true;
            main.prewarm = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(6.0f, 9.5f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(0.02f, 0.06f);
            main.startSize = new ParticleSystem.MinMaxCurve(vehicleScale * 1.15f, vehicleScale * 1.85f);
            main.maxParticles = 24;
            main.startColor = Color.white;

            var emission = ps.emission;
            emission.rateOverTime = 4.5f;

            var shape = ps.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(vehicleScale * 3.8f, vehicleScale * 0.45f, vehicleScale * 3.8f);

            var velocity = ps.velocityOverLifetime;
            velocity.enabled = true;
            velocity.space = ParticleSystemSimulationSpace.World;
            velocity.x = new ParticleSystem.MinMaxCurve(vehicleScale * 0.06f, vehicleScale * 0.14f);
            velocity.y = new ParticleSystem.MinMaxCurve(-0.01f, 0.02f);
            velocity.z = new ParticleSystem.MinMaxCurve(-0.02f, 0.02f);

            var colOverLife = ps.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(Color.white, 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(1f, 0.35f), new GradientAlphaKey(1f, 0.65f), new GradientAlphaKey(0f, 1f) }
            );
            colOverLife.color = grad;

            var renderer = ps.GetComponent<ParticleSystemRenderer>();
            renderer.renderMode = ParticleSystemRenderMode.Billboard;
            renderer.shadowCastingMode = ShadowCastingMode.Off;
            renderer.receiveShadows = false;
            fogMat = CreateParticleMaterial(new Color(0.84f, 0.87f, 0.90f, 0.10f), 0.49f);
            renderer.sharedMaterial = fogMat;
            fogParticles = ps;
        }

        // Analytic HDR sky and two broad soft highlights. Generate once per theme+weather, never per drag.
        private Cubemap SkyReflection(float sunlight, float twilight, WeatherKind weather, Color fogColor, Vector3 direction)
        {
            const int n = 32;
            var map = new Cubemap(n, TextureFormat.RGBAHalf, true);
            var pixels = new Color[n*n];
            var horizon = Color.Lerp(Color.Lerp(new Color(.04f,.06f,.10f), new Color(.32f,.23f,.19f), twilight), new Color(.95f,.86f,.73f), sunlight);
            var sky = Color.Lerp(new Color(.025f,.045f,.11f), new Color(.13f,.35f,.66f), sunlight);
            var ground = Color.Lerp(new Color(.024f,.026f,.048f), new Color(.22f,.27f,.33f), sunlight);
            float overcast = weather switch
            {
                WeatherKind.Cloudy => 0.45f,
                WeatherKind.Rainy => 0.72f,
                WeatherKind.Snowy => 0.65f,
                WeatherKind.Foggy => 0.82f,
                _ => 0f
            };
            if (overcast > 0f)
            {
                horizon = Color.Lerp(horizon, fogColor, overcast);
                sky = Color.Lerp(sky, fogColor * (Mathf.Lerp(0.55f, 0.72f, sunlight)), overcast);
                ground = Color.Lerp(ground, fogColor * (Mathf.Lerp(0.35f, 0.52f, sunlight)), overcast * 0.7f);
            }
            var keyTint = new Color(.48f,.44f,.39f,0f) * (1f - overcast) * (.2f + sunlight);
            float highlightScale = Mathf.Lerp(.90f, .60f, overcast) * Mathf.Lerp(1.12f, 1f, sunlight);
            for (int face=0; face<6; face++)
            {
                for (int y=0; y<n; y++)
                for (int x=0; x<n; x++)
                {
                    float u = (x+.5f)*2/n-1, v = (y+.5f)*2/n-1;
                    var d = (face switch {
                        0 => new Vector3(1,-v,-u), 1 => new Vector3(-1,-v,u),
                        2 => new Vector3(u,1,v), 3 => new Vector3(u,-1,-v),
                        4 => new Vector3(u,-v,1), _ => new Vector3(-u,-v,-1)
                    }).normalized;
                    if (studio)
                    {
                        // Long overhead strips and side bounce cards reflected in the paint.
                        var neutral = Color.Lerp(new Color(.035f,.042f,.06f), new Color(.32f,.35f,.4f), sunlight);
                        float strip = Mathf.SmoothStep(0, 1, Mathf.InverseLerp(.14f,.035f,Mathf.Abs(Mathf.Abs(d.x)-.58f))) *
                            Mathf.Clamp01((d.y-.25f)*7f);
                        float rim = Mathf.Clamp01((Mathf.Abs(d.z)-.75f)*10f) * Mathf.Clamp01(1f-Mathf.Abs(d.y-.18f)*8f);
                        pixels[y*n+x] = neutral * (.36f + .64f*Mathf.Abs(d.y)) +
                            new Color(2.1f,2.25f,2.5f)*strip + new Color(1.5f,1.55f,1.65f)*rim;
                        continue;
                    }
                    var c = Color.Lerp(horizon, d.y < 0 ? ground : sky, Mathf.Abs(d.y)*3);
                    float band = Mathf.Exp(-100*(d.y-.45f)*(d.y-.45f))*Mathf.Pow(Mathf.Abs(d.x),4);
                    float elevation = d.y - 0.52f;
                    float softbox = Mathf.Exp(-15f * elevation * elevation) * Mathf.Max(0f, d.z * d.z);
                    float glint = Mathf.Pow(Mathf.Clamp01(Vector3.Dot(d, direction)), 48f);
                    pixels[y*n+x] = c + keyTint * glint + highlightScale * (new Color(.92f,1.05f,1.28f,0)*band
                        + new Color(.64f,.68f,.74f,0)*softbox*(Mathf.Lerp(.48f, 1f, sunlight)));
                }
                map.SetPixels(pixels, (CubemapFace)face);
            }
            map.Apply(true, true);
            return map;
        }

        private void ApplyAutomaticLights(Packet packet)
        {
            bool beams = packet.runningLights && packet.headlamps;
            bool fog = packet.runningLights && packet.fogLights;
            ConfigureBeam(lampLeft, beams, "_K5BeamLeft");
            ConfigureBeam(lampRight, beams, "_K5BeamRight");
            float running = packet.runningLights ? 1f : 0f;
            Shader.SetGlobalVector("_K5LampFront", new Vector4(beams ? 1f : 0f, running, fog ? 1f : 0f, 0f));
            Shader.SetGlobalVector("_K5LampRear", new Vector4(running, 0f, 0f, 0f));
            Shader.SetGlobalVector("_K5Indicators", Vector4.zero);
        }

        private void ConfigureBeam(Light lamp, bool enabledBeam, string uniform)
        {
            if (!lamp)
            {
                Shader.SetGlobalVector(uniform, Vector4.zero);
                return;
            }
            lamp.enabled = enabledBeam;
            var position = lamp.transform.position / vehicleScale;
            var direction = lamp.transform.forward;
            Shader.SetGlobalVector(uniform, new Vector4(position.x, position.z, direction.x, direction.z));
        }

        private static float ChinaHour()
        {
            var local = DateTime.UtcNow.AddHours(8);
            return local.Hour + local.Minute / 60f;
        }

        private void LateUpdate()
        {
            if (foldProgress != foldTarget)
            {
                foldProgress = Mathf.MoveTowards(foldProgress, foldTarget, Time.unscaledDeltaTime / .92f);
                RotateMirrors();
            }
            if (chinaClock && daylight.HasValue && currentWeather.HasValue && Time.unscaledTimeAsDouble >= nextClockCheck)
            {
                nextClockCheck = Time.unscaledTimeAsDouble + 5;
                SetEnvironment(daylight.Value, currentWeather.Value, ChinaHour() + 1f);
            }
            if (!vehicleCamera || (!studio && Shader.GetGlobalFloat("_K5Wetness") <= .01f))
            {
                ReleaseWetCamera();
                return;
            }
            if (!wetCamera)
            {
                var target = new RenderTexture(512, 896, 24, RenderTextureFormat.ARGBHalf);
                target.wrapMode = TextureWrapMode.Clamp;
                target.Create();
                wetCamera = new GameObject("Wet vehicle reflection").AddComponent<Camera>();
                wetCamera.depth = vehicleCamera.depth - 1;
                wetCamera.cullingMask = 1 << ReflectionLayer;
                wetCamera.clearFlags = CameraClearFlags.SolidColor;
                wetCamera.backgroundColor = Color.clear;
                wetCamera.targetTexture = target;
                wetCamera.useOcclusionCulling = false;
                wetCamera.GetUniversalAdditionalCameraData().renderShadows = false;
                Shader.SetGlobalTexture("_K5VehicleReflection", target);
            }
            var source = vehicleCamera.transform;
            var eye = source.position;
            eye.y = -eye.y - .0004f * vehicleScale;
            wetCamera.transform.SetPositionAndRotation(eye, Quaternion.LookRotation(
                Vector3.Reflect(source.forward, Vector3.up), -Vector3.Reflect(source.up, Vector3.up)));
            var projection = vehicleCamera.projectionMatrix;
            projection.m12 = -projection.m12;
            wetCamera.projectionMatrix = projection;
            Shader.SetGlobalMatrix("_K5MirrorVP", projection * wetCamera.worldToCameraMatrix);
        }

        private void ReleaseWetCamera()
        {
            if (!wetCamera) return;
            Shader.SetGlobalTexture("_K5VehicleReflection", Texture2D.blackTexture);
            wetCamera.enabled = false;
            var target = wetCamera.targetTexture;
            wetCamera.targetTexture = null;
            Destroy(target);
            Destroy(wetCamera.gameObject);
            wetCamera = null;
        }

        private void OnDestroy()
        {
            Shader.SetGlobalFloat("_K5Studio", 0f);
            foreach (var surface in surfaces.Values) Destroy(surface.instance);
            if (reflection) Destroy(reflection);
            if (reflectionSource) Destroy(reflectionSource);
            if (reflectionBlend) Destroy(reflectionBlend);
            if (rainMat) Destroy(rainMat);
            if (snowMat) Destroy(snowMat);
            if (fogMat) Destroy(fogMat);
        }

        private void FitCamera()
        {
            // The same absolute progress drives the camera in both gesture directions.
            // Fit a cylinder enclosing the car, independent of azimuth. A per-view
            // bounding-box fit would dolly in and out twice per revolution.
            var orbit = Quaternion.AngleAxis(cameraState.yaw * Mathf.Rad2Deg, Vector3.up);
            var homeDirection = new Vector3(.78f, .21f, -1f).normalized;
            var home = Quaternion.LookRotation(-homeDirection, Vector3.up);
            var overhead = Quaternion.LookRotation(Vector3.down, Vector3.back);
            var look = Quaternion.Slerp(orbit * home, overhead, pull);
            var direction = -(look * Vector3.forward);
            var vertical = Mathf.Tan(vehicleCamera.fieldOfView * Mathf.Deg2Rad * .5f);
            var screenAspect = vehicleCamera.pixelWidth / (float)Mathf.Max(1, vehicleCamera.pixelHeight);
            var slotAspect = Mathf.Max(.1f, screenAspect * carSlot.width / carSlot.height);
            var horizontal = vertical * slotAspect;
            var e = bounds.extents;
            float radius = Mathf.Sqrt(e.x * e.x + e.z * e.z);
            float pitchSin = homeDirection.y;
            float pitchCos = Mathf.Sqrt(1f - pitchSin * pitchSin);
            float invX = 1f / (.87f * horizontal);
            float invY = 1f / (.72f * vertical);
            float fitWidth = radius * Mathf.Sqrt(pitchCos * pitchCos + invX * invX) + e.y * pitchSin;
            float fitHeight = radius * (pitchCos + pitchSin * invY) + e.y * Mathf.Abs(pitchSin - pitchCos * invY);
            float orbitDistance = Mathf.Max(1f, Mathf.Max(fitWidth, fitHeight));
            float overheadDistance = e.y + Mathf.Max(e.x / (.87f * horizontal), e.z / (.80f * vertical));
            float zoom = Mathf.Lerp(Mathf.Clamp(cameraState.zoom, .65f, 2.5f), 1.39f, pull);
            float distance = Mathf.Lerp(orbitDistance, overheadDistance, pull) * 1.39f / zoom;
            vehicleCamera.transform.SetPositionAndRotation(bounds.center + direction * distance, look);

            // Expand the slot projection to the entire display without moving the car in screen space.
            var near = vehicleCamera.nearClipPlane;
            var frustumWidth = 2 * near * horizontal / carSlot.width;
            var frustumHeight = 2 * near * vertical / carSlot.height;
            var center = carSlot.center;
            // Pan shifts the lens only. A one-finger orbit never offsets the pivot.
            center.x += cameraState.panX * carSlot.width * (1f - pull);
            center.y -= cameraState.panY * carSlot.height * (1f - pull);
            vehicleCamera.projectionMatrix = Matrix4x4.Frustum(
                -frustumWidth * center.x, frustumWidth * (1 - center.x),
                -frustumHeight * center.y, frustumHeight * (1 - center.y),
                near, vehicleCamera.farClipPlane);
        }

        private static void Emit(string kind, int revision = 0, string detail = null)
        {
            var message = JsonUtility.ToJson(new Packet
                { version = ProtocolVersion, kind = kind, revision = revision, detail = detail });
#if UNITY_IOS && !UNITY_EDITOR
            SendToNative(message);
#else
            Debug.Log(message);
#endif
        }
    }
}
