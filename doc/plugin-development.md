# FoxWAF Pro 插件开发指南

> 本文面向 **开发者**，系统讲解 FoxWAF Pro 插件的设计原则、编写方式、构建流程、打包格式与导入方法。
> 如果你只想**使用**插件（启用 / 禁用 / 排序 / 站点作用域），请直接看管理面板的「插件管理」菜单。
>
> 本版对照当前实现重写：补齐 `OnBlock` / `OnResponseHeaders` / `OnResponseBody` / `SetPluginConfig` 四个导出符号、
> 站点级作用域（`sites`）、阈值注入（`options`）、事件与管理 API、真实构建约束，修正了过期的 Go 版本号与「热卸载」表述。

---

## 1. 设计概览

FoxWAF Pro 的扩展机制基于原生 **Go `plugin`**：把业务专属安全逻辑编译为 `.so` 动态库，
运行时直接加载进 WAF 进程。

关键事实：

| 项 | 说明 |
|---|---|
| 零 IPC | `.so` 与引擎共享同一地址空间，调用即普通函数调用 |
| 可热加载 | `reload` / `toggle` / `order` / `sites` / `options` 均可在运行期调整 |
| Pro 授权 | 所有 `/api/plugins/*` 接口、插件市场、上传/URL 导入均要求已激活 Pro |
| 平台 | 原生 `.so` 仅支持 Linux `amd64` / `arm64` |
| 工具链 | 必须使用与运行中主程序**完全一致**的 Go toolchain 与依赖编译，否则 ABI 不匹配无法加载 |

### 必须绕开的运行期限制

- ⚠️ **已加载的 `.so` 无法在运行期真正卸载。**
  删除插件 = 从生效列表移除 + 删掉包目录 + 同步 `plugin.yaml`；
  但已经映射进进程内存的 `.so` 要等**进程重启**才彻底释放。
  因此：
  - 「禁用」（toggle）是即时且安全的操作，被禁用插件不会再被任何钩子调用；
  - 「删掉后重传同名不同版本」需要重启才能保证干净替换。
- ⚠️ **panic 按调用点 recover。** 单个插件的 panic 不会拖垮请求链路，但该次检测会静默失效，请自己兜底。
- ⚠️ **钩子并发执行。** Handler 与各钩子会被多个请求 goroutine 并发调用，
  共享状态必须加锁或使用 atomic / sync.Map。

---

## 2. 钩子位置（`position`）

`plugin.yaml` 里为每个插件声明挂载位置，决定它在请求流水线哪个阶段介入：

| position | 运行时机 | 典型用途 |
|---|---|---|
| `front` | ACL 之前 | 请求改写、geo 拦截、前置计数 |
| `before_cc` | ACL 之后、CC 检查之前 | 通过 ACL 流量的业务限流 |
| `before_waf` | CC 之后、WAF 规则引擎之前 | UA 校验、文件名检测、扫描器识别 |
| `before_origin` | WAF 通过后、回源之前 | 回源前改写、审计打点 |
| `after` | 与 `before_origin` **等价**（同一动作集） | 同 `before_origin`，为兼容旧配置保留 |

要点：

- 未配置时 **默认 `after`**，且 `after` 与 `before_origin` 落在同一时机（回源前）。
- 同一位置内按 `order` **升序**执行；`order` 全局排序（0 是合法值）。
- `PluginStatus` 返回的 `position` 字段即此值。

### 钩子时序总览

```
client request
  │  front        ──► Handler（ACL 之前）
  │  ACL 检查
  │  before_cc    ──► Handler（ACL 之后、CC 之前）
  │  CC 检查
  │  before_waf   ──► Handler（CC 之后、WAF 规则之前）
  │  WAF 规则引擎 ──► 引擎拦截 ──► OnBlock(r, blockType, ruleID, clientIP)
  │  before_origin（含 after）──► Handler（WAF 通过后、回源前）
  │  回源，收到上游响应
  │     ├─► OnResponseHeaders(r, resp)  ──► 返回 true 表示希望检查响应体
  │     ├─► buffered 分支：OnResponseBody 命中可阻断 → 输出拦截页（403）
  │     ├─► passthrough 分支：OnResponseBody 仅观察（响应头已发出，无法阻断）
  │  回写响应给客户端
  └─► AfterResponse(r, statusCode, respHeaders)
```

---

## 3. 导出符号一览

主进程用 Go `plugin.Lookup` 查找以下导出符号（全部按 `package main` 顶层导出）：

