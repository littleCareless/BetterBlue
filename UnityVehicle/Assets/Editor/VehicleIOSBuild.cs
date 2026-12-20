using System;
using System.IO;
using System.Linq;
using K5Garage.VehicleRendering;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;
using UnityEditor.Callbacks;
using UnityEditor.iOS.Xcode;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.SceneManagement;

namespace K5Garage.Editor
{
    public static class VehicleIOSBuild
    {
        private const string Generated = "Assets/Generated";
        private const string ScenePath = Generated + "/VehicleHome.unity";
        private const string PipelinePath = "Assets/Settings/VehicleURP.asset";

        public static void Export()
        {
            var output = Argument("-vehicleExportPath");
            if (EditorUserBuildSettings.activeBuildTarget != BuildTarget.iOS)
                throw new BuildFailedException("Start Unity with -buildTarget iOS and install iOS Build Support.");

            PlayerSettings.xcodeProjectType = XcodeProjectType.ObjectiveC;
            PlayerSettings.SetScriptingBackend(NamedBuildTarget.iOS, ScriptingImplementation.IL2CPP);
            PlayerSettings.SetUseDefaultGraphicsAPIs(BuildTarget.iOS, false);
            PlayerSettings.SetGraphicsAPIs(BuildTarget.iOS, new[] { GraphicsDeviceType.Metal });
            PlayerSettings.iOS.sdkVersion = iOSSdkVersion.DeviceSDK;
            PlayerSettings.iOS.targetOSVersionString = "26.0";
            PlayerSettings.colorSpace = ColorSpace.Linear;
            PlayerSettings.SplashScreen.show = false;

            PrepareScene(Path.GetFullPath(Argument("-vehicleModelPath")));
            var result = BuildPipeline.BuildPlayer(new BuildPlayerOptions
            {
                scenes = new[] { ScenePath },
                locationPathName = output,
                target = BuildTarget.iOS,
                options = BuildOptions.None
            });
            if (result.summary.result != BuildResult.Succeeded)
                throw new BuildFailedException($"Vehicle iOS export: {result.summary.result}");
        }

