# FoxWAF Plugins

FoxWAF 官方插件仓库，对应 `foxwaf/foxwaf` 的 **`plugins` 分支**。

本分支包含三样东西：

- **插件源码**：`plugins/<name>/source/`（Go `plugin` 源码 + 拦截页模板），每个插件一份独立说明；
- **插件市场镜像清单**：`manifest.json`，WAF 面板「插件市场」默认从这里拉取；
- **版本发布**：每个插件版本一个 tag + 一个 Release（`<name>-v<version>`），资产是可直接安装的插件包 zip。

清单同时镜像到 GitHub / GitCode / jsDelivr，任一处不可用时 WAF 会按顺序回退：

```
https://raw.githubusercontent.com/foxwaf/foxwaf/plugins/manifest.json   # GitHub
https://raw.gitcode.com/kabubu/foxwaf/raw/plugins/manifest.json         # GitCode
https://cdn.jsdelivr.net/gh/foxwaf/foxwaf@plugins/manifest.json         # jsDelivr
```

也可以在 WAF 配置 `conf.yaml` 的 `plugin_mirror_urls` 里写自建镜像地址（只接受 https）。

## 目录结构

```
README.md                     # 本文件
manifest.json                 # 插件市场镜像清单（由发布脚本自动生成）
plugins/<name>/
  README.md                   # 插件说明：工作原理、阈值常量、性能、注意事项
  version.json                # 当前版本号 + features（新版本特性列表）
  source/
    main.go                   # 插件源码（Go plugin，package main）
    block.html                # 拦截页模板（go:embed）
    go.mod / go.sum           # 仅供源码审计；插件按 plugin ABI 编译，不参与
scripts/publish.sh            # 发布脚本（仅本地保留，已 gitignore，不入库）
```

## 插件列表

