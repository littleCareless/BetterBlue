# 中国区品牌与证书固定

CODEX_IOS_PINNING_AND_BRANDING.md:5–28 列出 15 个名称。实际公钥摘要取自本地 UVO.app/pinning.plist。使用系统 ATS 的 NSPinnedDomains，保留系统证书及主机名校验。BetterBlue/Info.plist:17–80、Widget/Info.plist、BetterBlueWatch-Watch-App-Info.plist 和 WatchWidget/Info.plist 采用同一策略。

| 主机 | 主应用行 | 生产或测试链核对 |
|---|---|---|
| prd.cn-ccapi.kia.com | 21 | 中间 CA 匹配 20260428_Chain_RootCA_Bundle.crt |
| nccw.hyundaibluelink.com.cn | 31 | 中间 CA 匹配 Sectigo RSA Organization Validation Secure Server CA |
| oaas-k.hmgmobility.com.cn | 41 | 叶公钥匹配 hmgmobility.com.cn_ca.crt SPKI EXP20270215 |
| uars-k.hmgmobility.com.cn | 55 | 同上，第二个 hmgmobility.com.cn.key 摘要为原包备用候选 |
| api-ccs-map-stg.apolloxcloud.com | 69 | 测试主机叶公钥与同名摘要一致 |

以上用 OpenSSL SNI、主机名及证书链校验，逐张取 DER SPKI 的 SHA-256 比对。CA 固定允许同 CA 签发的同主机新证书。需在证书轮换前复核，尤其是 EXP20270215。原厂生产起亚旧叶不匹配。两个 star 主机握手未成功，未推测通配域。15 项中还有测试环境、无明确域名的百度和开发证书、通用根及一个空字节串的 SHA-256。未把这些值加入所有域的信任集合。未完成 15 项一一绑定，亦未实测 Apple 系统选链。

CODEX_IOS_PINNING_AND_BRANDING.md:30–37 与 UVOInfo.plist、BluelinkInfo.plist 对应 BetterBlue/ChinaBrandProfile.swift:4–29、BetterBlue/Views/AccountInfoView.swift:72、BetterBlue/Info.plist:81–122。两品牌包含 kd923042601.*、kd923042603.* 和各自的 Viewer、分享入口，另注册 wxb158bd581363c75f。BetterBlue/BetterBlueApp.swift:283–290 将这些入口仅用于打开应用，外部参数不能切换登录或发控车请求。官方应用共存时同名 scheme 的系统分发不确定。未新增现代后台、微信授权交换或桌面名称切换。

## 2026-12-15 从 5.06 IPA 复核

从本机 Kia Connect 5.06.ipa 的 Payload/UVO.app/pinning.plist 读取 15 个名称和摘要。四个目标共用 5 个不同 SPKI 摘要，分配到 5 个主机。使用 OpenSSL 带 SNI、主机名校验、系统 CA 文件和证书链校验，逐张提取公钥 DER 后计算 SHA-256。前表五个主机均命中，实际命中 4 个不同摘要。两个账户主机使用同一叶公钥，另一条 hmgmobility.com.cn.key 作为备用，本次未命中。OpenSSL 观测不能证明 iOS 在所有网络中都选择同一条链。

| 其余原包项 | 处理依据 |
|---|---|
| prd_cn-ccapi_kia_com_PEM(Apache) | 当前起亚生产链未命中，现用匹配的中间 CA |
| hmgmobility_com_cn_pro_server_2025_04_14 | 两个账户主机当前链未命中，已固定匹配的叶公钥 |
| star_hyundaibluelink_com_cn_NginX_cert_20250310 | 字面 star 主机握手 EOF，NCCW 链未命中该摘要，无法据名称推定整个域 |
| star_hyundai_com_cn_PEM(Apache)_20250109 | 字面 star 主机握手 EOF，缺少对应真实子域的证据 |
| Baidu Compliance SSL SPKI | 仅有用途名称，不能推定具体主机 |
| AlphaSSL CA - OBIGO Dev Image Server | 开发用途，未确认生产主机 |
| 20260428_stg_cn-ccapi_hyundai_com_cert.pem | 现代测试域 stg.cn-ccapi.hyundai.com 实测链未命中 |
| stg_cn-ccapi_hyundai_com_PEM(Apache) | 同上，不作为起亚生产备用 |
| stg_cn-ccapi_hyundai_com_chain_PFX | 摘要等于 SHA-256 空输入，不能当证书公钥使用 |
| USERTrust RSA Certification Authority | 在起亚、NCCW 和两个账户主机的链中出现，作为备用会允许更广的签发链 |

### 复核新构建

在 BetterBlue 工程目录执行。使用系统默认 DerivedData，保留单一输出位置。以下步骤不安装设备。可在最后一行追加 --source-pins 和从原包提取的 plist 路径。

```sh
set -eo pipefail
run="$(mktemp -d)"
touch "$run/start"
xcodebuild -project BetterBlue.xcodeproj -scheme BetterBlue -configuration Debug -destination 'generic/platform=iOS' -disableAutomaticPackageResolution -skipPackageUpdates CODE_SIGNING_ALLOWED=NO COMPILATION_CACHE_ENABLE_CACHING=NO clean build | tee "$run/build.log"
python3 Scripts/verify-current-build.py "$run/start" "$run/build.log"
```