| 符号 | 签名 | 必需 |
|---|---|---|
| `Init` | `func() (string, int, bool, func(http.ResponseWriter, *http.Request) (*http.Request, bool))` | ✅ 必需 |
| `Handler` | `func(w http.ResponseWriter, r *http.Request) (*http.Request, bool)` | ✅ 必需（通常被 Init 返回） |
| `AfterResponse` | `func(r *http.Request, statusCode int, respHeaders http.Header)` | ❌ 可选 |
| `OnBlock` | `func(r *http.Request, blockType, ruleID, clientIP string)` | ❌ 可选 |
| `OnResponseHeaders` | `func(r *http.Request, resp *http.Response) bool` | ❌ 可选 |
| `OnResponseBody` | `func(r *http.Request, statusCode int, contentType string, body []byte, truncated bool) bool` | ❌ 可选 |
| `SetHostAPI` | `func(addACLBlock func(ip, source, desc string, expireUnix int64) error, isWhitelisted func(ip string) bool, getClientIP func(r *http.Request) string)` | ❌ 可选（推荐） |
| `SetPluginLogger` | `func(emit func(level, event, ip string, fields map[string]any))` | ✅ 必需 |
| `SetPluginConfig` | `func(options map[string]int)` | ❌ 可选（配了 `options` 就必需） |

> 缺 `Init` / `Handler` / `SetPluginLogger` 会直接加载失败；
> `plugin.yaml` 配了 `options` 但没导出 `SetPluginConfig` 也会报错。

### 3.1 Init / Handler

必需导出。`Init()` 返回 `(name, order, enabled, handler)`：

- `name`：插件名，必须与目录名前缀一致，且全局唯一；
- `order`：默认执行顺序（`plugin.yaml` 的 `order` 可覆盖）；
- `enabled`：默认启用状态（`plugin.yaml` 的 `enabled` 可覆盖）；
- `handler`：实际处理函数。

Handler 返回 `(newReq, stop)`：

- 返回 `(r, false)`：继续走后续链路；
- 返回 `(newReq, false)`：用改写后的请求继续；
- 返回 `(_, true)`：立即终止请求（通常你自己已经写回了响应）。

```go
package main

import "net/http"

func Init() (string, int, bool, func(http.ResponseWriter, *http.Request) (*http.Request, bool)) {
    return "myplugin", 10, true, Handler
}

func Handler(w http.ResponseWriter, r *http.Request) (*http.Request, bool) {
    if r.Header.Get("X-Fake") == "1" {
        w.WriteHeader(http.StatusForbidden)
        _, _ = w.Write([]byte("blocked by myplugin"))
        return nil, true
    }
    return r, false
}
```

Handler 会被并发调用：不要在包里用非同步的全局可变状态。

### 3.2 AfterResponse（可选）

原站响应回写完毕后顺序调用，只传 `req`、`statusCode` 与 `resp.Header`，不读 body：

```go
func AfterResponse(r *http.Request, statusCode int, respHeaders http.Header) {
    if statusCode >= 400 && statusCode < 500 {
        // 轻量计数或投递到 channel 异步处理
    }
}
```

适合：状态码统计、行为分析、审计/告警。**严禁在这里做阻塞 I/O**（会直接拖慢请求收尾）。

### 3.3 OnBlock（可选）

当 WAF 引擎自身拦截请求时通知插件（纯通知，无返回值，不改拦截响应）：

```go
// blockType 取值：acl / ua / ja4 / cc / rule
func OnBlock(r *http.Request, blockType, ruleID, clientIP string) {
    // 记录、投递异步队列、给外部 SOC 发事件
}
```

- `blockType`：`acl`（IP 黑白名单）、`ua`（User-Agent 检查）、`ja4`（JA4 指纹）、`cc`（CC 防护）、`rule`（规则引擎）；
- `ruleID`：命中规则/条目的 ID（如规则 ID、ACL 条目 ID 等，视来源而定）；
- `clientIP`：引擎已解析好的客户端 IP（遵循信任代理链规则）。

### 3.4 OnResponseHeaders（可选）

在响应头即将写回客户端、尚未 `WriteHeader` 前调用。插件可以直接修改 `resp.Header`，
返回值 `true` 表示希望继续检查响应体（多个插件按 OR 聚合）。

```go
func OnResponseHeaders(r *http.Request, resp *http.Response) bool {
    resp.Header.Set("X-Protected-By", "FoxWAF")
    resp.Header.Del("Server")
    return false // 不需要检查响应体
}
```

