# 声笺媒体后端

## Windows 构建

在 scribe 根目录执行（PowerShell）：

```powershell
$env:OHOS_NATIVE = "D:/ohosndk" # 指向无空格的 DevEco OpenHarmony native SDK 路径
& C:/msys64/usr/bin/bash.exe scripts/media/build.sh
```

使用 Windows MSYS2 的 Bash、awk、tar、bzip2、curl、make、gcc 与 DevEco 自带 LLVM。仅生成 arm64-v8a。若要离线构建，指定 `FFMPEG_ARCHIVE` 为已下载官方压缩包的 MSYS 绝对路径；优先使用 `.cache/media/` 下已有同名包。脚本在解压前校验 SHA-256，采用独立构建目录，输出在 `entry/src/main/cpp/media/ffmpeg/`。主工程通过 `add_subdirectory(media)`、链接 `scribe_media` 引入。

- [FFmpeg 8.0.2 官方源码包](https://ffmpeg.org/releases/ffmpeg-8.0.2.tar.bz2)，SHA-256 `2a8b8840c0bc78f5ed1576f98eba7df00c05f87fd6d07fad16efcd9333016edf`。
- 未修改 FFmpeg 源码。LGPL 2.1 或更高版本，禁用 GPL、nonfree、version3、网络和所有 URL 协议。使用自定义 AVIO 对调用方可定位 fd 执行 pread，拒绝打开外部引用。
- 发布含静态链接 FFmpeg 的应用前，随包提供版权和许可证通知、对应库源码与构建说明，并按 LGPL 第 6 条提供足以用修改版库重新链接应用的目标文件或其他合规方式；不得限制为调试此类修改进行的逆向工程。仅保留构建脚本不能替代这些义务。许可原文在 `ffmpeg/COPYING.LGPLv2.1`。

## 主机回归测试

完成上述构建后，在同一根目录执行（需 Python 3 与 MSYS2 g++）：

```powershell
python -B scripts/media/fixtures.py
& C:/msys64/usr/bin/bash.exe scripts/media/smoke.sh
```

用相同源码在本机另编最小测试库，不执行 ARM64 二进制。生成的 WebM/Opus、双音轨 MKV、44.1 kHz 立体声 WAV 用于验证音轨标签、起点、样本数与幅度、取消、错误路径及 fd 游标不变。仓库不附音视频语料。如已另行准备完整的 fixtures，测试会读取两种双音轨容器、M4A、WebM、Ogg、Opus 和无音轨 MP4，检查英语轨位置、指定时间的一秒采样、非零能量和文件描述符位置。

0.1.7 起主机回归还会选择双音轨样本的非默认轨道，在唯一临时目录生成 16 kHz 单声道 WAV，验证轨号 0、时长、全段与 2345 ms 续读样点、原文件游标、错误后的部分文件清理及拒绝覆盖。不是平板文件授权实测。
