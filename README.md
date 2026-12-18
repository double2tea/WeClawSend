<p align="center">
  <img src="Resources/brand-mark-1024.png" width="104" alt="WeClaw Send 图标">
</p>

<h1 align="center">WeClaw Send</h1>

<p align="center"><strong>把 Mac、Premiere、Final Cut Pro 和 DaVinci 的文件直接发到微信。</strong></p>

<p align="center">原生 macOS 菜单栏应用 · 微信扫码登录 · 本机收件</p>

<p align="center">
  <a href="https://github.com/double2tea/WeClawSend/releases">下载当前稳定版</a> ·
  <a href="https://weclaw-send.pages.dev/">官方网站</a> ·
  <a href="docs/使用说明.md">使用说明</a> ·
  <a href="docs/INTEGRATION.md">本地接口</a>
</p>

> **发布状态：** 3.0.0（build 77）因界面回归暂停分发，当前稳定下载为 [2.6.2](https://github.com/double2tea/WeClawSend/releases/tag/v2.6.2)。2.6.2 不含微信收件箱和本机 MCP；依赖这两项的用户不建议直接降级。以下说明对应仓库中的 3.0 源码。
>
> **3.0.0 的改动**：微信收件箱、本机 MCP、纵向设置与更稳妥的定时发送。旧版未完成的定时计划不会自动续发，请先核对微信。需 macOS 26+；macOS 14/15 用户继续使用 [2.5.4](https://github.com/double2tea/WeClawSend/releases/tag/v2.5.4)。

## 界面

<p align="center">
  <img src="docs/images/scheduled-send.png" width="48%" alt="WeClaw Send 2.2 主面板：等待发送任务、倒计时、立即发送、改时间和取消">
  <img src="website/assets/weclaw-3-settings.png" width="48%" alt="WeClaw Send 3.0 设置页：收件开关、保存目录、空间与下载上限（示例）">
</p>

## 安装

1. 从 [Releases](https://github.com/double2tea/WeClawSend/releases) 下载 DMG 或 ZIP，把 App 放进“应用程序”。

   2.6.0 起需要 macOS 26+。2.5.x 用户须手动下载安装新版；新版 ZIP 名称为 `WeClaw-Send-macOS26.zip`，旧版内置更新会提示缺少旧名称附件。macOS 14/15 用户请继续使用 2.5.4。
2. 点击菜单栏纸飞机，在「设置 → 连接」扫码登录微信。由旧版 OpenClaw 登录方式升级时，需要重新扫码。
3. 拖入文件，或点击面板选择文件。

项目没有 Apple Developer ID，发布包使用 ad-hoc 签名。第一次打开若被系统拦截，请在“系统设置 → 隐私与安全性”中选择“仍要打开”。

完整步骤与常见问题见 [使用说明](docs/使用说明.md)。App 和编辑器组件都可以在设置页检查更新。

## 发送

- 拖放或多选文件，最多同时处理 3 个任务
- 显示准备、加密、上传和发送进度；支持取消和安全重试；定时任务逐件保存回执，确认发过的不会重发，结果不明的先核对微信
- 支持延时发送：先选文件再选 10 秒到 10 分钟或自定义分钟，计划会在“等待发送”区显示预览和倒计时，可改时间、立即发送或取消；设置中也可改为每次询问或固定延时
- 发送任务列表里，图片、视频和 PDF 显示内容缩略图，其它文件用类型图标；点缩略图或按空格预览，连按文件名在 Finder 中显示；右键菜单栏图标可打开、进入设置或退出
- 已完成、失败和取消分开保留，各最多 20 条，不挤掉失败记录
- 可将微信里的 `.mp4` 附件名显示为 `.m4v`，不修改本地文件
- 支持登录时启动；空闲 30 秒后自动收起

<p align="center">
  <img src="docs/images/schedule-picker.png" width="520" alt="选择延时发送时间：预设时间与自定义分钟">
</p>

单文件上限默认 200 MB，可在设置中选择 100 MB、200 MB、500 MB、1 GB 或 2 GB。更大的档位只调整 App 本地校验，最终能否送达仍取决于微信服务。文件可以并行准备，但微信消息会按顺序提交，相邻两条至少间隔 2 秒。

## 文件篮

文件篮是类似 Dropover 的悬浮内容中转窗。你可以同时打开多个独立文件篮，收集文件、文件夹、macOS 包与主动粘贴的纯文本，再从当前篮批量发送到 ClawBot，或把项目拖回其它 App。外部文件只保存路径引用，不复制、不移动本地内容。

<p align="center">
  <img src="docs/images/file-basket-menu.png" width="820" alt="文件篮：多选项目，并通过菜单分享、压缩 ZIP、复制或在 Finder 中显示">
</p>

- 主面板文件篮按钮会打开统一管理菜单，显示文件篮和项目数量，并可新建、打开、显示全部、关闭全部、删除或切换重启恢复；右键菜单栏纸飞机也提供同一组文件篮信息和操作
- 刘海屏 Mac 默认启用「刘海投递区」：文件进入真实黑色刘海后，可在刘海内直接左右选择并松手投递，无需向下移入按钮；也可固定为「立即发送」或「放入文件篮」，此时只显示贴在刘海下缘的紧凑动作提示。放下后继续显示准备、上传进度、完成或失败；无刘海和外接普通屏不显示
- 默认 `⌥⌘S` 显示或隐藏最近使用的文件篮，可在设置中录入其它全局快捷键；拖着文件左右摇晃会在指针旁平滑展开新篮，松手时未放入文件则自动收起
- Finder 选中文件后，可从右键「服务」直接发送或放入最近文件篮；也可使用默认 `⇧⌘X` / `⇧⌘B`，并直接在 App 的文件篮设置中录入其它快捷键或关闭。快捷键首次使用时，允许 WeClaw Send 自动化控制 Finder；右键服务不需要该权限
- 每个文件篮拥有独立文件、名称、颜色、透明度、位置、折叠与置顶状态，默认命名为「文件篮 1、文件篮 2……」
- 默认以三列缩略图网格显示，可切换列表；图片、视频与文档会尽量显示 Quick Look 预览，无法生成预览时显示系统文件图标
- 文件篮获得焦点后可按 `⌘V` 粘贴文件、文件夹、图片或纯文本；文本保存为 App 托管的 `.txt` 便笺，剪贴板图片保存为独立 PNG 项目，均可继续预览、拖出或发送
- 文件项目保留原路径；拖出或复制微信等应用容器内的项目时，在后台尝试临时复制最新内容再交付。若系统拒绝读取原文件，会提示失败，需先将文件保存到普通文件夹。取消拖拽后清理副本，尚在复制的文件会在复制结束后回收；成功交付后保留一小时再自动清理，剪贴板、文件篮或发送任务仍引用的副本暂不清理
- 窗口「…」菜单可新建文本便笺；单条文本上限 256 KiB，只有用户主动粘贴或新建时才读取和保存内容，不后台记录剪贴板
- 单选项目后可点“展开阅读”或按 `⌘Return`：TXT/Markdown 阅读器支持全量搜索高亮和前后跳转，PDF 支持连续滚动、缩放、页码、搜索及按住页面拖动平移，并可切换到文本选择模式；图片支持适应窗口或按解码像素显示（超大图会先缩小到 4096 像素）；视频和音频可预览、看波形、拖动进度并倍速播放；Office 与其它格式使用内嵌 Quick Look；阅读窗口默认 640×720，可从四边四角自由调整并按篮记住尺寸
- 文本编辑提供待办、编号和完成项整理；置顶提醒栏会把 `- [ ]` / `- [x]` 显示为可勾选项目，并在当前待办段内把完成项自动移到后方。提醒栏仍支持复制、编辑、立即发送、展开阅读或收回文件篮，可调整大小（最大约 760×500）
- 文件篮顶部“…”菜单及文件项目右键菜单均提供隔空投送、邮件和信息，可直接分享当前多选集合
- 支持拖入或选择文件、文件夹与 macOS 包；可从网格或列表空白处拖框选择，或用 `⌘A`、`⌘` 点选、`Shift` 点选后批量拖出、分享、复制、移除，也可 Quick Look 预览；清空或移除后可在 5 秒内撤销。删除文件篮不会删除 Finder 中的原文件，但会删除未再被引用的文本便笺和图片便笺
- 篮内仅含文件时保持立即发送；包含文件夹或包时，发送按钮会先要求命名，再压缩为单个 ZIP 发送
- 文件篮也支持延时发送；计划保存创建时的文件快照，创建计划后不会清空文件篮。含文件夹或包时会先压缩为 ZIP，再把 ZIP 加入计划
- 创建延时计划不要求当下已连接微信；到点时若微信离线、文件已缺失或发生变化，会进入“需要注意”，等待你确认后发送。应用退出期间错过时间，重启后也不会静默补发
- 窗口「…」菜单也可主动压缩 ZIP 发送、复制全部项目或路径，并在 Finder 中显示全部项目
- 文件篮发送旁的「转换」在入口上方展开，并按选中或拖入的文件类型提供适用格式；文件右键菜单也提供适用转换。摇晃弹出的空篮中，拖着文件在「转换」停留半秒展开，移开即取消，普通悬停不触发；松到「转换」仅入篮，松到具体格式才执行。支持 MP4、MOV 换封装、M4A、JPG、PNG；点击处理所选项目，无选择时处理全篮，拖到格式按钮直接处理拖入文件
- 文档支持 UTF-8 TXT/Markdown、RTF、DOCX → PDF / TXT / RTF，以及 PDF → TXT。Markdown 保留原文标记；PDF 支持 A4 / US Letter、横纵方向、页边距和纯文本字号，文字重排不承诺复刻 Office 版式，含附件或表格时拒绝 PDF 导出；RTF 不支持嵌入附件，TXT 只保留正文。扫描或加密 PDF 不会生成空白 TXT，也不自动 OCR
- 主设置「转换」按「预设 / 视频 / 音频 / 图片 / 文档 / 输出」分类。预设可新建、编辑、复制、删除和启停；同一格式可保存多套独立参数，例如「视频 20 MiB」和「1080p 分享」。分类页配置后可直接「添加到快捷预设」，文件篮与右键按源类型显示已启用的预设。保存与命名共用，其余编码、尺寸、质量及大小限制随预设保存
- 内置 28 套常用预设，全新使用时默认开启 1080p 视频分享、20 MiB 视频压缩、M4A 音频提取、1920px JPG 分享和 PDF 屏幕压缩；另可启用 720p、HEVC、ProRes、MOV、WebM、MP3、48 kHz WAV、FLAC、1 MiB JPG、透明 PNG 与文档转换。新增 MKV、25 MiB 视频压缩、原尺寸 HEVC、320 kbps MP3、64 kbps Opus、48 kHz AIFF、1280px JPG / PNG、横版 A4 PDF 与 9 pt 紧凑 PDF。本次预设迁移保留已有预设与开关，缺少的模板以关闭状态追加一次；仅有旧格式配置时保留为独立预设。删除后不会在重启时重新添加。限体积视频压缩及扩展格式需要 FFmpeg，大小目标无法达标时会提示
- 系统引擎提供 MP4 H.264 / HEVC、MOV 换封装和 M4A AAC。FFmpeg 扩展 MP4 / MOV / MKV / WebM 容器，H.264 / HEVC / VP9 / AV1 / ProRes 编码（按容器筛选），以及 MP3 / WAV / AIFF / FLAC / Opus 音频；支持视频 CRF 或码率、帧率、编码速度，音频码率、采样率、声道。实际编码能力取决于本机 FFmpeg。预设中的大小目标会校验最终结果，无法满足时明确报错
- FFmpeg 视频默认保留全部轨道：视频与音频按预设编码，其它轨道原样复制；换封装全部原样复制。目标容器不支持源轨道时转换失败并提示；可在预设中将「轨道」设为「仅音视频」，保留全部音视频并显式移除字幕、封面和数据轨道。默认不会静默移除轨道。删除文件篮会取消该篮未完成的转换，普通隐藏不取消
- FFmpeg 自动检测并配置已安装程序；「检测本机」可重新检测，「一键安装」下载与 App 当前运行架构匹配的 Martin Riedl 发行构建，校验 SHA256 后放入 `~/Library/Application Support/WeClawSend/Tools` 并验证版本和编码器。无需终端、Homebrew 或管理员权限，不修改系统 FFmpeg。手动选择路径收在展开项内
- 输出可选指定文件夹（默认「下载/WeClaw Send 转换」）或原文件旁；名称默认「原名-转换.扩展名」，可保留原名或自定义后缀，同名加 `(2)`、`(3)`，不覆盖原文件。临时结果仅在成功校验后移入目标目录
- 结果自动加入当前篮，完成后集中显示数量与大小变化；点击「查看结果」在篮中选中输出并收起面板，多文件状态可展开「文件明细」。转换不会自动发送，普通文件篮发送按钮仍按原规则发送全篮。支持取消，失败保留已完成项；转换与发送大小设置独立
- 转换面板显示本批队列、当前文件、完成计数和媒体转码进度；收起后底部转换按钮继续显示运行状态。队列逐项标记等待、转换、完成、失败、取消或未执行，可直接定位已完成文件；当前批次失败后停止后续项，取消会停止当前及等待项。图片和文档使用处理状态，不显示估算百分比；队列仅保留当前批次，重新开始会替换，不跨 App 重启保存
- 文档区支持「压缩 PDF」，使用 macOS 系统滤镜压缩图片，遵循现有输出位置、命名和大小上限；压缩结果加入文件篮，不自动发送。滤镜可能降低图片清晰度，文字型 PDF 不一定变小；加密 PDF 不支持，签名或特殊交互内容可能失效，请核对结果
- 文件夹可通过转换面板或右键菜单批量转换；可选包含子文件夹。扫描匹配预设的普通文件并跳过其他类型、隐藏项目、符号链接及应用包；结果保留相对目录结构，生成独立的「文件夹名-转换结果」文件夹并加入文件篮，原文件不变。输出位置跟随设置；同名结果文件夹自动编号。队列显示相对路径和跳过数量，失败或取消时保留已完成的结果
- 基础转换使用系统框架，扩展编码使用可选 FFmpeg；本版不提供 GIF 动画生成或 Excel/PowerPoint 转换
- 默认保存文件篮内容、名称、外观、位置与窗口状态，并在 App 重启后恢复；可在文件篮管理菜单或设置中关闭
- 关闭窗口只隐藏已建立的文件篮；自动清理仅移除未放入文件、未自定义的空临时篮，不删除文件。新篮首次放入单个文件或文件夹时可自动命名。
- 批量发送只发送当前文件篮；发送后是否清空由设置控制
- 拖入菜单栏纸飞机图标仍然立即发送，不会进入文件篮
- 不支持符号链接、富文本混排或后台剪贴板历史；图片会作为独立文件项保存，不嵌入文本正文

## 文件夹监控

设置 → 监控可以在本地文件夹出现新文件后自动处理，不需要开启本地接口。可以添加多个文件夹，每个文件夹可建立多条类型分流，例如视频进入“成片篮”、图片进入“素材篮”、PDF 直接发送。

- 使用 macOS FSEvents 事件驱动，空闲时不轮询目录；默认静默等待 10 秒并再次检查大小、修改时间和文件占用，可改为 30/60 秒
- 添加规则前已存在的文件不会发送；移动进入或导出完成后新出现的文件会处理
- 默认忽略隐藏文件、下载临时文件、文件夹、macOS 包与符号链接
- 微信未连接时，直接发送规则会保留为等待任务，连接恢复后继续
- 同一规则在短时间内新增超过 20 个文件时，超出部分停止自动处理并提示，避免意外批量发送
- 监控只在 WeClaw Send 运行时生效；长期使用建议开启“登录时自动启动”

监控不会移动、改名或删除目标文件。进入文件篮时只保存原文件路径引用。

## 隐私

WeClaw Send 不设自有文件中转服务器，不会向开发者上传文件。文件仅通过微信官方 ClawBot API 发送至用户本人的微信 ClawBot；登录凭据、偏好设置和传输记录保存在本机。

## 微信收件箱

在「设置 → 收件箱」开启「在本机收件」，再打开主面板的「收件箱」，在微信里向已绑定的 ClawBot 发送附件。普通文件保留安全的原文件名；图片、视频和语音保存微信实际投递的媒体，不承诺是原画质。可以在 Finder 中查看或加入文件篮；不会自动发送。默认单件上限是 512 MiB，在「设置 → 收件箱」可以修改上限和新附件保存目录；默认目录在你 Mac 用户的 Application Support。关闭收件保留已收文件。勿对该目录设置自动发送规则。微信未投递到 Bot 的内容无法补拉，不支持历史聊天，批量素材建议以一个 ZIP 附件发送。

旧版复用 OpenClaw 登录的用户须重新扫码。升级时暂停旧 OpenClaw 模式的文件夹监控；旧版未完成定时计划须先核对微信，不会自动续发；不会读取、复制或删除 OpenClaw 的账号资料。原来就在本 App 内扫码的用户保留本机登录。

## Premiere、Final Cut Pro 与 DaVinci

### Premiere Pro

插件支持 Premiere Pro 25、26；后续版本只要继续支持 CEP，也可以直接使用。

<p align="center">
  <img src="docs/images/premiere-panel.png" width="380" alt="Premiere Pro 的 WeClaw Send 面板：选择预设、输出位置和导出完成后自动发送">
</p>

- 自动使用当前序列名，可选择完整序列或 I/O 范围
- 使用 Adobe 导出预设，并记住预设、输出文件夹与自动发送开关
- 导出完成后即可继续操作其他序列，发送在后台进行
- 发送失败时保留成片，只重试发送，不重新渲染

在 App 设置中一键安装，重启 Premiere 后从“窗口 → 扩展 → WeClaw Send”打开。自动发送需要开启“本地接口”。

更多说明见 [Premiere 插件文档](premiere-cep/README.md)。

### Final Cut Pro

Final Cut Pro 可以在分享完成后直接把成片交给 WeClaw Send，不需要插件，也不需要开启本地接口。此功能需要 **WeClaw Send 1.6.8 或更高版本**。

<p align="center">
  <img src="docs/images/final-cut-destination.png" width="710" alt="Final Cut Pro 目的位置设置：导出文件的操作已设为 WeClaw Send">
</p>

1. 把最新版 WeClaw Send 放进 `/Applications`，打开并确认微信已登录。
2. 打开“Final Cut Pro → 设置 → 目的位置（Destinations）”。
3. 选择“导出文件（Export File）”，在右侧“操作（Action）”中选择“其他（Other）”。
4. 选择 `/Applications/WeClaw Send.app`；返回后“操作”应显示 **WeClaw Send**，如上图。
5. 使用这个目的位置分享项目。Final Cut Pro 提示分享成功后，WeClaw Send 会弹出并开始发送。

建议使用 H.264 或 HEVC，并把单个成片控制在 200 MB 以内。如果不想让所有默认导出都自动发送，可以先复制一个“导出文件”目的位置并命名为“导出并发送微信”；如果希望 `Command-E` 直接发送，则把它设为默认。

如果 Final Cut Pro 显示分享成功，但 WeClaw Send 没有新增传输记录，请确认 App 版本不低于 1.6.8，并在“操作 → 其他”中重新选择 `/Applications/WeClaw Send.app`，避免仍指向旧版本或另一份 App。

### DaVinci Resolve

Deliver 后渲染提供两个入口（默认同装，推荐优先用 Lua）：

| 入口 | 说明 |
|---|---|
| **WeClawSend_Lua**（推荐） | 用 macOS `curl` 调本地接口，**不需要 Python** |
| **WeClawSend_Python**（可选） | Resolve 内直接跑 Python，仅在你明确要用 `.py` 时选择 |

<p align="center">
  <img src="docs/images/resolve-deliver.png" width="710" alt="DaVinci Resolve Deliver 高级设置：在渲染作业结束时触发 WeClawSend_Lua">
</p>

MP4/M4V 显示名由设置「发送时 .mp4 显示为 .m4v」处理。

**使用前准备**

1. 在 App **设置 → 更新与编辑器集成 → DaVinci Resolve 脚本** 安装；或 `./scripts/install-davinci-plugin.sh both`。会清理旧 `自动发送ClawBot_*` 等。
2. 确认目录中有 `WeClawSend_Lua.lua`（以及可选的 `WeClawSend_Python.py`）。
3. 开启「本地接口」。隔离导致接口未起：`xattr -dr com.apple.quarantine "/Applications/WeClaw Send.app"`。
4. **完全退出并重启** DaVinci Resolve。
5. Deliver →「渲染作业结束时触发脚本」优先选 **WeClawSend_Lua**。

**Resolve 21 及更高版本注意事项：**使用脚本自动发送前，请关闭「偏好设置 → 后台任务 → 启用后台渲染」。开启后 `BgRenderManager` 回调可能缺少 Deliver `JobId`、状态和错误上下文，导致自动发送无法可靠工作。该问题已向 Blackmagic Design 提交（工单 `DEV-11860`），等待官方修复。

```text
~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Deliver/
```

手动安装、日志和发送模式见 [DaVinci 插件文档](davinci-resolve/README.md)。

## 微信会话限制

微信 iLink 会限制主动发送的会话窗口和消息额度。遇到 `ret=-2` 时，App 会提示你给 ClawBot 发一条消息；收到新上下文后自动继续发送，不需要重新选择文件。

如果扫码并在手机确认后仍停在等待状态，可以先给 ClawBot 发一条任意消息，促使微信完成登录确认。登录等待最多持续 5 分钟，之后 App 会停止轮询并给出重试建议。

刷新通知会在会话恢复或任务结束后自动撤销；系统通知权限被关闭时不会阻塞 App。如果 5 分钟内没有收到新消息，任务会结束并显示失败。相关背景见 [会话限制反馈](https://github.com/Tencent/openclaw-weixin/issues/202) 和 [`ret=-2` 反馈](https://github.com/Tencent/openclaw-weixin/issues/225)。

## 给本机脚本调用

菜单栏发送不需要本地接口。Premiere、DaVinci 和本机自动化需要在设置中开启它。接口只监听 `127.0.0.1:18790`，不会向局域网开放。

调用示例、字段和错误码见 [集成文档](docs/INTEGRATION.md)。

本地接口还支持创建、查看和管理延时发送计划。`POST /send` 默认保持立即发送，也可在设置中改为先加入最近文件篮，由用户确认后发送；计划接口不受此开关影响。

### 本机 MCP

在同一台 Mac 上，本机 MCP 可以查状态、获取已保存的收件附件路径，并把文件放进「MCP 待确认」篮。提供 ChatGPT 桌面版、Claude Desktop、WorkBuddy、Antigravity 专用入口；也可复制安装提示词交给能配置本机的 Agent。ChatGPT 桌面版用原生 STDIO，无需插件；网页和手机不读取本机配置。直发默认关闭。[配置与验收](docs/WECLAW-MCP.md)

## 本地开发

<details>
<summary>构建、测试与发布</summary>

需要 macOS 26+ 与 Swift 工具链。打包 App（`scripts/install.sh` / `build-app.sh` / `release.sh`）需要完整 Xcode，`xcrun --find actool` 必须成功；仅 Command Line Tools 不够。已适配 macOS 27 Golden Gate。

```sh
chmod +x scripts/*.sh
./scripts/install.sh
```

```sh
./scripts/test.sh
./scripts/build-app.sh
./scripts/functional-test.sh
./scripts/release.sh
```

`release.sh` 会生成通用 App 和发布附件。App、Premiere 与 DaVinci 可以独立升级；推送与 `Resources/Info.plist` 一致的标签后，GitHub Actions 会自动创建 Release：

- 正式版：`WeClawReleaseChannel=stable`，标签为 `v<版本>`（例如 `v2.1.0`）。
- 内测版：`WeClawReleaseChannel=beta`，标签为 `v<版本>-beta.<构建号>`（例如 `v2.4.0-beta.40`），并自动发布为 GitHub prerelease。

</details>

## 许可证

WeClaw Send 基于 [MIT License](LICENSE) 开源。第三方组件的许可信息见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 联系

- [官方网站](https://weclaw-send.pages.dev/)
- [GitHub](https://github.com/double2tea/WeClawSend)
- [作品集](https://zeezhi.pages.dev/)
- [double_tea@foxmail.com](mailto:double_tea@foxmail.com)

微信 iLink 协议实现参考腾讯 [openclaw-weixin](https://github.com/Tencent/openclaw-weixin)（MIT），许可说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