门控：即使某个插件返回 `true`，是否真的读 body 仍由内容类型白名单与体积上限决定（见 3.5）。
典型用途：注入 CSP / HSTS、删除敏感响应头、响应合规 masked 处理。

### 3.5 OnResponseBody（可选）

响应体检测。触发条件（全部满足）：

- 有插件在 `OnResponseHeaders` 返回了 `true`（`wantBody` OR 聚合）；
- 响应状态码为 `200`；
- 非流式响应、上游未使用压缩（`Content-Encoding` 为空）；
- 内容类型在白名单内：`text/html`、`text/plain`、`text/xml`、`application/json`、`application/xml`、`application/xhtml+xml`（忽略 `;` 后的参数）；
- body 大小在 `32KB` 上限内（常量 `pluginRespBodyMaxBytes`，与观察室的 body 上限独立）。

```go
func OnResponseBody(r *http.Request, statusCode int, contentType string,
    body []byte, truncated bool) bool {
    if bytes.Contains(body, []byte("敏感词")) {
        return true // 命中：buffered 分支会改写为拦截页
    }
    return false
}
```

两种分支语义不同：

- **buffered 分支**（响应体已完整在内存、尚未写出）：返回 `true` **可阻断**，
  引擎改写为拦截页并记 `attack_type=plugin` 的攻击日志；
- **passthrough 分支**（响应头已发出）：只能**观察**，返回值不构成阻断，
  可用于告警 / 打点 / 拉黑 IP（自行调用 `addACLBlock`）。该分支不写攻击日志，避免虚报拦截数。
- `truncated=true` 表示 body 超过上限，只给了前缀部分。

---

### 3.6 宿主能力：SetHostAPI（可选但推荐）

主进程在加载时调用 `SetHostAPI` 注入三个能力（未导出则静默跳过，向下兼容）：

```go
var (
    hostAddACLBlock   func(ip, source, desc string, expireUnix int64) error
    hostIsWhitelisted func(ip string) bool
    hostGetClientIP   func(r *http.Request) string
)

func SetHostAPI(
    addACLBlock func(ip, source, desc string, expireUnix int64) error,
    isWhitelisted func(ip string) bool,
    getClientIP func(r *http.Request) string,
) {
    hostAddACLBlock = addACLBlock
    hostIsWhitelisted = isWhitelisted
    hostGetClientIP = getClientIP
}
```

| 能力 | 行为 |
|---|---|
| `addACLBlock(ip, source, desc, expireUnix)` | 把 IP 以 `global+ip+block` 写入中央 ACL，带 TTL（Unix 秒）。同 `(source, ip)` 幂等刷新；自动条目硬上限 5000 条，防写爆；自动清理任务只清插件写入的自动条目，手工规则不受影响 |
| `isWhitelisted(ip)` | **零信任**：恒返回 `false`。不要依赖它跳过 ACL/规则 |
| `getClientIP(r)` | 按引擎信任代理链解析的真实客户端 IP，勿自行解析 `X-Forwarded-For` |

使用建议：

- 写 ACL 时用「插件名」做 `source`，方便面板筛选与追溯；
- 拉黑应有去重/速率控制，避免刷爆 5000 条上限；
- 拦截行为尽量通过 ACL 托管，用户能在面板统一查看、删除、观察。

---

### 3.7 日志：SetPluginLogger（必需）

每个插件**必须**导出 `SetPluginLogger`，否则加载直接失败（`插件缺少 SetPluginLogger 日志接口`）：

```go
var emitLog func(level, event, ip string, fields map[string]any)

func SetPluginLogger(emit func(level, event, ip string, fields map[string]any)) {
    emitLog = emit
}
```

参数：

| 字段 | 类型 | 说明 |
|---|---|---|
| `level` | string | `block` / `hit` / `warn` / `info` / `error` 之一 |
| `event` | string | 事件名，如 `ua_empty`、`scan_detected` |
| `ip` | string | 关联 IP（可空） |
| `fields` | map[string]any | 任意 JSON 可序列化附加字段；`fields["host"]` 会被提升为事件的独立 `host` 字段（面板按站点分组展示） |

事件进入环形缓冲（500 条）与实时通道（4096），按 40ms / 64 条批量派发；
前端经 WebSocket 实时看到。建议 `fields` 至少带上 `msg` / `reason` 等可读字段。

---

