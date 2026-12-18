# WeClaw MCP：本机 Agent 收发微信附件

`weclaw mcp` 是随 App 打包的 stdio 服务。它复用本地接口；不会启动第二个微信收件进程，不用 Node、Python、管理员权限、额外端口或公网转发。Agent 和 WeClaw 要在同一台 Mac 上。

## 安装

1. 将新版 App 放进「应用程序」并打开。在 WeClaw「设置 → 集成」启用本地接口。要收件时，在「设置 → 收件箱」开启「在本机收件」。
2. 在「微信 MCP」选择一个目标。四个入口只添加 `weclaw`；不会覆盖其他配置或不同的同名项；同一套配置已存在则显示「已安装」，不重复写入，也不会更改原有环境变量或启用状态。需要新增时会先备份现有配置。
3. 在客户端新开会话，先调用 `weclaw_status`。如果客户端提示审核或信任，先核对来源，再按其正常流程确认。

| 目标 | WeClaw 的动作 | 客户端下一步 |
|---|---|---|
| ChatGPT 桌面版 | 通过 Codex CLI 添加本机 STDIO MCP，不写插件目录 | 在「设置 → MCP 服务器」重启；在本机会话用 `/mcp` 查看。也可从该页面手动选择 STDIO 添加。手机、网页或云端 Dot 不读取本机配置 |
| Claude Desktop | 注册本机 stdio MCP 到 Desktop 配置 | 完全退出并重开 Claude；组织策略仍可限制本地服务 |
| WorkBuddy | 注册到用户级 MCP 配置 | 如提示信任，确认后新开会话 |
| Antigravity | 注册到用户级 MCP 配置 | 刷新 MCP 或新开本机 Agent 会话 |

其它 Agent 可以用「复制安装提示词」，粘贴到本机 Agent 会话，让有本机配置权限的客户端按提示配置并验证；无法操作本机的云端会话不能代装。也可以用「复制配置」手动添加 stdio JSON。两个按钮都只操作剪贴板。

## 可选：同一台 Mac 的 HTTP 客户端

在「设置 → 集成」同时开启「启用本地接口」和「本机 HTTP MCP」。使用 Streamable HTTP 地址 `http://127.0.0.1:18790/mcp`，每次请求需带 `Authorization: Bearer <令牌>`。用应用的「复制令牌」填入客户端的凭证字段，不要粘贴到 Agent 对话或配置仓库。

HTTP 默认关闭，现有 STDIO 配置不变。接口只在本机提供，拒绝浏览器来源，不需要也不建议转发到局域网或公网。完整说明见 [本机接口](INTEGRATION.md)。HTTP 不传文件内容；STDIO 在 App 关闭时仍可取得已保存附件的本机路径。

## 工具

| 工具 | 行为 |
|---|---|
| `weclaw_status` | 查看 App 和微信连接状态 |
| `weclaw_inbox_list` | 分页列出本机已经保存的附件，不暴露密钥或待下载 URL |
| `weclaw_receive` | 按附件 ID 返回本机路径，不返回文件内容，也不能补收聊天历史 |
| `weclaw_send` | 默认 `basket`：只进独立的「MCP 待确认」篮。仅当 App 单独开启「允许 MCP 直接发送」且调用明确选择 `direct` 时，才直接发给已绑定 ClawBot |

只给受信任的本机 Agent 使用。MCP 会返回文件路径，客户端可能再读这些文件。「在本机收件」开关只控制新附件的接收，即使暂停或关闭 App，已经保存的副本仍可被已配置的本机 MCP 读取路径。直发中断或超时后，先看 App 发送记录，不要重复提交。旧 App 不支持 MCP 专用发送路由时，CLI 不回退到旧发送接口。

## Mac 验收

- 依次点四个目标；检查每个客户端的新会话能加载四个工具，重复点击不新增重复项。保留其它配置，拒绝同名冲突、损坏文件和符号链接。
- 手机发一个 WAV 和一个 ZIP 到自己的 ClawBot。列出收件，按 ID 取本机路径并核对；未落盘或被删除的项不能使用。
- 本地接口全局设为直发时，MCP 默认仍只入篮。MCP 直发关闭时显式 `direct` 仍应失败。真实发送使用经用户确认的测试文件。

参考：[ChatGPT 桌面版原生 MCP](https://learn.chatgpt.com/docs/extend/mcp) · [Claude 本机配置](https://modelcontextprotocol.io/docs/develop/connect-local-servers) · [WorkBuddy MCP](https://www.codebuddy.cn/docs/workbuddy/From-Beginner-to-Expert-Guide/Function-Description/MCP-Guide) · [Antigravity MCP](https://antigravity.google/docs/mcp/)
