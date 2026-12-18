# WeClaw Send 第三方集成说明

面向希望把 **WeClaw Send** 接到剪辑软件、脚本或自动化流水线的开发者。
菜单栏用户无需阅读本文；日常发送不依赖 HTTP 接口。

## 1. 产品能力边界

| 能力 | 说明 |
|---|---|
| 运行形态 | 独立 macOS 菜单栏应用（`LSUIElement`） |
| 登录 | 应用内扫码；凭据保存在本机 Application Support 文件（`0600`），Keychain 仅用于旧版迁移 |
| 发送入口 A | UI 拖放 / 选择文件 |
| 发送入口 B | 本机 HTTP `127.0.0.1:18790`（可选） |
| 发送入口 C | Final Cut Pro 分享完成后通过 macOS 打开视频文件 |
| 协议 | 腾讯微信 iLink + 加密 CDN |
| 不依赖 | WeClaw / OpenClaw / Node / Go / 其它后台进程 |

**系统要求：** macOS 26+（已适配 macOS 27）

**限制：**

- 单文件上限读取 App 设置，默认 **200 MB**，可选 100 MB、200 MB、500 MB、1 GB 或 2 GB
- 最多同时处理 **3 个文件**
- 加密和 CDN 上传可并行；微信消息提交串行且间隔 **2 秒**
- 接口默认关闭；启用后仅绑定 IPv4 回环地址 `127.0.0.1`，旧控制路由没有应用层鉴权，不会在局域网接口上监听，请勿转发到公网；可选 MCP 路由另外认证
- 所有内容以**文件附件**发送（保留中文 / 空格 / emoji 文件名）
- Final Cut Pro 直接把导出文件交给 App，不需要启用本地 HTTP 接口

## 2. 安装与就绪

```sh
./scripts/install.sh
# 或
./scripts/build-app.sh
open ".build/WeClaw Send.app"
```

打包需要完整 Xcode（`xcrun --find actool`），不只是 Command Line Tools。

1. 用户在菜单栏打开应用 → **设置 → 扫码登录**
2. 在设置中打开「启用本地接口」
3. 集成方轮询健康检查，确认 `wechat_connected == true` 后再发文件

```sh
curl -s http://127.0.0.1:18790/health
```

## 3. HTTP API

Base URL：`http://127.0.0.1:18790`
编码：UTF-8 JSON

### MCP（仅本机）

现有 **STDIO** 配置不需要改。只有支持自定义 `Authorization` 头的本机 MCP 客户端需要改用 HTTP 时，才开启「设置 → 集成」中的 **启用本地接口** 和 **本机 HTTP MCP**（后者默认关闭）。

- 地址：`http://127.0.0.1:18790/mcp`。它使用 **Streamable HTTP**，兼容 MCP `2025-11-25`、`2025-06-18`、`2025-03-26`；不是旧 HTTP+SSE 端点。POST 返回 JSON，GET 不提供 SSE；会话可以用 DELETE 关闭。
- 每次请求必须附带 `Authorization: Bearer <令牌>`。令牌由 WeClaw 随机生成并保存在本机钥匙串。用「复制令牌」填入客户端的凭证字段或其支持的本机秘密变量，不要贴进 Agent 会话、仓库或带去公网。「更换令牌」会使旧令牌和现有 HTTP 会话失效。
- 拒绝非本机 Host、带浏览器 Origin 的请求、未认证请求。不对局域网或云端开放，不适用于 ChatGPT 网页/手机端，也不要借反向代理转发。旧 `/send` 和 `/health` 是既有本机控制路由，不是 MCP。
- 工具与 STDIO 一致：查询状态、列出本机收件箱、解析附件本机路径、提交文件。不会经 HTTP 返回附件内容；提交文件默认加入「MCP 待确认」，只有开启 MCP 直发后才接受直接发送模式。

### 3.1 `GET /health`

探测服务与登录态。

**200 响应示例：**

```json
{
  "ok": true,
  "service": "weclaw-send",
  "backend": "wechat-ilink",
  "queue_depth": 0,
  "wechat_connected": true,
  "send_cooldown_ms": 2000,
  "max_concurrent_transfers": 3,
  "max_send_bytes": 209715200,
  "last_send_at": "2026-07-14T12:49:26Z",
  "scheduled_send_count": 2,
  "next_scheduled_at": "2030-07-14T13:00:00Z"
}
```