### 3.8 SetPluginConfig：阈值注入（可选）

`plugin.yaml` 里给某插件写了 `options`（整数 map）时，加载阶段会调用：

```go
func SetPluginConfig(options map[string]int) {
    if v := options["depth_limit"]; v >= 2 && v <= 100 {
        // 使用配置值
    }
}
```

- 签名必须严格是 `func(map[string]int)`，否则加载报错（`SetPluginConfig 签名不正确`）；
- `plugin.yaml` 有 `options` 但插件没导出该函数 → `插件 X 配置了 options 但未导出 SetPluginConfig`；
- 未配置 `options` 时不会调用；建议在函数内做范围校验与默认值兜底。

内置示例：`graphql-guard` 的 `options`：

```yaml
    graphql-guard:
        order: 9
        enabled: true
        position: before_waf
        options:
            depth_limit: 10      # 2..100
            alias_limit: 20      # 1..1000
            field_limit: 500     # 10..10000
            batch_limit: 10      # 1..1000
```

---

## 4. 配置：plugin.yaml

主进程在启动与 reload 时读取插件配置。配置来源优先级：

1. `cfg.PluginConfigPath`（程序配置里显式指定）；
2. 环境变量 `WAF_PLUGIN_CONFIG`；
3. 插件目录下的 `plugin.yaml`；
4. Docker 部署默认写入持久化目录 `data/plugin.yaml`（首次从内置默认复制），避免镜像升级覆盖。

字段：

```yaml
plugins:
    myplugin:
        order: 10              # 同位置内的执行顺序，数字越小越早；0 合法
        enabled: true          # 是否启用
        position: before_waf   # front / before_cc / before_waf / before_origin / after
        sites: [1, 2]          # 站点作用域；缺省/空数组 = 所有站点
        options:               # 注入 SetPluginConfig 的整数阈值，可省略
            depth_limit: 10
```

### 站点级作用域 `sites`

- `sites` 为空 / 未配置：插件对所有站点生效；
- `sites: [id...]`：仅对匹配站点的请求生效——引擎按请求 `Host` 解析出站点 ID，
  不在列表内则跳过该插件；请求 Host 未匹配任何站点时，站点作用域插件一律跳过。
- 适合多站点部署下的分租户策略、灰度切换、A/B 实验。

### 插件配置目录

插件目录解析优先级：

1. `cfg.PluginDir`；
2. 环境变量 `WAF_PLUGINS_DIR`；
3. 默认 `plugins`（Docker 里是 `/app/plugins`，持久化卷另见部署文档）。

---

## 5. 目录结构与约束

一个插件包是一个目录 `<name>-<version>/`：

```
myplugin-1.0.0/
├── source/
│   └── main.go          # Go 源码（package main）
├── version.json         # 版本与能力声明
├── README.md             # 面板里展示的插件说明
└── plugin.so             # 编译产物（必须叫 plugin.so）
```

校验规则（加载 / 导入时强制）：

| 约束 | 说明 |
|---|---|
| 目录名 | 必须为 `<name>-<version>`；`name` 正则 `^[a-zA-Z][a-zA-Z0-9_-]{0,63}$`，`version` 正则 `^[a-zA-Z0-9._-]{1,32}$` |
| `.so` 文件名 | 必须是 `plugin.so` |
| `version.json` | 必须包含 `version` 与 `features`（features 非空数组）；`name` 可省略，省略时从目录名推导 |
| 名称一致 | `version.json` 的 `version` 必须等于目录后缀版本；`Init` 返回的 `name` 必须等于目录名前缀 |
| README.md | 导入 zip 必需（面板展示） |
| 重名 | 同名插件禁止重复加载 |
| 大小 | zip 上传 / URL 下载均限制 50MB |

### 禁止导出的符号

加载时主进程会检查插件是否导出了内部关键符号，命中即拒绝加载（`插件安全检查失败`）：

```
RULES  cfg  db  actrieManager  ccManager  plugins  pluginMutex
staticFiles  ruleFiles  username  password  jsonTokenKey
EnableAntiCrawler  EnableUserAgentCheck  RuleMatchRate  EnableAntiDevTools
FeedbackWafEnabled  FeedbackCcEnabled  FeedbackAclEnabled  NotFoundPage
```

原因：这些符号是引擎内部状态 / 鉴权凭据，插件若引用会造成越权、状态竞争或绕过。

---

## 6. 构建与导入

### 6.1 面板上传（推荐）

面板 → 插件管理 → 导入插件。两种请求形态：