        private static void PrepareScene(string sourceModel)
        {
            if (!File.Exists(sourceModel)) throw new BuildFailedException($"Missing vehicle GLB: {sourceModel}");
            var generatedDirectory = Path.Combine(Application.dataPath, "Generated");
            Directory.CreateDirectory(generatedDirectory);
            AssetDatabase.Refresh(ImportAssetOptions.ForceSynchronousImport);
            var urp = AssetDatabase.LoadAssetAtPath<UniversalRenderPipelineAsset>(PipelinePath);
            if (!urp || !urp.supportsMainLightShadows || !urp.supportsSoftShadows)
                throw new BuildFailedException("The vehicle URP asset must enable main light shadows and soft shadows.");
            GraphicsSettings.defaultRenderPipeline = urp;
            QualitySettings.renderPipeline = urp;

            var assetPath = Generated + "/vehicle.glb";
            File.Copy(sourceModel, Path.Combine(generatedDirectory, "vehicle.glb"), true);
            AssetDatabase.ImportAsset(assetPath, ImportAssetOptions.ForceSynchronousImport | ImportAssetOptions.ForceUpdate);
            // glTFast can still create a usable mesh when its PNG decoder is missing.
            var textures = AssetDatabase.LoadAllAssetsAtPath(assetPath).OfType<Texture2D>().Count();
            Debug.Log($"K5 vehicle imported textures: {textures}");
            if (textures == 0)
                throw new BuildFailedException("Vehicle GLB has no imported textures. Check Image Conversion and glTFast.");
            var prefab = AssetDatabase.LoadAssetAtPath<GameObject>(assetPath);
            if (!prefab) throw new BuildFailedException("glTFast could not import the production vehicle GLB.");

            var scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
            var vehicle = (GameObject)PrefabUtility.InstantiatePrefab(prefab, scene);
            var geometry = vehicle.GetComponentsInChildren<Renderer>();
            if (geometry.Length == 0) throw new BuildFailedException("The production GLB contains no visible meshes.");
            var bounds = geometry[0].bounds;
            foreach (var part in geometry) bounds.Encapsulate(part.bounds);
            vehicle.transform.position = -new Vector3(bounds.center.x, bounds.min.y, bounds.center.z);
            Physics.SyncTransforms();
            var scale = Mathf.Max(bounds.size.x, bounds.size.z);
            if (scale <= 0.01f) throw new BuildFailedException("The vehicle geometry has invalid dimensions.");
            var finish = RequireShader("K5Garage/Vehicle Finish");
            foreach (var name in new[] { "primary", "glass.0", "glass.1" })
            {
                bool glass = name != "primary";
                var material = Asset(Generated + "/" + name + ".mat", () => new Material(finish));
                material.name = name;
                material.shader = finish;
                material.SetFloat("_Scale", scale);
                material.SetFloat("_Glass", glass ? 1 : 0);
                material.SetFloat("_WriteDepth", glass ? 0 : 1);
                material.SetFloat("_Dest", glass ? (int)UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha : 0);
                material.SetFloat("roughnessFactor", glass ? .19f : .34f);
                material.SetFloat("clearcoatRoughnessFactor", glass ? .19f : .185f);
                material.renderQueue = glass ? 3000 : 2000;
                material.SetShaderPassEnabled("ShadowCaster", !glass);
                material.SetShaderPassEnabled("DepthOnly", !glass);
                EditorUtility.SetDirty(material);
                int assigned = 0;
                foreach (var part in geometry)
                {
                    var slots = part.sharedMaterials;
                    if (!slots.Any(slot => slot && slot.name == name)) continue;
                    part.sharedMaterials = slots.Select(slot => slot && slot.name == name ? material : slot).ToArray();
                    assigned++;
                }
                Debug.Log($"Vehicle finish {name}: {assigned} renderers");
            }

            BindLamps(geometry);
            var sky = Asset(Generated + "/Twilight.mat", () => new Material(RequireShader("K5Garage/Vehicle Twilight")));
            RenderSettings.skybox = sky;
            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.ambientSkyColor = new Color(0.28f, 0.35f, 0.49f);
            RenderSettings.ambientEquatorColor = new Color(0.22f, 0.18f, 0.20f);
            RenderSettings.ambientGroundColor = new Color(0.10f, 0.11f, 0.15f);
            RenderSettings.reflectionIntensity = 0.55f;

            var groundShader = RequireShader("K5Garage/Vehicle Twilight Ground");
            var floorMaterial = Asset(Generated + "/Ground.mat", () => new Material(groundShader));
            floorMaterial.shader = groundShader;
            floorMaterial.SetFloat("_VehicleScale", scale);
            var contacts = vehicle.GetComponentsInChildren<MeshFilter>()
                .Where(part => part.name.Contains("_wheels.3_0"))
                .SelectMany(part => part.sharedMesh.vertices.Select(vertex => part.transform.TransformPoint(vertex)))
                .GroupBy(point => (point.x > 0, point.z > 0)).ToArray();
            if (contacts.Length != 4) throw new BuildFailedException("Expected four tire contact patches; check wheel mapping.");
            var contactX = Vector4.zero;
            var contactZ = Vector4.zero;
            for (int index = 0; index < contacts.Length; index++)
            {
                var bottom = contacts[index].Min(point => point.y);
                var tread = contacts[index].Where(point => point.y <= bottom + scale * 0.002f).ToArray();
                var patch = new Bounds(tread[0], Vector3.zero);
                foreach (var point in tread) patch.Encapsulate(point);
                Debug.Log($"Tire contact {index}: {patch.center:F4} extent {patch.size:F4}");
                contactX[index] = patch.center.x / scale;
                contactZ[index] = patch.center.z / scale;
            }
            floorMaterial.SetVector("_ContactX", contactX);
            floorMaterial.SetVector("_ContactZ", contactZ);
            EditorUtility.SetDirty(floorMaterial);
            var floor = GameObject.CreatePrimitive(PrimitiveType.Plane);
            floor.name = "Shadow receiving ground";
            floor.transform.localScale = Vector3.one * (scale * 9);
            floor.transform.position = Vector3.down * (0.0002f * scale);
            var receiver = floor.GetComponent<Renderer>();
            receiver.sharedMaterial = floorMaterial;
            receiver.shadowCastingMode = ShadowCastingMode.Off;
            receiver.receiveShadows = true;
            UnityEngine.Object.DestroyImmediate(floor.GetComponent<Collider>());

            var sun = CreateLight("Twilight key", LightType.Directional, new Color(1, 0.80f, 0.65f), 0.88f);
            sun.transform.rotation = Quaternion.Euler(43, -50, 0);
            sun.shadows = LightShadows.Soft;
            RenderSettings.sun = sun;
            var fill = CreateLight("Cool fill", LightType.Directional, new Color(0.64f, 0.77f, 1), 0.36f);
            fill.transform.rotation = Quaternion.Euler(25, 113, 0);

            // One camera renders the visible environment and the car into the same full-screen surface.
            var camera = new GameObject("Vehicle camera").AddComponent<Camera>();
            camera.fieldOfView = 40;
            camera.nearClipPlane = scale * 0.015f;
            camera.farClipPlane = scale * 120;
            camera.clearFlags = CameraClearFlags.Skybox;
            camera.allowHDR = true;
            camera.GetUniversalAdditionalCameraData().renderPostProcessing = true;
            var volume = new GameObject("Vehicle photography").AddComponent<Volume>();
            volume.isGlobal = true;
            var profile = Asset(Generated + "/Photography.asset", () => ScriptableObject.CreateInstance<VolumeProfile>());
            Override<Tonemapping>(profile).mode.Override(TonemappingMode.Neutral);
            var bloom = Override<Bloom>(profile);
            bloom.threshold.Override(1.15f);
            bloom.intensity.Override(.075f);
            var grade = Override<ColorAdjustments>(profile);
            grade.saturation.Override(-3f);
            grade.postExposure.Override(-.04f);
            grade.contrast.Override(3f);
            foreach (var component in profile.components) EditorUtility.SetDirty(component);
            EditorUtility.SetDirty(profile);
            volume.sharedProfile = profile;
            CreateTerrain(scale);

            var left = ModelLamp(vehicle, "left front light", scale);
            var right = ModelLamp(vehicle, "right front light", scale);
            var particleShader = RequireShader("K5Garage/Vehicle Weather Particle");
            var weatherParticleMaterial = Asset(Generated + "/WeatherParticle.mat", () => new Material(particleShader));
            weatherParticleMaterial.shader = particleShader;
            EditorUtility.SetDirty(weatherParticleMaterial);
            var bridge = new GameObject("VehicleRenderBridge").AddComponent<VehicleRenderBridge>();
            bridge.Configure(camera, vehicle.transform, left, right, sun, fill, weatherParticleMaterial);
            bridge.ConfigureMirrors(RigMirror(vehicle, "door_lf"), RigMirror(vehicle, "door_rf"));
            if (!EditorSceneManager.SaveScene(scene, ScenePath))
                throw new BuildFailedException("Could not save the production vehicle scene.");
            EditorBuildSettings.scenes = new[] { new EditorBuildSettingsScene(ScenePath, true) };
            AssetDatabase.SaveAssets();
        }