| 字段 | 类型 | 含义 |
|---|---|---|
| `ok` | bool | 接口存活 |
| `wechat_connected` | bool | 当前凭据是否已主动调用微信服务并校验成功；仅存在本地凭据文件时不会返回 `true` |
| `queue_depth` | int | 当前排队/处理中任务数 |
| `send_cooldown_ms` | int | 微信消息提交的最小间隔毫秒 |
| `max_concurrent_transfers` | int | 最大并行处理文件数 |
| `max_send_bytes` | int | 设置页当前选择的单文件字节上限 |
| `last_send_at` | string? | 上次成功发送完成时间（ISO8601） |
| `scheduled_send_count` | int | 当前待发送或需要注意的计划数 |
| `next_scheduled_at` | string? | 待发送计划中最早的计划时间（ISO8601） |
| `send_destination` | string | `/send` 当前去向：`direct` 或 `file_basket` |

### 3.2 `POST /send`

把本机已有文件交给 WeClaw Send。默认直接发送到当前登录微信账号；用户也可以在设置中开启“API 文件先进入文件篮”。

**请求：**

```http
POST /send HTTP/1.1
Host: 127.0.0.1:18790
Content-Type: application/json

{
  "file_path": "/absolute/path/to/file.m4v",
  "file_name": "成片 v05.m4v"
}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `file_path` | 是 | 绝对路径；必须是可读普通文件 |
| `file_name` | 否 | 微信里显示的附件名；缺省用路径末段。若用户开启「mp4→m4v」，扩展名会按设置改写 |

**成功 200：**

```json
{
  "ok": true,
  "status": "sent",
  "media_type": "file",
  "file_path": "/absolute/path/to/file.m4v",
  "file_name": "成片 v05.m4v",
  "size": 1048576,
  "queue_wait_ms": 120
}
```

`queue_wait_ms` 仅表示请求到达后等待发送槽位的时间；不包含文件加密、CDN 上传和提交微信消息的耗时。

若设置为先进入文件篮，成功仍返回 HTTP `200`，但不会上传微信：

```json
{
  "ok": true,
  "status": "added_to_basket",
  "file_path": "/absolute/path/to/file.m4v",
  "file_name": "成片 v05.m4v",
  "size": 1048576,
  "basket_id": "A1B2C3D4-0000-0000-0000-000000000000",
  "basket_title": "文件篮 1"
}
```

文件已存在于最近文件篮时，`status` 为 `already_in_basket`。文件篮模式保存真实文件路径；自定义 `file_name` 只用于本次 API 响应，之后从文件篮发送时使用文件的实际名称及 App 的 `.mp4 → .m4v` 设置。

### 微信会话限制

腾讯公开实现会从 `getupdates` 的用户入站消息取得 `context_token`，并在后续 `sendmessage` 中原样回传。微信没有公开正式有效期和主动发送额度。若返回 `ret=-2`，WeClaw Send 会按需长轮询 `getupdates`，提示用户给 ClawBot 发任意消息，保存新 `context_token` 后自动重试原文件；等待 5 分钟未收到消息会失败，不会常驻消费入站消息。

刷新期间 `/send` 请求保持等待，直到收到新用户消息并完成自动重试；调用方不应在此期间重复提交同一文件。

**错误：** JSON `{ "ok": false, "error": "..." }`

| HTTP | 典型原因 |
|---:|---|
| 400 | 路径不是普通文件 / 请求体非法 |
| 404 | 文件不存在；或未知路径 |
| 409 | 文件篮模式已开启，但文件篮功能未启用或文件无法加入 |
| 413 | 超过设置中的单文件上限；或请求体过大 |
| 503 | 微信未登录或上游失败 |
| 500 | 其它内部错误 |

直接发送模式下，请求会**阻塞到本次发送完成**（含并发槽位排队），调用方超时应设为 **≥ 300s**。文件篮模式只完成本机入篮，通常会立即返回。

### 3.3 延时发送计划

延时计划是独立于立即发送队列的本机持久化记录。主界面和文件篮可以创建计划；创建时不要求微信在线。计划进入时间后，应用会把文件交给现有发送队列，实际上传从此时开始。

`POST /send` 按设置直接发送或加入文件篮；延时功能始终使用以下独立接口：

| 方法 | 路径 | 作用 |
|---|---|---|
| `POST` | `/scheduled-sends` | 创建计划；首次创建返回 `201`，相同 `idempotency_key` 重复提交返回已有计划 `200` |
| `GET` | `/scheduled-sends` | 列出计划（含 `scheduled`、`needs_attention`、`sending`、`sent`、`cancelled`、`failed`） |
| `GET` | `/scheduled-sends/{id}` | 查看单个计划 |
| `PATCH` | `/scheduled-sends/{id}` | 修改尚未发送的计划时间 |
| `POST` | `/scheduled-sends/{id}/send-now` | 立即触发计划；接受后通常返回 `202` |
| `DELETE` | `/scheduled-sends/{id}` | 取消尚未发送的计划 |

创建请求：

```json
{
  "items": [
    {
      "file_path": "/Users/me/Movies/export.m4v",
      "file_name": "项目_导出.m4v"
    }
  ],
  "scheduled_at": "2030-07-14T13:00:00Z",
  "source": "davinci",
  "idempotency_key": "render-2030-07-14-1300"
}
```

`items` 至少包含一个本机普通文件；`file_path` 必填，`file_name` 可选。`scheduled_at` 与 `delay_seconds` 必须二选一：前者为未来 ISO 8601 时间，后者为大于 0 的秒数。`source` 可选，缺省为 `local-api`；`idempotency_key` 可选，用于避免脚本重试时重复创建计划。

也可以用相对延时创建：

```json
{
  "items": [{"file_path": "/Users/me/Movies/export.m4v"}],
  "delay_seconds": 900,
  "source": "local-api"
}
```

计划响应中的主要字段为 `id`、`items`、`created_at`、`scheduled_at`、`source`、`idempotency_key`、`status`、`message`、`started_at` 和 `completed_at`。计划项会记录创建时的路径、显示名、大小和修改时间，作为发送前的文件快照。

状态含义：

| 状态 | 含义 |
|---|---|
| `scheduled` | 等待到点发送 |
| `sending` | 已触发，正在进入实际发送队列 |
| `sent` | 计划内文件全部发送完成 |
| `needs_attention` | 微信离线、文件缺失/变化，或应用退出期间错过时间，需要用户确认 |
| `cancelled` | 已取消 |
| `failed` | 发送已触发但最终失败；请查看 `message` |

应用在退出期间错过计划时间，重新启动后会标记为 `needs_attention`，不会静默补发。文件篮创建计划后保留原项目；包含文件夹或 macOS 包时，应用会先生成 ZIP，再把 ZIP 作为计划项保存。计划本身保存在当前用户的 Application Support，重启后仍可查看。

`PATCH` 只作用于 `scheduled` 或 `needs_attention` 计划；对已发送、发送中或已取消的计划会返回 `409`。`send-now` 对已发送、发送中、已取消或已失败计划返回当前计划，不会重复创建发送任务。`DELETE` 返回更新后的计划，重复取消已取消计划不会报错。

### 3.4 传输恢复与错误阶段

腾讯公开的 iLink 参考实现和当前响应模型没有提供分片编号、上传会话 ID、已上传 offset 查询或 `Content-Range` 字段，因此 WeClaw Send **不声明支持断点续传**。

对于短暂网络故障，App 会保留本次加密文件、`filekey`、AES 密钥和消息 `client_id`，在以下情况最多尝试 3 次（间隔 0.75 秒、1.5 秒）：

- HTTP `408`、`425`、`500`、`502`、`503`、`504`
- 请求超时、DNS 失败、无法连接、连接中断、当前无网络

CDN 上传重试会从文件开头重新上传，不会从已传字节位置继续。HTTP 4xx（上述 `408`、`425` 除外）、微信业务 `ret` 错误、响应字段缺失和数据解码错误不会自动重试。

最终失败信息会标明阶段：

- 获取微信上传地址
- 上传微信 CDN 文件
- 提交微信消息

本机 `/send` 会把这类微信上游错误返回为 HTTP `503`；错误 JSON 中可能同时包含微信上游的原始 HTTP 状态，例如“上传微信 CDN 文件失败：微信服务 HTTP 500”。

## 4. 调用示例

### curl

```sh
curl -sS -X POST http://127.0.0.1:18790/send \
  -H 'Content-Type: application/json' \
  -d "{\"file_path\":\"$PWD/export.m4v\",\"file_name\":\"项目_导出.m4v\"}"