- **JSON**（走 `/api` 加密信封）：`{"filename":"my.zip","b64":"<base64(zip)>"}`；
- **multipart/form-data**（已弃用，仅作内部向后兼容）。

主进程执行：

1. 解压到临时目录（校验 zip slip / 符号链接 / 文件数量 / 总大小）；
2. 校验目录结构、`version.json`、命名正则；
3. 用**主进程相同的 Go 工具链**编译：生成临时 `go.mod`（`module pluginmod` + `go <runtime 版本>`），
   在 `source/` 下执行 `CGO_ENABLED=1 GO111MODULE=on go build -buildmode=plugin -o plugin.so .`，
   超时 120s，不加 `-trimpath`；
4. 校验 `plugin.Open` + `Init` 可加载；
5. 成功后写入 `plugins/<name>-<version>/` 并触发热加载，返回编译日志（失败时附带前 4000 字符错误输出）。

### 6.2 通过 URL 导入

`POST /api/plugins/import-url`，body `{"url":"..."}`：

- `http://` / `https://`：下载 zip，带 SSRF 防护（拒绝环回 / 私网 / 链路本地 / 多播 / 未指定地址的字面量 IP），
  下载耗时上限 60s，文件严格小于 50MB；
- `builtin://<pkgdir>`：用于插件市场一键安装，直接重载已内置在插件目录的包，不重新构建。

### 6.3 本地构建

```bash
cd myplugin-1.0.0/source
CGO_ENABLED=1 GO111MODULE=on go build -buildmode=plugin -o ../plugin.so .
```

- **不要加 `-trimpath`**（Go plugin 对路径元信息敏感，加可能导致 ABI 校验失败）；
- Go 工具链版本必须与运行中的 WAF 主程序一致 —— 当前构建使用官方 `go1.24.9`
  （`go.mod` 的 toolchain 也是 `go1.24.9`）；以 `GET /api/plugins/marketplace` 返回的
  `required_go` / `current_go` 为准；
- 依赖版本同样需要匹配。

---

## 7. 管理 API 与事件 API

所有接口都要已激活 Pro 并带登录态 cookie。

### 管理 API

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/plugins` | 插件列表（含 `count` / `loaded_count` / `failed_count`） |
| GET | `/api/plugins/config` | 读取 `plugin.yaml` 原文 |
| POST | `/api/plugins/config` | 写入 `plugin.yaml` 并重载 |
| POST | `/api/plugins/reload` | 重新扫描并加载插件 |
| POST | `/api/plugins/:name/toggle` | `{"enabled": true|false}`（字段必填） |
| POST | `/api/plugins/:name/order` | `{"order": 10, "position": "before_waf"}`（position 可省） |
| PUT | `/api/plugins/:name/sites` | `{"sites": [1, 2]}` |
| DELETE | `/api/plugins/:name` | 移除插件、删包目录、同步配置（失败项也可删） |
| GET | `/api/plugins/marketplace` | 市场条目 + `required_go` / `current_go` |
| POST | `/api/plugins/upload` | `{"filename": "...", "b64": "..."}` |
| POST | `/api/plugins/import-url` | `{"url": "..."}` |

写入类接口若配置文件落盘失败，会在响应里带 `warning`（如「重启后可能恢复」）。

### 事件 API

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/plugins/events/ws` | WebSocket 实时事件流（支持 cookie 鉴权） |
| GET | `/api/plugins/events/recent` | 最近事件（`events` / `dropped` / `subs`） |
| GET | `/api/plugins/events/stats` | 每插件统计：`total` / `block` / `hit` / `warn` / `error` / `last_active` / 近 60 分钟分桶 |
| POST | `/api/plugins/events/clear` | 清空事件缓冲与统计 |

事件结构（`PluginEvent`）：`t`（Unix ms）、`plugin`、`level`、`event`、`ip`、
`host`（由 `fields["host"]` 提升）、`msg`、`fields`。

---

## 8. 内置插件

仓库 `plugins/` 目录下提供 9 个开箱即用的插件（示例配置全部挂在 `before_waf`）：