        private static Transform RigMirror(GameObject vehicle, string door)
        {
            var filters = vehicle.GetComponentsInChildren<MeshFilter>();
            MeshFilter Find(string suffix) => filters.Single(filter => filter.name == door + "_" + suffix);
            var glass = Find("mirror_inside.0_0");
            var lens = glass.GetComponent<Renderer>().bounds;
            var side = Mathf.Sign(lens.center.x);
            var hinge = new GameObject(door + "_mirror_hinge").transform;
            hinge.SetParent(vehicle.transform, false);
            hinge.position = new Vector3(side * (Mathf.Abs(lens.center.x) - lens.extents.x + .034f),
                lens.min.y, lens.center.z - .083f);
            foreach (var filter in new[] { glass, Find("primary_0"), Find("movsteer_1.0.1_0") })
            {
                var source = filter.GetComponent<MeshRenderer>();
                var mesh = UnityEngine.Object.Instantiate(filter.sharedMesh);
                var points = mesh.vertices.Select(filter.transform.TransformPoint).ToArray();
                var moving = MirrorIsland(mesh.triangles, points, side);
                var weights = new BoneWeight[points.Length];
                int movingCount = 0;
                for (int index = 0; index < points.Length; index++)
                {
                    float amount = filter == glass || moving[index] ? 1f : 0f;
                    if (amount > 0 && filter.name.Contains("movsteer"))
                    {
                        float outer = side * (points[index].x - hinge.position.x);
                        float rear = points[index].z - hinge.position.z;
                        amount = Mathf.SmoothStep(0, 1, Mathf.InverseLerp(-.073f, -.018f, outer + .42f * rear));
                    }
                    if (amount > .5f) movingCount++;
                    weights[index] = new BoneWeight { boneIndex0 = 0, weight0 = 1f - amount, boneIndex1 = 1, weight1 = amount };
                }
                if (movingCount == 0 || (filter != glass && movingCount >= points.Length / 2))
                    throw new BuildFailedException("Unexpected mirror segmentation: " + filter.name);
                mesh.bindposes = new[] { Matrix4x4.identity, hinge.worldToLocalMatrix * filter.transform.localToWorldMatrix };
                mesh.boneWeights = weights;
                string path = Generated + "/Rig-" + filter.name + ".asset";
                var saved = AssetDatabase.LoadAssetAtPath<Mesh>(path);
                if (!saved) AssetDatabase.CreateAsset(mesh, path);
                else
                {
                    EditorUtility.CopySerialized(mesh, saved);
                    UnityEngine.Object.DestroyImmediate(mesh);
                    mesh = saved;
                    EditorUtility.SetDirty(saved);
                }
                var animated = new GameObject(filter.name + "_rig").AddComponent<SkinnedMeshRenderer>();
                animated.transform.SetParent(filter.transform, false);
                animated.rootBone = filter.transform;
                animated.bones = new[] { filter.transform, hinge };
                animated.sharedMesh = mesh;
                animated.sharedMaterials = source.sharedMaterials;
                animated.localBounds = mesh.bounds;
                animated.updateWhenOffscreen = true;
                source.enabled = false;
                Debug.Log($"Mirror rig {filter.name}: {movingCount}/{points.Length}, pivot {hinge.position:F3}");
            }
            return hinge;
        }