```

### Python

```python
import json, urllib.request

payload = {
    "file_path": "/Users/me/Movies/export.m4v",
    "file_name": "项目_导出.m4v",
}
req = urllib.request.Request(
    "http://127.0.0.1:18790/send",
    data=json.dumps(payload).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
with urllib.request.urlopen(req, timeout=300) as resp:
    print(json.load(resp))
```

### JavaScript (Node 18+)

```js
const res = await fetch("http://127.0.0.1:18790/send", {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({
    file_path: "/Users/me/Movies/export.m4v",
    file_name: "项目_导出.m4v",
  }),
  signal: AbortSignal.timeout(300_000),
});
if (!res.ok) throw new Error(await res.text());
console.log(await res.json());
```

### 建议的就绪探测

```sh
# 退出码 0 = 可发送
curl -sf http://127.0.0.1:18790/health \
  | python3 -c "import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get('wechat_connected') else 1)"
```

## 5. 与剪辑 / 自动化的典型接法

1. **渲染完成钩子**写出成片绝对路径
2. 检查 `/health` → `wechat_connected`
3. `POST /send`，`file_name` 使用人类可读片名（可含中文）
4. 根据 HTTP 状态与 `error` 字段提示用户

可选：用户在 WeClaw Send 设置中打开「.mp4 显示为 .m4v」，集成方仍可传 `.mp4` 路径，显示名由应用改写。

## 6. 安全与隐私

- 接口默认关闭；启用后仅监听 IPv4 回环地址 `127.0.0.1`，且无 Token
- 任意本机进程可调用；勿在共享机器上对不可信用户开放
- 登录态默认存本机文件，Keychain 只用于迁移旧版凭据
  `~/Library/Application Support/WeClawSend/credentials.json`（权限 `0600`）
  不再依赖 Keychain，避免 ad-hoc 重签名后反复弹授权
- 文件经 AES-128-ECB 加密后上传微信 CDN（与 iLink 客户端行为一致）

## 7. 品牌与分发

| 项 | 值 |
|---|---|
| 显示名 | WeClaw Send |
| Bundle ID | `com.chacha.WeClawSend` |
| 品牌色 | Mist Blue `#4A6F88` → Navy `#263E54` |
| 图标 | `Resources/AppIcon.icns` |
| 版本 | Info.plist `CFBundleShortVersionString` |

向最终用户说明时，请引导其：

1. 安装并启动 WeClaw Send
2. 菜单栏扫码登录微信
3. 再使用你的插件 / 脚本发送

## 8. 故障排查

| 现象 | 处理 |
|---|---|
| connection refused | 应用未运行，或设置中的「启用本地接口」已关闭 |
| `wechat_connected: false` | 设置中扫码登录 |
| 404 文件不存在 | 使用绝对路径；确认渲染已落盘 |
| 413 | 调整 App 的单文件上限，或压缩、切片文件 |
| 长时间无响应 | 可能在等待并发槽位、自动重试或上传大文件；查看 App 内具体阶段并加大超时 |
| 上游 HTTP 500/502/503/504 | App 会自动重试最多 3 次；仍失败时根据错误中的上传地址、CDN 上传或消息提交阶段排查 |
| 登录过期 | 重新扫码 |

## 9. 协议致谢

iLink 实现参考 [Tencent/openclaw-weixin](https://github.com/Tencent/openclaw-weixin)（MIT）。
完整声明见仓库根目录 `THIRD_PARTY_NOTICES.md`。

## CLI：供 agent 和脚本调用

CLI 随 App 打包在 `WeClaw Send.app/Contents/MacOS/weclaw`。将 App 安装到 `/Applications` 或 `~/Applications` 并启动后，App 会尝试在 `/usr/local/bin/weclaw` 创建指向自身的链接；更新 App 后链接会继续使用同一路径。设置 → 本地接口显示安装结果。已有同名文件或链接时，点击「安装 / 重试」会要求确认覆盖；取消会保留原命令，目录不会被替换。App 不修改 shell 配置。自动安装权限不足时，可在设置中点击「安装 / 重试」，按 macOS 提示授权；该操作需要管理员权限。终端需包含 `/usr/local/bin`，且 App 必须运行并启用「本地接口」。

如果自动安装因目录权限或冲突失败，可直接运行 App 内的命令，或自行选择 PATH 中可写目录创建链接：

```sh
# 如果自动安装失败，按实际 App 位置运行：
"$HOME/Applications/WeClaw Send.app/Contents/MacOS/weclaw" help
# 以下命令假设 weclaw 已在 PATH 中
weclaw help
weclaw status
weclaw send "./成片.mov"
weclaw schedule 600 "./成片.mov" "./参考.pdf"
weclaw schedules
weclaw show <计划ID>
weclaw reschedule <计划ID> 300
weclaw cancel <计划ID>
weclaw send-now <计划ID>
```

源码运行可先执行 `swift build --product weclaw`，然后使用 `.build/debug/weclaw`。路径支持相对路径和空格；每个路径作为独立参数传入。成功的接口响应原样作为 JSON 写入 stdout；请求或参数错误写入 stderr，退出码为非零。`help` 输出文本。`status` 成功只表示接口可访问，应检查 `wechat_connected`；`send` 的响应 `status` 为 `sent` 才表示已发送，`added_to_basket` 或 `already_in_basket` 表示入篮。定时计划独立于入篮设置，到时可能实际发送。直接发送会等待完成，请勿因等待而重复提交；CLI 超时或中断后结果可能未知，应先在 App 中检查。计划的 `send-now` 接受请求不等于发送完成，需再查询计划状态。接口及安全边界见上文。