| 插件 | 能力 | 用到的导出符号 |
|---|---|---|
| `ai-shield` | AI 爬虫 UA 黑名单 + Prompt Injection 检测 | 基础 + `SetHostAPI` |
| `auth-guard` | 登录端点密码爆破防护（滑动窗口计数 → 写 ACL 拉黑） | 含 `AfterResponse` |
| `cloud-ssrf` | 云元数据地址与危险协议拦截 | 基础 + `SetHostAPI` |
| `filename-validator` | multipart 文件名危险字符 / 路径穿越检测 | 基础 |
| `graphql-guard` | GraphQL 深度 / 别名 / 字段数 / 批量限制 | 含 `SetPluginConfig`（options 注入） |
| `scan-guard` | 目录扫描 / 4xx 爆破识别 → 自动 ACL 拉黑 | 含 `AfterResponse` |
| `smuggler-guard` | 请求走私（CL/TE 冲突等）检测 | 基础 |
| `tool-fingerprint` | 扫描器 UA / 指纹识别 | 基础 |
| `useragent-validator` | UA 缺失 / 超长 / 关键词检测 | 基础 |

「基础」= `Init` / `Handler` / `SetHostAPI` / `SetPluginLogger`。
插件市场接口当前内置 2 个官方条目（`filename-validator`、`useragent-validator`），
其余插件随仓库源码提供，可自行构建 / 放进插件目录后 reload。

参考实现与完整源码：仓库 `plugins/<name>-1.0.0/source/main.go`。

---

## 9. 安全与性能约定

**安全**

- 插件运行在 WAF 进程内、等同本机代码执行权限，只加载来源可信的构建产物；
- 禁止导出内部符号（见 §5），否则拒绝加载；
- 所有外部输入（Header、路径、body）都视为不可信；`getClientIP` 用宿主 API，不要自己解析 `X-Forwarded-For`；
- 写 ACL 用固定 `source` 并做幂等，注意 5000 条自动条目上限。

**性能**

- 热路径不加锁阻塞、不做网络 I/O；重活放 goroutine + channel 异步；
- 正则 / 大图 / 列表等尽可能预编译、预加载（`//go:embed`）；
- `AfterResponse` 与 `OnBlock` 只做轻量动作；
- `OnResponseBody` 只有白名单内容类型且 ≤32KB 才会触发，不要指望它看大响应；
- 每个请求可能走多个钩子，注意原子计数和对象复用，避免额外分配。

---

## 10. 调试与常见问题

| 现象 / 报错 | 原因与处理 |
|---|---|
| `插件缺少Init函数` / `Init函数签名不正确` | 必须导出顶层 `func Init() (string, int, bool, func(http.ResponseWriter,*http.Request)(*http.Request,bool))` |
| `插件缺少 SetPluginLogger 日志接口` | 每个插件必须导出 `SetPluginLogger(func(level,event,ip string, fields map[string]any))` |
| `插件 X 配置了 options 但未导出 SetPluginConfig` | `plugin.yaml` 里配了 `options`，插件需导出 `func SetPluginConfig(map[string]int)` |
| `插件名称不匹配: Init=..., 目录名=...` | `Init().name` 必须等于目录名前缀 |
| `插件包 X 版本不一致` | `version.json` 的 `version` 必须等于目录后缀版本 |
| `插件文件名必须为 plugin.so` | 编译产物必须命名为 `plugin.so` |
| `插件名称已存在` | 同名插件只能加载一个；先删除旧版本（注意 `.so` 卸载需重启） |
| `插件安全检查失败` | 导出了 §5 列出的禁止符号，或 `plugin.Open` 失败 |
| 插件加载失败但找不到原因 | 先把插件放进 `plugins/` 目录，看 `POST /api/plugins/reload` 返回，或看 `pluginLoadErrors` 里的错误字段 |
| 上传 zip 被拒 | 检查：单顶层目录 `<name>-<version>`、含 `source/`、`version.json`、`README.md`、zip ≤ 50MB |
| 编译失败 | 工具链版本不一致、依赖缺失、加了 `-trimpath`；看响应里的编译日志 |
| 插件被拦截但无攻击日志 | 直通（passthrough）分支的响应体检测不写攻击日志；只有 buffered 阻断才记录 |
| 重载后没变化 | reload 不会卸载已加载 `.so`；新加目录会加载，替换/删除需重启进程 |

---

## 11. 反馈与贡献

- Issue：主仓库提交，带上 `plugin` 标签；
- 示例插件 PR：放在 `plugins/<name>-<ver>/` 下，附 `README.md` 与 `version.json`；
- 高性能 / 安全相关讨论可先发 QQ 群（见主 README）。

仓库地址：

- GitHub：https://github.com/foxwaf/foxwaf
- GitCode：https://gitcode.com/kabubu/foxwaf