<!-- PLUGINS-TABLE-START -->
| 插件 | 最新版本 | 说明 | 源码 | Release |
|---|---|---|---|---|
| ai-shield | 1.0.0 | AI 训练爬虫识别 + Prompt Injection 防御插件。 | [source](plugins/ai-shield/source) | [ai-shield-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/ai-shield-v1.0.0) |
| auth-guard | 1.0.0 | 登录暴力破解 / 撞库 / 认证探测防御插件。 | [source](plugins/auth-guard/source) | [auth-guard-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/auth-guard-v1.0.0) |
| cloud-ssrf | 1.0.0 | SSRF（服务器端请求伪造）+ 云元数据防御插件，阻止攻击者通过服务端代理访问内网 / 云厂商 IMDS。 | [source](plugins/cloud-ssrf/source) | [cloud-ssrf-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/cloud-ssrf-v1.0.0) |
| filename-validator | 1.0.0 | 用于在请求进入主 WAF 规则前检查 `multipart/form-data` 上传中的文件名安全性。 | [source](plugins/filename-validator/source) | [filename-validator-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/filename-validator-v1.0.0) |
| graphql-guard | 1.0.0 | GraphQL 端点滥用防御插件（Introspection / 深度爆炸 / Alias 爆炸 / 批量查询 DoS）。 | [source](plugins/graphql-guard/source) | [graphql-guard-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/graphql-guard-v1.0.0) |
| scan-guard | 1.0.0 | 目录扫描 / 404 爆破拦截插件。 | [source](plugins/scan-guard/source) | [scan-guard-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/scan-guard-v1.0.0) |
| smuggler-guard | 1.0.0 | HTTP 请求走私（HTTP Request Smuggling）防御插件，纵深防御层。 | [source](plugins/smuggler-guard/source) | [smuggler-guard-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/smuggler-guard-v1.0.0) |
| tool-fingerprint | 1.0.0 | 安全扫描器 / 渗透工具指纹识别插件，把"拿工具来扫"的行为在第一个请求就拦下。 | [source](plugins/tool-fingerprint/source) | [tool-fingerprint-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/tool-fingerprint-v1.0.0) |
| useragent-validator | 1.0.0 | 用于在请求进入主 WAF 规则前进行 User-Agent 基础风控。 | [source](plugins/useragent-validator/source) | [useragent-validator-v1.0.0](https://github.com/foxwaf/foxwaf/releases/tag/useragent-validator-v1.0.0) |
<!-- PLUGINS-TABLE-END -->

每个插件的检测原理、阈值常量、性能数据和注意事项见 `plugins/<name>/README.md`。

## 安装插件

### 通过面板插件市场（推荐）

1. 打开 WAF 面板 → **插件市场**；
2. 市场清单由上面的 manifest 镜像地址按顺序拉取（服务端下发清单不可用时自动兜底）；
3. 选插件点安装：WAF 下载 Release 里的 zip，校验 `size` / `sha256`（官方包还校验 ed25519 签名）后
   解包到 `plugins/<name>/plugin.so`，并在 `plugins/plugin.yaml` 登记
   （默认 `enabled: true`、`position: before_waf`、`order` 排在最后）；
4. **重启进程生效**：Go plugin 无法卸载已加载的 `.so`，安装/升级/卸载/切换版本都会写
   `data/plugin_pending.json`，由面板上的「重启」按钮（`POST /api/update/restart`）重启后按新状态加载；
   单纯「重载插件」不会切换 `.so` 版本。

### 通过布局文件手工安装

WAF 加载插件只看目录布局：

```
plugins/
  plugin.yaml                 # 总开关/顺序/位置/站点作用域/阈值
  <name>/
    plugin.so                 # 必须是这个文件名
    README.md
    version.json
```

`.so` 是 Go `plugin` 编译产物，**与宿主 Go 版本强绑定**：`binary` 包的 `go_version` 必须与宿主
Go 版本精确一致（当前 `1.24.9`），否则加载时拒绝。

## 插件包（zip）结构

Release 资产 `<name>-<version>-go<go_version>.zip` 里就是安装后的目录内容：

| 路径 | 必需 | 说明 |
|---|---|---|
| `plugin.so` | 是 | 编译好的 Go plugin（`packaging: binary`） |
| `README.md` | 否 | 插件说明 |
| `version.json` | 否 | 版本号 + features |
| `source/...` | 否 | 源码副本（审计用） |

## 插件配置（`plugins/plugin.yaml`）

```yaml
plugins:
  ai-shield:
    order: 4            # 执行顺序，越大越靠后；不写则用 Init 的默认值
    enabled: true       # 总开关
    position: before_waf  # before_waf / before_cc / before_origin / front
    sites: []           # 站点 ID 列表；空 = 所有站点生效
    options: {}         # 整数阈值，经 SetPluginConfig 注入（见各插件文档）
  graphql-guard:
    enabled: true
    position: before_waf
    options:
      depth_limit: 12
      alias_limit: 100
```

- `position` 可取值：`front`（请求入口最前）、`before_cc`、`before_waf`、`before_origin`、`after`；
- 配置了 `options` 但插件没有导出 `SetPluginConfig` 时，加载会直接报错。

## 插件接口（Go plugin ABI）

WAF 用 `plugin.Open()` 加载 `plugin.so` 后按固定符号名取函数：

| 符号 | 必需 | 签名与语义 |
|---|---|---|
| `Init` | 是 | `func() (name string, order int, enabled bool, handler func(http.ResponseWriter, *http.Request) (*http.Request, bool))`。返回的 `name` 必须与插件目录名一致 |
| `Handler` | 由 Init 返回 | 请求处理入口：命中并拦截时直接写响应（`w.WriteHeader(403)` + 拦截页）并返回 `nil/false`；放行时原样返回 `r/false` |
| `AfterResponse` | 否 | `func(r *http.Request, statusCode int, respHeaders http.Header)`。上游响应回写完成后调用（如 scan-guard 按 404 计数） |
| `OnBlock` | 否 | `func(r *http.Request, blockType, ruleID, clientIP string)`。引擎自身拦截时通知插件 |
| `OnResponseHeaders` | 否 | `func(r *http.Request, resp *http.Response) bool`。响应头写回前触发，可改头并请求后续 body 检测 |
| `OnResponseBody` | 否 | `func(r *http.Request, statusCode int, contentType string, body []byte, truncated bool) bool`。响应体检测 |
| `SetPluginLogger` | **是** | `func(emit func(level, event, ip string, fields map[string]any))`。WAF 注入统一事件日志（WebSocket 实时事件）；**缺这个符号插件拒绝加载** |
| `SetHostAPI` | 否 | `func(addACLBlock func(ip, source, desc string, expireUnix int64) error, isWhitelisted func(ip string) bool, getClientIP func(*http.Request) string)`。写中央 ACL、取可信客户端 IP |
| `SetPluginConfig` | 否 | `func(options map[string]int)`。接收 `plugin.yaml` 的 `options` 阈值 |

注意：

- 插件侧执行**零信任**策略：`isWhitelisted` 固定返回 `false`，插件不得因 IP 白名单跳过检测或拉黑；
  各插件文档里写的"白名单不触发"是插件自身逻辑（内网段直接放行以省 CPU），不是宿主跳过；
- `getClientIP` 复用宿主的可信代理判定，插件看到的 IP 与 ACL / CC / WAF 完全一致；
- 插件崩溃或 panic 不影响宿主进程；同名插件重复加载会被拒绝。

## manifest.json（镜像清单）

```json
{
  "schema": 1,
  "generated_at": 1798538216,
  "items": [
    {
      "name": "ai-shield",
      "title": "ai-shield",
      "author": "FoxWaf",
      "description": "AI 训练爬虫识别 + Prompt Injection 防御插件。",
      "homepage": "",
      "category": "security",
      "official": true,
      "versions": [
        {
          "name": "ai-shield",
          "version": "1.0.0",
          "go_version": "1.24.9",
          "channel": "stable",
          "packaging": "binary",
          "min_waf_version": "",
          "changelog": "",
          "features": ["..."],
          "force_upgrade": false,
          "size": 5408401,
          "sha256": "106531ea...",
          "sig": "",
          "url": "https://github.com/foxwaf/foxwaf/releases/download/ai-shield-v1.0.0/ai-shield-1.0.0-go1.24.9.zip"
        }
      ],
      "latest": { "...同 versions 中最新稳定版一项..." }
    }
  ]
}
```

- `latest` 取 `channel == stable` 里版本号最大的；`force_upgrade: true` 在面板插件市场里显示「强制升级」标记；
- `size` / `sha256` 由 WAF 下载后校验，不匹配即拒绝安装；
- 清单由 `scripts/publish.sh` 每次发布自动重算，不要手改。

## 发布新版本

发布脚本只保留在本地（`scripts/` 已 gitignore），需要 `/root/foxwaf/.release.env` 里的
`GITHUB_TOKEN`（以及可选的 `GITCODE_TOKEN` 做镜像同步）。

```bash
# 预演（不改任何东西）
bash scripts/publish.sh --dry-run <name>

# 正式发布（版本号默认取 plugins/<name>/version.json）
bash scripts/publish.sh <name>@<version> [<name>@<version> ...]
```

一条命令完成：编译产物打 zip → 建 tag `<name>-v<version>` 与 GitHub Release → 上传
`<name>-<version>-go<go_version>.zip` 资产 → 同步 GitCode 镜像 Release（配置了 token 时）→
重算 `manifest.json` / `README.md` → 提交并推送 `plugins` 分支（GitHub + GitCode）。

约定：

- 一个插件版本 = 一个 tag = 一个 Release，**不复用/不改写已发的 tag**，升级就是新版本号；
- 打包源：`plugins/<name>/`（README、version.json、source）+ 主仓库编译产物
  `/root/foxwaf/plugins/<name>-<version>/plugin.so`；
- 发布前先改 `plugins/<name>/version.json` 的 `version` 与 `features`；
- 资产同名已存在时跳过上传，脚本可重复执行。

## 兼容性

| 项 | 说明 |
|---|---|
| 宿主 Go 版本 | `binary` 包必须精确匹配（当前 1.24.9），换 Go 版本需重新发布插件 |
| `packaging` | `binary`（预编译 plugin.so）/ `source`（WAF 侧用本地 Go 工具链编译） |
| `channel` | `stable` / `beta`；`beta` 在清单中不会成为 `latest` |
| `min_waf_version` | 空表示不限制；非空时低于该版本的 WAF 不会展示该版本 |

## 安全说明

- 本仓库只包含**插件级源码**（`plugins/`），不含 FoxWAF 主程序（`waf.go`）与服务端源码；
- 仓库内不存放任何 token、私钥或构建产物；`.release.env` 与发布脚本仅本地保留，禁止提交；
- 插件拦截页模板在 `plugins/<name>/source/block.html`，可自行修改后重新发布。
