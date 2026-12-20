# 2026-12-13 决策

复核本机 glTFast 的 UniveralRPMaterialGenerator 与 ShaderGraphMaterialGenerator，确认支持 KHR_materials_clearcoat，优先走已有 URP Shader Graph，避免新增平行渲染器。沿用原有缓存 Cubemap，不加每帧探针或第二相机。原生主题仍决定日夜，不覆盖用户外观选择。
