# 声笺离线转写 · 最终用户协议及服务政策

> 服务提供者：肖天彤　·　适用版本：0.2.0（100011）　·　生效日期：2026 年 12 月 31 日

> 本协议适用于服务提供者发布的声笺离线转写官方应用市场版本，以及服务提供者在本项目 GitHub 仓库发布的未修改官方构建。请在使用前仔细阅读，特别是与授权、责任限制、第三方许可和争议解决有关的条款。如不同意本协议，请停止使用。

## 1. 服务和费用

声笺离线转写（下称“声笺”）是运行在 HarmonyOS 平板和电脑（PC/2in1）上的本地工具，提供音视频离线转写、回听、校对和 TXT/SRT 导出。声笺永久免费，不含广告、订阅或应用内购买，无须注册声笺账号。使用系统浏览器、系统服务、下载模型或访问外部网站时，网络运营商可能按你的资费方案收费。

应用市场版本首次启动时，由华为系统展示标准化的隐私声明与用户协议弹窗，并由系统记录你的选择；应用内可再次查看当前托管的协议。应用本身不自行设计或重复弹出协议弹窗。

## 2. 文件、模型与结果

请只处理你有权使用的内容。录音中可能包含他人声音、身份信息或保密内容，请在需要时取得相关人员同意和必要授权。未成年人请在监护人指导下使用；不满十四周岁的用户应先征得监护人同意。

转写在本机运行。安装包内置 SenseVoiceSmall 与 Parakeet V2；其他兼容模型（Whisper Base、Whisper Small、Parakeet Ultra、FireRedASR2 CTC、Qwen3-ASR 0.6B）由你在系统浏览器访问本项目 GitHub Releases 下载，解压后从本地导入。应用不会自动联网下载模型，也不通过应用市场按需分发。导入时，请在「模型与设备 → 模型中心」选择「从本地导入离线模型包」，再选择一个或多个 `.sjmodel` 文件；不同设备的兼容性、存储空间和可用模型可能不同。仅支持内置清单中的模型是兼容性和完整性要求，不限制你依据相应许可另行使用、修改或分享模型的权利。

识别结果可能出现错字、遗漏、说话内容混淆或时间偏差。请对照原始音视频校对，尤其是姓名、数字、专业术语和重要记录。服务提供者不因你使用声笺而取得你对原件或结果依法享有的权利，也不对识别结果的准确性或特定用途适用性作出保证；法律规定不得排除或限制的责任不受本条影响。

## 3. 保存、停止和备份

任务与字幕保存在你的设备本机。默认另存所选音轨的本地回听副本；你可以在「模型与设备 → 导入音频」调整保存方式。选择“仅临时访问”不会另存音轨，但仍保存任务和字幕；选择“转写后删除”时，暂停、中断或失败可能保留音轨以便续转。你可以暂停转写、移除回听副本或在任务停止后删除任务。

请在删除任务、清除应用数据、卸载或更换设备前导出重要结果。应用外的文件、备份和同步副本需要另行管理。开发者没有你的本地任务副本，无法从服务器代为恢复。个人信息处理及权利行使方式另见[隐私政策](https://qiorz.github.io/Scribe-HarmonyOS/privacy-policy.html)及华为应用市场系统中托管的隐私声明。

## 4. 软件和第三方许可

声笺原创代码采用 MIT 许可。第三方运行库、模型、词表和其他材料保留各自许可，并不因此统一改用 MIT。你可在「模型与设备 → 模型来源与第三方许可」查阅来源、变更说明和相应许可；完整声明见 [NOTICE.md](https://github.com/qiorz/Scribe-HarmonyOS/blob/main/NOTICE.md)。原作者及相关机构不因被列名而为本应用背书。

本协议不限制适用的开源及开放内容许可授予的权利，包括按 CC BY 4.0 规定署名、说明修改和保留许可后分享、改编相关材料的权利。对于使用 LGPL 的 FFmpeg 部分，允许为自用修改、替换和重新链接，以及为调试这些修改进行逆向工程。相应材料的使用条件以各自许可为准。

## 5. 维护、投诉和权益

发现功能问题、需要帮助或提出投诉，可通过下方邮箱或 GitHub Issues 联系。建议提供应用版本、设备类型、可复现步骤和已脱敏的提示信息；请勿发送私人录音、字幕、密码、证件或未脱敏日志。涉及个人信息的请求请按隐私政策所列方式提出。

如服务发生影响用户权益的重要变化，服务提供者将依法提前告知，必要时另行征求同意。停止使用声笺不影响你依适用许可已经取得的权利。本协议不排除或限制法律规定不得排除或限制的消费者权益或服务提供者责任。发生争议时，可先联系服务提供者协商，也可依法向有关机构投诉或向有管辖权的人民法院提起诉讼。

## 6. 协议变更与生效

本协议自 2026 年 12 月 31 日起生效。随着功能或法律要求变化，服务提供者可能更新本协议；更新后的协议将在本页面发布，并在依法需要时通过应用内或系统弹窗另行提示。继续使用更新后的版本即表示接受更新后的协议；如不同意，请停止使用并删除应用。

## 7. 联系方式

- 客服与隐私联系邮箱：[2038148424@qq.com](mailto:2038148424@qq.com)
- 公开问题反馈：[GitHub Issues](https://github.com/qiorz/Scribe-HarmonyOS/issues)

请勿在公开工单中提交录音、字幕、真实姓名、联系方式、文件路径、密钥或未脱敏日志。

## 附：声笺原创代码 MIT 许可

```
MIT License

Copyright (c) 2026 qiorz

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