        private static bool[] MirrorIsland(int[] triangles, Vector3[] points, float side)
        {
            var roots = Enumerable.Range(0, points.Length).ToArray();
            int Root(int index)
            {
                while (roots[index] != index)
                {
                    roots[index] = roots[roots[index]];
                    index = roots[index];
                }
                return index;
            }
            var seams = new System.Collections.Generic.Dictionary<Vector3Int, int>();
            int outermost = 0;
            for (int index = 0; index < points.Length; index++)
            {
                var key = Vector3Int.RoundToInt(points[index] * 100000f);
                if (seams.TryGetValue(key, out int match)) roots[index] = match;
                else seams.Add(key, index);
                if (side * points[index].x > side * points[outermost].x) outermost = index;
            }
            for (int index = 0; index < triangles.Length; index += 3)
            {
                int root = Root(triangles[index]);
                roots[Root(triangles[index + 1])] = root;
                roots[Root(triangles[index + 2])] = root;
            }
            int island = Root(outermost);
            return Enumerable.Range(0, points.Length).Select(index => Root(index) == island).ToArray();
        }

        private static T Override<T>(VolumeProfile profile) where T : VolumeComponent
        {
            if (profile.TryGet<T>(out var existing)) return existing;
            var component = profile.Add<T>();
            AssetDatabase.AddObjectToAsset(component, profile);
            return component;
        }

        private static void CreateTerrain(float scale)
        {
            const int segments = 512, rows = 42;
            var mesh = Asset(Generated + "/Highlands.asset", () => new Mesh());
            mesh.Clear();
            var vertices = new Vector3[segments * rows];
            var triangles = new int[segments * (rows - 1) * 6];
            int cursor = 0;
            for (int row = 0; row < rows; row++)
            for (int column = 0; column < segments; column++)
            {
                float angle = column * (Mathf.PI * 2 / segments);
                float radius = 13f + row * 1.55f;
                var point = new Vector3(Mathf.Cos(angle), 0, Mathf.Sin(angle)) * radius;
                float Noise(float frequency) => Mathf.PerlinNoise(122 + point.x * frequency, 51 + point.z * frequency);
                float relief = .58f * Noise(.077f) + .28f * Noise(.19f) + .14f * Noise(.56f);
                point.y = Mathf.Max(0, relief - .28f) * (radius - 13) * .19f - .09f;
                int vertex = row * segments + column;
                vertices[vertex] = point * scale;
                if (row == 0) continue;
                int next = row * segments + (column + 1) % segments;
                triangles[cursor++] = vertex - segments;
                triangles[cursor++] = next - segments;
                triangles[cursor++] = vertex;
                triangles[cursor++] = vertex;
                triangles[cursor++] = next - segments;
                triangles[cursor++] = next;
            }
            mesh.vertices = vertices;
            mesh.triangles = triangles;
            mesh.RecalculateNormals();
            mesh.RecalculateBounds();
            EditorUtility.SetDirty(mesh);
            var terrain = new GameObject("Distant highlands");
            terrain.AddComponent<MeshFilter>().sharedMesh = mesh;
            var renderer = terrain.AddComponent<MeshRenderer>();
            renderer.shadowCastingMode = ShadowCastingMode.Off;
            var material = Asset(Generated + "/Highlands.mat", () => new Material(RequireShader("K5Garage/Vehicle Highlands")));
            material.SetFloat("_Scale", scale);
            EditorUtility.SetDirty(material);
            renderer.sharedMaterial = material;
        }

