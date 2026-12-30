# AppGallery Kit 按需模型：隔离构建与检查

仅供本机调试或生成**未签名、未发布的候选包**。脚本不下载模型、不运行构建器、不读写证书或密钥文件、不访问平板、不上传。不要把包含调试签名、设备授权或模型权重的产物公开分享。

## 生成

在 `scribe` 根目录用 Windows PowerShell 7、Python 3.11+、当前 DevEco Studio 执行。按工程说明先准备 Base、原生依赖、`dist/models/<kind>.sjmodel` 与 `entry/src/main/cpp/packs.inc`。选用**新的、可信的、工程外的英文短路径**，不要复用日常签名工程。下例默认只构建 Debug。

```powershell
$stage = 'D:\ScribeMarketDebug'
$models = @('small', 'parakeet-v2')
$mode = 'debug'
$flags = @()
./scripts/build.ps1 -Stage $stage -Init -SyncOnly
if ($LASTEXITCODE) { throw "sync failed" }
python -B scripts/store/modules.py $stage --models @models @flags
if ($LASTEXITCODE) { throw "generation failed" }
```

- **未签名 Release 候选**：仅在开发者已逐一核对模型来源、再分发许可、署名和变更说明后，将上面变量改为单独的新 `$stage`、`$mode = 'release'`、`$flags = @('--release-candidate', '--ack-licenses')`。仅接受 `small`、`parakeet-v2`、`sensevoice` 的非空子集；拒绝带签名配置或已切成 Debug 的暂存。参数仅代表确认，不授予权利或允许发布。
- Debug 只保留暂存的 debug 构建模式，保留已有签名配置值。无签名可以检查打包结果，但不能据此声称安装成功。配置文件须为工程模板使用的严格 JSON（虽然后缀为 json5），不支持的格式将拒绝而非猜测改写。不要并发编辑或构建。
- 后续同步去掉 `-Init`。**每次同步后都要重跑生成器**：同步会用空的源清单覆盖暂存清单。生成器要求 `.scribe-stage` 指向本工程，且 AppScope、entry 的清单及模型索引与工程一致；不接受重解析路径。请不要将不可信目录当作暂存。
- 按固定长度和 SHA-256 核验，再复制到 `m_<去掉连字符的 kind>/src/main/resources/rawfile/model.sjmodel`。每个模块是 tablet `feature`，`deliveryWithInstall=false`、`installationFree=false`；无独立 Ability。只在暂存注册本次所选模块并写 `entry/src/main/ets/core/MarketCatalog.ets`。Base 仍只在 entry。重新运行会检查原副本，不会递归删除旧目录；取消选择仅移除注册。模型换版、校验失败、构建中断或切换用途时使用新暂存，避免脏产物。

## 构建并验包

```powershell
$ide = if ($env:DEVECO_HOME) { $env:DEVECO_HOME } else { 'C:\Program Files\Huawei\DevEco Studio' }
$env:DEVECO_SDK_HOME = "$ide\sdk"
$env:JAVA_HOME = "$ide\jbr"
$env:Path = "$ide\tools\node;$ide\tools\ohpm\bin;$env:JAVA_HOME\bin;$env:Path"
$hv = "$ide\tools\hvigor\bin\hvigorw.js"
Push-Location $stage
try {
    & "$ide\tools\ohpm\bin\ohpm.bat" install
    if ($LASTEXITCODE) { throw "ohpm failed" }
    node $hv --mode project -p product=default -p "buildMode=$mode" assembleApp --no-daemon
    if ($LASTEXITCODE) { throw "assembleApp failed" }
    $apps = @(Get-ChildItem build/outputs/default -Recurse -Filter *.app)
    if ($apps.Count -ne 1) { throw "Expected one APP in a fresh stage" }
} finally { Pop-Location }
python -B scripts/store/modules.py $stage --models @models @flags --verify-app $apps[0].FullName
if ($LASTEXITCODE) { throw "APP verification failed" }
```

`assembleHap` 只编译模块，工程级 [assembleApp](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hvigor-compilation-options-customizing-sample) 才生成含所有模块的 APP。按[发布准备工作](https://developer.huawei.com/consumer/cn/doc/app/agc-help-release-app-prepare-0000002306311921)，APP 整包和单个平板 HAP 均不得超过 **4 GB**，按需分发不豁免整包限制。只读验包按保守的 4,000,000,000 字节核查实际包大小，检查内层 HAP 名单、类型、随装标志、模型唯一性、长度、SHA-256 和 ZIP_STORED。`getRawFd` 需直接寻址，不能用压缩的权重；仅外层 APP 压缩不影响。验包不代替许可、签名、安装或应用市场审核。

## 本地调试与边界

按华为[接入调试功能](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/store-moduleinstall-arkts#接入调试功能)，无需上架即可验证：由获授权人员使用同一调试签名构建模块，只安装 entry；开启开发者模式，通过 DevEco 文件浏览器在应用 el2 数据目录下创建 `cache/moduleinstall/m_small/`，将可读写的调试模块放成 `m_small.hap`（官方示例使用 HSP）。应用仍按正常名称请求 `m_small`，成功后对应目录下文件自动删除。请另外实测下载事件、取消、重试、`getRawFd`、校验与识别。预装所有 HAP 只能测试已安装分支，不代表按需下载成功。

[moduleInstallManager](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/store-moduleinstallmanager) 和 SDK `@hms.core.appgalleryservice.moduleInstallManager.d.ts` 中 `-9` 表示缺少调试文件，`-10` 是单次请求所有调试文件合计超过 **8 GB**，与上架容量不同。正式在线按需分发需要应用市场侧支持；不提供任何签名、上传、发布或外部托管步骤。