        private static void BindLamps(Renderer[] geometry)
        {
            var shader = RequireShader("K5Garage/Vehicle Optics");
            foreach (var part in geometry)
            {
                var original = part.sharedMaterial;
                if (!original || part.sharedMaterials.Length != 1) continue;
                int channel = original.name switch {
                    "left_front_light" or "right_front_light" => 1,
                    "left_rear_light" or "right_rear_light" => 2,
                    "indicator_lf" or "indicator_lr" => 3,
                    "indicator_rf" or "indicator_rr" => 4,
                    "breaklight_l" => 5,
                    "revlight_L" => 6,
                    "foglight_l" or "foglight_r" => 7,
                    "tembus_red.0" when part.name.StartsWith("tembus_depan_ok") => 8,
                    "tembus_red.0" when part.name.StartsWith("tembus_boot_ok") || part.name.StartsWith("tembus_belakang") => 9,
                    _ => 0
                };
                if (channel == 0) continue;
                var bounds = part.bounds;
                var optic = Asset(Generated + "/Optic-" + part.name.Replace('/', '-') + ".mat", () => new Material(shader));
                optic.shader = shader;
                optic.SetFloat("_Channel", channel);
                optic.SetVector("_Center", bounds.center);
                optic.SetVector("_Size", bounds.size);
                EditorUtility.SetDirty(optic);
                part.sharedMaterials = new[] { original, optic };
                Debug.Log($"Vehicle optic {original.name}: {part.name}");
            }
        }

        private static Light ModelLamp(GameObject vehicle, string marker, float scale)
        {
            var lens = vehicle.GetComponentsInChildren<Renderer>().FirstOrDefault(r =>
                r.name.Contains(marker, StringComparison.OrdinalIgnoreCase));
            if (!lens) return null;
            var lamp = CreateLight(marker + " preview", LightType.Spot, new Color(0.78f, 0.87f, 1), 4f);
            var center = lens.bounds.center;
            var forward = new Vector3(Mathf.Sign(center.x) * .06f, 0, Mathf.Sign(center.z)).normalized;
            lamp.transform.SetPositionAndRotation(center + forward * scale * 0.025f,
                Quaternion.LookRotation(forward + Vector3.down * 0.12f));
            lamp.range = scale * 1.5f;
            lamp.spotAngle = 46;
            lamp.innerSpotAngle = 21;
            lamp.enabled = false;
            return lamp;
        }

        private static Light CreateLight(string name, LightType type, Color color, float intensity)
        {
            var light = new GameObject(name).AddComponent<Light>();
            light.type = type;
            light.color = color;
            light.intensity = intensity;
            return light;
        }

        private static T Asset<T>(string path, Func<T> create) where T : UnityEngine.Object
        {
            var asset = AssetDatabase.LoadAssetAtPath<T>(path);
            if (asset) return asset;
            asset = create();
            AssetDatabase.CreateAsset(asset, path);
            return asset;
        }

        private static Shader RequireShader(string name) => Shader.Find(name) ??
            throw new BuildFailedException($"No shader found: {name}");

        private static string Argument(string name)
        {
            var args = Environment.GetCommandLineArgs();
            var index = Array.IndexOf(args, name);
            if (index < 0 || index + 1 >= args.Length) throw new BuildFailedException($"Missing {name}");
            return args[index + 1];
        }

        [PostProcessBuild(20)]
        public static void ConfigureLibrary(BuildTarget target, string output)
        {
            if (target != BuildTarget.iOS) return;
            var path = PBXProject.GetPBXProjectPath(output);
            var project = new PBXProject();
            project.ReadFromFile(path);
            var data = project.FindFileGuidByProjectPath("Data");
            var framework = project.GetUnityFrameworkTargetGuid();
            if (string.IsNullOrEmpty(data) || string.IsNullOrEmpty(framework))
                throw new BuildFailedException("Unity Objective-C export is missing its Data or UnityFramework target.");
            project.RemoveFileFromBuild(project.GetUnityMainTargetGuid(), data);
            project.RemoveFileFromBuild(framework, data);
            project.AddFileToBuild(framework, data);
            project.WriteToFile(path);
        }
    }
}
