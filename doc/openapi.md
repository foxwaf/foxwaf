# FoxWAF OpenAPI 调用文档

> **版本**：v1  
> **协议**：HTTPS 强制（HTTP 请求直接被拒绝）  
> **授权**：PRO 专属，每次请求实时校验 PRO 状态，授权到期后所有 Key 立即失效

---

## 目录

[概述](#1-概述)

1. [快速开始](#2-快速开始)
2. [API Key 管理](#3-api-key-管理)
3. [作用域（Scopes）](#4-作用域scopes)
4. [请求格式](#5-请求格式)
5. [错误码](#6-错误码)
6. [限流](#7-限流)
7. [接口列表](#8-接口列表)
  - [ACL 规则](#81-acl-规则)
  - [CC 防护](#82-cc-防护)
  - [自定义规则](#83-自定义规则)
  - [站点管理](#84-站点管理)
  - [攻击日志](#85-攻击日志)
  - [缓存管理](#86-缓存管理)
  - [规则管理](#87-规则管理)
  - [系统监控](#88-系统监控)
  - [观察室](#89-观察室)
  - [证书模板](#810-证书模板)
  - [插件管理](#811-插件管理)
  - [WAF 协议设置](#812-waf-协议设置)
  - [全局设置](#813-全局设置)
  - [反馈管理](#814-反馈管理)
  - [Let's Encrypt](#815-lets-encrypt)
  - [统计 & 健康检查](#816-统计--健康检查)
  - [辅助接口（经 OpenAPI 仍需 Key 与 scope）](#817-辅助接口经-openapi-仍需-key-与-scope)
8. [屏蔽接口说明](#9-屏蔽接口说明)
9. [安全说明](#10-安全说明)

---

## 1. 概述

FoxWAF OpenAPI 通道允许 **PRO 用户**通过 API Key 直接调用 WAF 管理接口，无需面板登录，适合脚本自动化、监控系统、CI/CD 集成等场景。

**核心特性：**

- Bearer Token 鉴权，调用方式与主流云厂商一致
- 细粒度 Scope 权限控制（按模块 + 读/写）
- 每次请求实时验证 PRO 授权，降级后立即失效
- 与面板加密通道完全独立，互不影响
- 屏蔽高危操作（升级/重启/面板配置/订单），防止 Key 泄漏导致的严重损失

**入口：**

```
https://<WAF管理地址>:<端口>/openapi/v1/<path>
```

---

## 2. 快速开始

### 2.1 生成 API Key

1. 登录 FoxWAF 管理面板
2. 进入 **系统设置** → **OpenAPI 密钥** 卡片
3. 点击「**+ 生成密钥**」
4. 填写名称、选择作用域、可选设置过期时间
5. 点击「**生成**」→ **弹窗一次性展示完整 Key，立即复制保存，关闭后无法再查看**

### 2.2 发起第一个请求

```bash
WAF="https://127.0.0.1:8088"
KEY="fwk_你的前缀_你的secret"

# 查询 ACL 规则列表
curl -k \
  -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/acl/rules"
```

> `-k` 用于跳过自签名证书验证，生产环境建议配置可信证书后去掉此参数。

---

## 3. API Key 管理

### Key 格式

```
fwk_<前缀10位>_<secret32位>
```

示例：`fwk_lu2LAk9HFj_qL9ioS4cmjVhW7dEfBxzRpYKnuA1G`

### 面板操作


| 操作    | 说明                                                     |
| ----- | ------------------------------------------------------ |
| 生成    | 填写名称、作用域、过期时间，secret 仅创建时展示一次；作用域支持「全选 / 清空 / 仅只读」一键选择 |
| 禁用/启用 | 临时停用某个 Key，不删除记录                                       |
| 吊销    | 永久删除，立即生效，已有调用会收到 `invalid_key`                        |
| 吊销选中  | 勾选多个密钥后一键批量吊销                                          |
| 全部吊销  | 一键吊销当前全部密钥                                             |


> 列表中作用域较多时会自动折叠，点击 `+N` 可展开查看全部。

### 面板管理接口（经加密通道 `/api`，需登录）


| 方法     | 路径                             | 说明                                                   |
| ------ | ------------------------------ | ---------------------------------------------------- |
| GET    | `/api/openapi/keys`            | 列表                                                   |
| POST   | `/api/openapi/keys`            | 生成（返回明文 secret，仅一次）                                  |
| POST   | `/api/openapi/keys/:id/toggle` | 启用/禁用，Body `{"enabled":true/false}`                  |
| DELETE | `/api/openapi/keys/:id`        | 吊销单个                                                 |
| DELETE | `/api/openapi/keys`            | 批量吊销，Body `{"ids":[1,2,3]}`；全部吊销 Body `{"all":true}` |


### Key 列表字段说明


| 字段             | 说明                       |
| -------------- | ------------------------ |
| `name`         | 备注名称                     |
| `prefix`       | Key 前缀（显示为 `fwk_前缀_***`） |
| `scopes`       | 作用域列表                    |
| `enabled`      | 是否启用                     |
| `expire_at`    | 过期时间（Unix 秒，0 = 永不过期）    |
| `last_used_at` | 最近使用时间（30 秒异步持久化）        |


---

## 4. 作用域（Scopes）

创建 Key 时必须至少选择一个作用域。

### 作用域规则

- `write` 自动蕴含 `read`（有写权限即可读）
- `*` 为通配符，匹配所有模块
- GET/HEAD/OPTIONS 请求需要 `read`，POST/PUT/DELETE 需要 `write`

### 预设作用域


| Scope                | 说明             |
| -------------------- | -------------- |
| `*:read`             | 全部模块只读         |
| `*:write`            | 全部模块读写（含 read） |
| `acl:read`           | ACL 规则只读       |
| `acl:write`          | ACL 规则读写       |
| `cc:read`            | CC 防护只读        |
| `cc:write`           | CC 防护读写        |
| `custom-rules:read`  | 自定义规则只读        |
| `custom-rules:write` | 自定义规则读写        |
| `site:read`          | 站点管理只读         |
| `site:write`         | 站点管理读写         |
| `attack:read`        | 攻击日志只读         |
| `attack:write`       | 攻击日志读写         |
| `cache:read`         | 缓存管理只读         |
| `cache:write`        | 缓存管理读写         |
| `rule:read`          | 规则管理只读         |
| `rule:write`         | 规则管理读写         |
| `monitor:read`       | 系统监控只读         |
| `monitor:write`      | 系统监控读写         |
| `traffic:read`       | 流量统计只读         |
| `traffic:write`      | 流量统计读写         |
| `stats:read`         | 汇总统计只读         |
| `stats:write`        | 汇总统计读写         |
| `obs:read`           | 观察室只读           |
| `obs:write`          | 观察室读写           |
| `plugins:read`       | 插件管理只读         |
| `plugins:write`      | 插件管理读写         |
| `waf:read`           | WAF 设置只读         |
| `waf:write`          | WAF 设置读写         |
| `feedbacks:read`     | 反馈管理只读         |
| `feedbacks:write`    | 反馈管理读写         |
| `letsencrypt:read`   | 证书签发只读         |
| `letsencrypt:write`  | 证书签发读写         |
| `settings:read`      | 全局设置只读         |
| `settings:write`     | 全局设置读写         |

> 以上即面板「创建密钥」弹窗里可勾选的全部预设（与前端 `scopeLabels` 一一对应）。
>
> 服务端**不校验模块名白名单**，只校验冒号后必须是 `read` / `write` / `*`，因此模块名可手写：`cert`、`cert-template`、`realtime`、`qrcode`、`captcha`、`config`、`ping`、`maintenance-server` 等同样有效（见下表）。`write` 蕴含 `read`。


### 作用域与接口模块的对应关系


| 接口路径前缀                                                                | 所需模块                            |
| --------------------------------------------------------------------- | ------------------------------- |
| `/openapi/v1/acl/*`                                                   | `acl`                           |
| `/openapi/v1/cc/*`                                                    | `cc`                            |
| `/openapi/v1/custom-rules/*`                                          | `custom-rules`                  |
| `/openapi/v1/sites`, `/openapi/v1/site/*`, `/openapi/v1/health*`      | `site`                          |
| `/openapi/v1/attack/*`                                                | `attack`                        |
| `/openapi/v1/cache/*`                                                 | `cache`                         |
| `/openapi/v1/rule*`, `/openapi/v1/rules*`                             | `rule`                          |
| `/openapi/v1/monitor/*`, `/openapi/v1/traffic/*`, `/openapi/v1/stats` | `monitor` / `traffic` / `stats` |
| `/openapi/v1/obs/*`                                                   | `obs`                           |
| `/openapi/v1/cert-template*`                                          | `cert-template`                 |
| `/openapi/v1/plugins/*`                                               | `plugins`                       |
| `/openapi/v1/waf/*`                                                   | `waf`                           |
| `/openapi/v1/settings`                                                | `settings`                      |
| `/openapi/v1/feedbacks`                                               | `feedbacks`                     |
| `/openapi/v1/letsencrypt/*`                                           | `letsencrypt`                   |
| `/openapi/v1/cert/*`                                                  | `cert`                          |
| `/openapi/v1/realtime/*`                                              | `realtime`                      |
| `/openapi/v1/qrcode`                                                  | `qrcode`                        |
| `/openapi/v1/ping`, `/openapi/v1/config`, `/openapi/v1/maintenance-server*`, `/openapi/v1/captcha/*`, `/openapi/v1/waf/language` | 仍需 Key，按首段取模块（`ping` / `config` / `maintenance-server` / `captcha` / `waf`） |


> 如果不确定需要哪些模块，可以直接使用 `*:read` 或 `*:write`。

---

## 5. 请求格式

### 请求头

```
Authorization: Bearer <api_key>
Content-Type: application/json   # POST/PUT/DELETE 时需要
```

### 路径映射

```
/openapi/v1/<path>  →  内部 /api/<path>
```

示例：

```
/openapi/v1/acl/rules       → /api/acl/rules
/openapi/v1/cc/rules/5      → /api/cc/rules/5
/openapi/v1/sites           → /api/sites
```

### 查询参数

分页接口需要传 `page` 和 `page_size`：

```bash
curl -k -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/attack/logs?page=1&page_size=20"
```

---

## 6. 错误码

所有错误响应格式：

```json
{
  "error": "错误描述",
  "code": "error_code"
}
```


| HTTP 状态 | code                   | 原因                           |
| ------- | ---------------------- | ---------------------------- |
| `401`   | `missing_token`        | 缺少 `Authorization: Bearer` 头 |
| `401`   | `invalid_key`          | Key 不存在或 secret 错误           |
| `403`   | `https_required`       | 使用了 HTTP 而非 HTTPS            |
| `403`   | `key_disabled`         | Key 已被手动禁用                   |
| `403`   | `key_expired`          | Key 已超过设定的过期时间               |
| `403`   | `pro_required`         | PRO 授权到期或无效，实时检测             |
| `403`   | `scope_denied`         | Key 作用域不含所需权限                |
| `403`   | `endpoint_not_exposed` | 该路径不对外开放（敏感模块）               |
| `429`   | `rate_limited`         | 触发限流（每 Key 每 60 秒上限 120 次）   |


---

## 7. 限流

- 粒度：**每个 API Key 独立计数**
- 窗口：**60 秒固定窗口**
- 上限：**120 次 / 60 秒**
- 触发后响应：HTTP 429 + `{"code":"rate_limited"}`

---

## 8. 接口列表

> 以下示例均使用：
>
> ```bash
> WAF="https://127.0.0.1:8088"
> KEY="fwk_你的前缀_你的secret"
> ```

### 通用响应约定

- **写操作成功**：统一返回 `{"message":"...成功"}`，创建类接口额外带资源 ID（如 `{"id":16,"message":"ACL 规则添加成功"}`、`{"rule_id":"...","rule":{...}}`）。
- **读操作**：返回对应的数据对象（见各接口「响应示例」）。
- **Pro 门控**：CC 防护、自定义规则、观察室等 PRO 功能在授权失效时返回 `403`：
  ```json
  {"error": "此功能需要 Pro 授权", "pro_required": true}
  ```
- **鉴权/限流失败**：见 [6. 错误码](#6-错误码) 与 [7. 限流](#7-限流)。

> 下文响应示例均为真实接口返回（节选），字段以实际版本为准。

---

### 8.1 ACL 规则

#### 查询规则列表

```bash
GET /openapi/v1/acl/rules
```

```bash
curl -k -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/acl/rules"
```

**响应示例：**

```json
{
  "rules": [
    {
      "id": 1,
      "type": "global",
      "rule_type": "ip",
      "pattern": "1.2.3.4",
      "action": "block",
      "enabled": true,
      "description": "恶意 IP"
    }
  ]
}
```

---

#### 添加规则

```bash
POST /openapi/v1/acl/rules
```

**请求体：**


| 字段            | 类型     | 必填  | 说明                                   |
| ------------- | ------ | --- | ------------------------------------ |
| `type`        | string | ✓   | `global`（全局）或 `host`（按域名）            |
| `rule_type`   | string | ✓   | `ip`、`ua`、`url`、`header`、`country` 等 |
| `pattern`     | string | ✓   | 匹配内容                                 |
| `action`      | string | ✓   | `block`（拦截）或 `allow`（放行）             |
| `enabled`     | bool   | ✓   | 是否启用                                 |
| `host`        | string | 条件  | `type=host` 时必填                      |
| `description` | string |     | 备注                                   |


```bash
# 封禁 IP
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"type":"global","rule_type":"ip","pattern":"1.2.3.4","action":"block","enabled":true,"description":"恶意扫描"}' \
  "$WAF/openapi/v1/acl/rules"

# 按域名封禁 UA
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"type":"host","host":"example.com","rule_type":"ua","pattern":"sqlmap","action":"block","enabled":true}' \
  "$WAF/openapi/v1/acl/rules"
```

**响应：**

```json
{"id": 10, "message": "ACL 规则添加成功"}
```

---

#### 更新规则

```bash
PUT /openapi/v1/acl/rules/:id
```

```bash
curl -k -X PUT \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"type":"global","rule_type":"ip","pattern":"1.2.3.4","action":"allow","enabled":true}' \
  "$WAF/openapi/v1/acl/rules/10"
```

---

#### 启用 / 禁用规则

```bash
POST /openapi/v1/acl/rules/:id/toggle
```

```bash
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled": false}' \
  "$WAF/openapi/v1/acl/rules/10/toggle"
```

---

#### 删除规则

```bash
DELETE /openapi/v1/acl/rules/:id
```

```bash
curl -k -X DELETE \
  -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/acl/rules/10"
```

---

### 8.2 CC 防护

#### 查询 CC 规则

```bash
GET /openapi/v1/cc/rules
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/cc/rules"
```

**响应示例：** `rules[]` 元素字段与「添加 CC 规则」请求体一致，并附带 `id`。

```json
{"count": 0, "rules": []}
```

---

#### 添加 CC 规则

```bash
POST /openapi/v1/cc/rules
```


| 字段             | 类型     | 必填  | 说明                    |
| -------------- | ------ | --- | --------------------- |
| `host`         | string | ✓   | 域名，`*` 匹配所有           |
| `path`         | string | ✓   | 路径前缀                  |
| `threshold`    | int    | ✓   | 时间窗口内最大请求数            |
| `window`       | int    | ✓   | 时间窗口（秒）               |
| `ban_duration` | int    | ✓   | 封禁时长（秒）               |
| `action`       | string | ✓   | `block` 或 `challenge` |
| `enabled`      | bool   | ✓   | 是否启用                  |


```bash
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "host": "*",
    "path": "/api/login",
    "threshold": 10,
    "window": 60,
    "ban_duration": 300,
    "action": "block",
    "enabled": true
  }' \
  "$WAF/openapi/v1/cc/rules"
```

---

#### 更新 / 删除 CC 规则

```bash
PUT  /openapi/v1/cc/rules/:id   # 更新（字段同添加）
DELETE /openapi/v1/cc/rules/:id  # 删除
```

---

#### CC 统计 & 日志

```bash
# 统计概览
GET /openapi/v1/cc/stats

# 日志列表（需分页参数）
GET /openapi/v1/cc/logs?page=1&page_size=20

# 清除所有 CC 日志
DELETE /openapi/v1/cc/logs
Body: {"all": true}

# 或按 ID 删除
DELETE /openapi/v1/cc/logs
Body: {"ids": [1, 2, 3]}

# 清空频率计数器
POST /openapi/v1/cc/clear-counters
```

```bash
curl -k -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/cc/logs?page=1&page_size=20"
```

`**/cc/stats` 响应示例：**

```json
{"total_blocked": 0, "today_blocked": 0, "active_attacks": 0, "top_blocked_ips": null, "rule_stats": null}
```

`**/cc/logs` 响应示例：**

```json
{"logs": null, "total": 0, "page": 1, "page_size": 20, "total_pages": 0}
```

`**/cc/clear-counters` 等写操作响应：** `{"message": "CC计数器已清空"}`（删除/更新同理：`{"message":"CC规则删除成功"}` / `{"message":"CC规则更新成功"}`）。

---

### 8.3 自定义规则

#### 查询规则列表

```bash
GET /openapi/v1/custom-rules
```

**响应示例：** `rules[]` 元素为规则对象（字段同添加请求体，附带 `ID`）。

```json
{"count": 0, "rules": []}
```

---

#### 添加自定义规则

```bash
POST /openapi/v1/custom-rules
```


| 字段         | 类型     | 必填  | 说明                      |
| ---------- | ------ | --- | ----------------------- |
| `name`     | string | ✓   | 规则名称                    |
| `method`   | string | ✓   | HTTP 方法，`any` 匹配所有      |
| `action`   | string | ✓   | `block`（拦截）             |
| `relation` | string | ✓   | `and`（全部满足）或 `or`（任一满足） |
| `judges`   | array  | ✓   | 判断条件列表                  |
| `enabled`  | bool   |     | 是否启用                    |


**judges 字段：**


| 字段         | 类型           | 说明                                                                                 |
| ---------- | ------------ | ---------------------------------------------------------------------------------- |
| `position` | string       | 检测位置：`uri`、`parameter_key`、`parameter_value`、`request_header`、`request_body`、`any` |
| `keyword`  | string       | 关键词（与 `content` / `rix` 三选一）                                                       |
| `content`  | string/array | 内容匹配                                                                               |
| `rix`      | string       | 正则表达式                                                                              |
| `negate`   | bool         | 是否取反                                                                               |


```bash
# 拦截 URI 包含 /.env 的请求
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "拦截敏感文件探测",
    "method": "any",
    "action": "block",
    "enabled": true,
    "relation": "or",
    "judges": [
      {"position": "uri", "keyword": "/.env"},
      {"position": "uri", "keyword": "/.git/config"},
      {"position": "uri", "keyword": "/wp-admin"}
    ]
  }' \
  "$WAF/openapi/v1/custom-rules"

# 正则匹配 SQL 注入特征
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "SQL 注入防护",
    "method": "any",
    "action": "block",
    "enabled": true,
    "relation": "and",
    "judges": [
      {"position": "parameter_value", "rix": "(?i)(union\\s+select|drop\\s+table|insert\\s+into)"}
    ]
  }' \
  "$WAF/openapi/v1/custom-rules"
```

**响应示例：**

```json
{"message": "自定义规则添加成功", "rule_id": "a1b2c3d4", "rule": {"name": "拦截敏感文件探测", "action": "block", "enabled": true, "...": "..."}}
```

---

#### 更新 / 启停 / 删除

```bash
PUT    /openapi/v1/custom-rules/:id          # 更新（字段同添加）
POST   /openapi/v1/custom-rules/:id/toggle   # 启用/禁用，Body: {"enabled": true/false}
DELETE /openapi/v1/custom-rules/:id          # 删除
```

**响应：** `{"message":"自定义规则更新成功"}` / `{"message":"自定义规则删除成功"}`。

---

#### 导出 / 导入 / 重载

```bash
# 导出为 ZIP 文件
GET /openapi/v1/custom-rules/export

# 从 ZIP 文件导入规则
POST /openapi/v1/custom-rules/import
Content-Type: multipart/form-data
表单字段: file（ZIP 文件）

# 重载内存规则（不需要重启）
POST /openapi/v1/custom-rules/reload
```

**响应：** `/export` 返回 `application/zip` 二进制（ZIP 包，含规则 JSON）；`/import` → `{"message":"自定义规则导入成功","count": N}`；`/reload` → `{"message":"自定义规则重新加载成功"}`。

```bash
# 下载规则备份
curl -k -H "Authorization: Bearer $KEY" \
  -o custom_rules_backup.zip \
  "$WAF/openapi/v1/custom-rules/export"

# 导入规则
curl -k -H "Authorization: Bearer $KEY" \
  -F "file=@custom_rules.zip" \
  "$WAF/openapi/v1/custom-rules/import"
```

---

### 8.4 站点管理

#### 查询站点列表

```bash
GET /openapi/v1/sites
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/sites"
```

**响应示例：**

```json
{
  "sites": [
    {
      "id": 1,
      "name": "主站",
      "domain": "example.com",
      "target_url": "http://127.0.0.1:8080",
      "status": 1,
      "enable_https": true
    }
  ]
}
```

---

#### 添加站点

```bash
POST /openapi/v1/site/add
Content-Type: application/json
```

**请求体（必填字段 `name` + `domain`）：**

```json
{
  "name": "主站",
  "domain": "example.com",
  "target_url": "http://127.0.0.1:8080",
  "enable_https": false,
  "enable_anti_devtools": false,
  "enable_anti_crawler": false,
  "enable_user_agent_check": false,
  "enable_cache": false,
  "enable_response_inspection": false,
  "enable_http2_upstream": true,
  "force_https_redirect": false,
  "load_balance_algorithm": ""
}
```

| 字段 | 类型 | 必填 | 默认 | 说明 |
|---|---|---|---|---|
| `name` | string | **是** | - | 站点名称 |
| `domain` | string | **是** | - | 站点域名（多域名可用逗号、分号、换行分隔） |
| `target_url` | string | 否 | `""` | 回源目标 URL（如 `http://127.0.0.1:8080`） |
| `enable_https` | bool | 否 | `false` | 是否启用 HTTPS（启用后自动生成自签名证书） |
| `force_https_redirect` | bool | 否 | `false` | 是否强制 HTTP→HTTPS 跳转 |
| `enable_http2_upstream` | bool | 否 | `true` | 回源是否启用 HTTP/2 |
| `enable_anti_devtools` | bool | 否 | `false` | Pro 专属：禁用开发者工具 |
| `enable_anti_crawler` | bool | 否 | `false` | Pro 专属：反爬虫 |
| `enable_user_agent_check` | bool | 否 | `false` | Pro 专属：UA 检测 |
| `enable_response_inspection` | bool | 否 | `false` | Pro 专属：响应检测 |
| `enable_cache` | bool | 否 | `false` | Pro 专属：启用缓存 |
| `load_balance_algorithm` | string | 否 | `""` | 负载均衡算法（Pro 专属） |

**cURL 示例：**

```bash
curl -k -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -X POST "$WAF/openapi/v1/site/add" \
  -d '{"name":"主站","domain":"example.com","target_url":"http://127.0.0.1:8080"}'
```

**响应示例：**

```json
{
  "message": "站点添加成功",
  "site": {
    "id": 1,
    "name": "主站",
    "domain": "example.com",
    "target_url": "http://127.0.0.1:8080",
    "status": 1,
    "enable_https": false,
    "enable_http2_upstream": true
  }
}
```

> **权限**：`site:write` scope。免费版限制最多 2 个站点，Pro 无限制。
>
> **`enable_https: true` 时**：自动生成自签名证书并绑定到该域名，证书随站点一同创建。

---

#### 站点证书信息

```bash
GET /openapi/v1/site/:id/certificate
GET /openapi/v1/site/:id/sm2-certs
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/site/1/certificate"
```

**响应示例：** 返回该站点的证书详情（标准证书 / SM2 证书的算法、有效期、颁发者等）。未启用 HTTPS 或无证书时返回相应提示。

---

#### 站点状态操作

```bash
# 启用/禁用站点
POST /openapi/v1/site/status
Body: {"id": 1, "status": 1}   # status: 1=启用, 0=禁用

# 开启/关闭 HTTPS
POST /openapi/v1/site/https
Body: {"id": 1, "enable_https": true}

# 更新站点配置
PUT /openapi/v1/site/update
Body: { 站点完整字段 }
```

**响应：** `/site/status` → `{"message":"站点启用成功","status":1}`；`/site/https` → `{"message":"站点证书更新成功","cert_type":"..."}`；`/site/update` → `{"message":"站点更新成功"}`。

---

#### 删除站点

```bash
POST /openapi/v1/site/delete
Body: {"id": 1}
```

```bash
curl -k -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -X POST "$WAF/openapi/v1/site/delete" \
  -d '{"id": 1}'
```

**响应示例：** `{"message":"站点删除成功"}`

> 删除站点会一并移除关联的上游服务器和证书绑定，操作不可恢复。

---

#### 带证书添加站点

```bash
POST /openapi/v1/site/add-with-cert
Content-Type: multipart/form-data
```

表单字段同「添加站点」的 JSON 字段，额外附加证书文件：

| 字段 | 类型 | 说明 |
|---|---|---|
| `<站点字段>` | string/bool | 同添加站点（`name`、`domain` 等，作为表单字段） |
| `cert_file` | file | TLS 证书 PEM 文件 |
| `key_file` | file | TLS 私钥 PEM 文件 |

```bash
curl -k -H "Authorization: Bearer $KEY" \
  -F "name=主站" -F "domain=example.com" \
  -F "target_url=http://127.0.0.1:8080" \
  -F "cert_file=@server.crt" -F "key_file=@server.key" \
  "$WAF/openapi/v1/site/add-with-cert"
```

**响应示例：** `{"message":"站点添加成功"}`

---

#### 更新站点证书

```bash
POST /openapi/v1/site/update-cert
Body: {"id": 1, "cert_name": "新证书"}
```

Body 可同时传 `cert_name`（面板已上传证书库中的名称）或直接传 `cert_text` + `key_text`（PEM 文本）。

---

#### 站点证书操作

```bash
# 续期证书（重新签发自签名证书）
POST /openapi/v1/site/:id/renew-certificate

# 替换证书（上传新 PEM 替换现有证书）
POST /openapi/v1/site/:id/replace-certificate
Content-Type: multipart/form-data
表单字段: cert_file + key_file

# 移除证书（仅取消 HTTPS，不删除证书文件）
POST /openapi/v1/site/:id/remove-certificate
```

```bash
# 续期
curl -k -H "Authorization: Bearer $KEY" \
  -X POST "$WAF/openapi/v1/site/1/renew-certificate"

# 替换
curl -k -H "Authorization: Bearer $KEY" \
  -F "cert_file=@new.crt" -F "key_file=@new.key" \
  "$WAF/openapi/v1/site/1/replace-certificate"

# 移除
curl -k -H "Authorization: Bearer $KEY" \
  -X POST "$WAF/openapi/v1/site/1/remove-certificate"
```

---

#### SM2 证书绑定 / 移除

```bash
# 绑定 SM2 签名证书和加密证书
POST /openapi/v1/site/:id/sm2-certs
Body: {"sign_cert_id": 5, "enc_cert_id": 6}

# 移除 SM2 证书绑定
DELETE /openapi/v1/site/:id/sm2-certs
```

```bash
# 绑定
curl -k -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -X POST "$WAF/openapi/v1/site/1/sm2-certs" \
  -d '{"sign_cert_id": 5, "enc_cert_id": 6}'

# 移除
curl -k -H "Authorization: Bearer $KEY" \
  -X DELETE "$WAF/openapi/v1/site/1/sm2-certs"
```

> `sign_cert_id` / `enc_cert_id` 为面板证书库中已上传的 SM2 证书 ID。

---

#### 健康检查

```bash
GET /openapi/v1/health          # 所有站点健康状态
GET /openapi/v1/health/:id      # 单个站点健康检查
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/health"
```

**响应示例：**

```json
{
  "health_status": {
    "19": {"site_id": 19, "domain": "example.com", "is_alive": true, "status": 200, "latency": 2, "last_check": "2026-06-06 11:44:53"}
  },
  "timestamp": "2026-06-06 11:44:56"
}
```

#### 查询站点重定向

```bash
GET /openapi/v1/site/:id/redirects
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/site/1/redirects"
```

响应同时给出域名级与路径级两组规则，`redirects` 是 `domain_redirects` 的兼容别名（1.7.8 初版字段名）。

```json
{
  "redirects": [],
  "domain_redirects": [
    {"id": 1, "site_id": 1, "source_domain": "old.example.com", "target_domain": "new.example.com", "status": 1, "created_at": "2026-06-06 11:44:56", "updated_at": "2026-06-06 11:44:56"}
  ],
  "path_redirects": [
    {"id": 3, "site_id": 1, "source_path": "/a", "target_path": "/b", "status": 1, "created_at": "2026-06-06 11:44:56", "updated_at": "2026-06-06 11:44:56"}
  ],
  "enable_https": true,
  "force_https_redirect": false,
  "count": 3
}
```

> `count` = 域名规则数 + 路径规则数 + `force_https_redirect`（开启计 1）。站点不存在返回 `404`，站点 ID 非法返回 `400`。

#### 新增域名重定向

```bash
POST /openapi/v1/site/:id/redirects
```

```bash
curl -k -X POST "$WAF/openapi/v1/site/1/redirects" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"source_domain":"old.example.com","target_domain":"new.example.com"}'
```

成功返回 **`201 Created`**（不是 200）：`{"message":"域名重定向已添加","redirect":{...}}`。
`source_domain` / `target_domain` 均为必填；域名会先小写化并去掉结尾的点。每个站点最多 64 条，超出返回 `400`。

#### 更新 / 删除域名重定向

```bash
PUT    /openapi/v1/site/:id/redirects/:redirect_id
DELETE /openapi/v1/site/:id/redirects/:redirect_id
```

`PUT` Body 同新增，成功 `{"message":"域名重定向已更新","redirect":{...}}`；`DELETE` 成功 `{"message":"域名重定向已删除"}`。
`:redirect_id` 非数字或 ≤ 0 返回 `400 无效的规则 ID`。

#### 新增 / 更新 / 删除路径重定向

```bash
POST   /openapi/v1/site/:id/path-redirects
PUT    /openapi/v1/site/:id/path-redirects/:redirect_id
DELETE /openapi/v1/site/:id/path-redirects/:redirect_id
```

```bash
curl -k -X POST "$WAF/openapi/v1/site/1/path-redirects" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"source_path":"/old-path","target_path":"/new-path"}'
```

Body 字段为 `source_path` / `target_path`（均必填）。`POST` 成功同样返回 **`201`**。
路径重定向是站点级 **301**，匹配只看 URL path，原查询参数会保留。每个站点最多 64 条。

#### 设置 HTTPS 强制跳转

```bash
PUT /openapi/v1/site/:id/https-redirect
```

```bash
curl -k -X PUT "$WAF/openapi/v1/site/1/https-redirect" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled":true}'
```

成功 `{"message":"HTTPS 重定向已更新","enabled":true}`。
站点未启用 HTTPS 时开启会返回 `400 请先为站点启用 HTTPS 并配置证书`。

#### 一键切换站点模式

```bash
POST /openapi/v1/site/mode
```

```bash
curl -k -X POST "$WAF/openapi/v1/site/mode" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"id":1,"pure_reverse_proxy":true}'
```

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `id` | int | 是 | 站点 ID |
| `pure_reverse_proxy` | bool | 否 | 目标模式；**省略则取反当前模式** |

成功 `{"message":"已切换为纯反代模式","pure_reverse_proxy":true}`。
该接口只改 `pure_reverse_proxy` 单字段，刻意保留其它防护开关（纯反代运行时会跳过它们，切回防火墙模式后原配置不丢失）。切换后会清理该域名的静态缓存。

---

### 8.5 攻击日志

#### 查询攻击日志

```bash
GET /openapi/v1/attack/logs?page=1&page_size=20
```

**可选查询参数：**


| 参数           | 说明             |
| ------------ | -------------- |
| `page`       | 页码（必填，min=1）   |
| `page_size`  | 每页条数（必填，1-100） |
| `host`       | 按域名过滤          |
| `client_ip`  | 按客户端 IP 过滤     |
| `method`     | 按 HTTP 方法过滤    |
| `rule_id`    | 按规则 ID 过滤      |
| `hash`       | 按追踪哈希过滤        |
| `rule_name`  | 按规则名称过滤        |
| `attack_type`| 按攻击通道过滤：`rule`/`cc`/`acl`/`crawler`/`response_content`/`sql_engine` |
| `start_time` | 开始时间（Unix 秒）   |
| `end_time`   | 结束时间（Unix 秒）   |
| `search`     | 简单搜索（向后兼容，匹配规则名/命中值） |
| `search_query`| 搜索语句（新功能，支持 `hash:`/`ip:`/`域名:`/`方法:` 等字段与 Base64 字段过滤） |


```bash
curl -k -H "Authorization: Bearer $KEY" \
  "$WAF/openapi/v1/attack/logs?page=1&page_size=20&host=example.com"
```

**响应示例：**

```json
{
  "logs": [
    {
      "id": 1896080,
      "method": "GET",
      "url": "example.com/",
      "host": "example.com",
      "headers": "User-Agent: ...",
      "body": "",
      "rule_name": "[scan-guard] scan-guard: 30 次 4xx / 10s",
      "rule_id": "acl_15",
      "category": "ACL-访问控制",
      "description": "命中自定义访问控制规则…",
      "matched_value": "RuleType: ip, Pattern: 1.2.3.4",
      "client_ip": "1.2.3.4",
      "attack_type": "acl",
      "hash": "d37f3c4a...",
      "proto": "HTTP/1.1",
      "ja4": "t13_2ade2a_425d33_cc2aae",
      "ja4_family": "curl",
      "ja4_risk": "low",
      "geoip": {
        "country_code": "US",
        "country_name": "United States",
        "city_name": "...",
        "is_private": false
      },
      "created_at": "2026-06-02 18:05:12"
    }
  ],
  "total": 1, "page": 1, "page_size": 20
}
```

> **响应字段说明：**
> - `attack_type`：攻击通道，取值 `rule`（规则引擎）/ `cc`（CC 防护）/ `acl`（访问控制）/ `crawler`（反爬）/ `response_content`（响应内容检测）/ `sql_engine`（SQLAI 引擎检测）。
> - `ja4`：JA4 TLS 指纹，仅 HTTPS 连接时有值（HTTP 请求为空）。
> - `ja4_family`：JA4 指纹所属家族（来自内置情报库 `ja4.json`），情报库未收录时为空。
> - `ja4_risk`：家族风险指标：`high` / `medium` / `low`；情报未收录时为空。
> - `geoip`：客户端地理位置（`country_code`/`country_name`/`city_name`/`is_private`）。

---

#### 攻击日志详情

```bash
GET /openapi/v1/attack/logs/:id
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/attack/logs/100"
```

**响应示例：** 返回单条攻击日志对象（字段同列表元素）。日志不存在时返回 `404`。

---

#### 攻击统计 & 导出

```bash
GET /openapi/v1/attack/stats              # 统计概览
GET /openapi/v1/attack/ip-groups?page=1&page_size=20  # 按 IP 分组
GET /openapi/v1/attack/export?format=json # 导出（format: json/csv）
DELETE /openapi/v1/attack/logs            # 删除日志（Body 可指定条件）
```

`**/attack/stats` 响应示例：**

```json
{
  "total_attacks": 500000, "today_attacks": 0,
  "top_rules": [{"rule_name": "[scan-guard] ...", "rule_id": "acl_15", "count": 500000}],
  "top_methods": [{"method": "GET", "count": 500000}],
  "hourly_stats": null
}
```

`**/attack/ip-groups` 响应示例：**

```json
{
  "groups": [
    {"client_ip": "1.2.3.4", "count": 500000, "first_seen": "...", "last_seen": "...",
     "attack_types": "acl", "hosts": "example.com",
     "geoip": {"country_code": "US", "country_name": "United States", "city_name": "...", "is_private": false}}
  ],
  "page": 1, "page_size": 20, "total": 1, "total_pages": 1
}
```

`**/attack/export**` 返回文件流（`format=json` → `application/json`，`format=csv` → `text/csv`）；`**DELETE /attack/logs**` 返回 `{"message":"删除成功","affected":N}`。

---

### 8.6 缓存管理

```bash
GET    /openapi/v1/cache/stats            # 缓存统计
GET    /openapi/v1/cache/stats/detail     # 详细统计
GET    /openapi/v1/cache/files            # 缓存文件列表
POST   /openapi/v1/cache/files            # 查询文件内容，Body: {"file": "/path"}
POST   /openapi/v1/cache/config           # 更新缓存配置
POST   /openapi/v1/cache/clear            # 清空缓存
DELETE /openapi/v1/cache/files/delete     # 删除指定缓存文件
POST   /openapi/v1/cache/js-obfuscate     # 启动缓存 JS 混淆任务
GET    /openapi/v1/cache/js-obfuscate/status # 查询 JS 混淆进度
```

```bash
# 更新缓存配置
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled": true, "ttl": 3600}' \
  "$WAF/openapi/v1/cache/config"
```

**响应：**

- `/cache/stats`、`/cache/stats/detail`：返回命中率、缓存条目数、占用空间等统计对象。
- `/cache/files`：GET 返回文件列表；POST 返回指定文件内容。
- `/cache/clear`：`{"message":"全部缓存已清空"}`（按站点：`{"message":"该站点缓存已清空","host":"..."}`）。
- `/cache/files/delete`：`{"message":"删除成功","affected":N}`。
- `/cache/js-obfuscate`：POST `{"host":"example.com"}` 启动混淆任务，返回 `{"message":"JS混淆任务已启动","task_id":"..."}`。`/status?host=...` 返回进度百分比和完成状态。

---

### 8.7 规则管理

```bash
GET /openapi/v1/rule/blockRuleId     # 查询当前被禁用的规则 ID 列表
GET /openapi/v1/rule/blocked/detail  # 查询单条被禁用规则详情（类型 / 名称 / 命中统计）
GET /openapi/v1/rules/reload         # 热重载 WAF 规则（不重启）
POST /openapi/v1/rules/status        # 批量更新规则启用状态
```

```bash
# 热重载规则
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/rules/reload"
```

**响应：**

- `/rule/blockRuleId`：`{"id": [], "rules": []}`（被禁用的规则 ID 列表）。
- `/rules/reload`：`{"message": "规则重新加载成功", "preserved_status": 609}`。
- `/rules/status`：`{"message": "规则状态更新成功"}`。

---

### 8.8 系统监控

```bash
GET /openapi/v1/monitor/system       # CPU/内存/负载等系统指标
GET /openapi/v1/monitor/connections  # 当前连接数
GET /openapi/v1/monitor/history      # 历史监控数据
GET /openapi/v1/traffic/trend        # 流量趋势
GET /openapi/v1/stats                # WAF 全局统计
```

`**/monitor/system` 响应示例：**

```json
{
  "port_stats": {"port_80_rate": "0 req/s", "port_443_rate": "0 req/s", "total_qps": "0 req/s"},
  "cpu_stats": {"usage_percent": "5.94%", "load_average_1": "0.27", "cores": 8},
  "memory_stats": {"total": "19.53 GB", "used": "3.73 GB", "available": "15.80 GB", "usage_percent": "19.10%"},
  "timestamp": "2026-06-06 11:44:57"
}
```

`**/monitor/connections`：** `{"connections": [{"protocol": "TCP", "local_port": "443", "state": "0A"}], "count": 2, "timestamp": "..."}`
`**/monitor/history`：** `{"timestamps": ["11:38:08", ...], "cpu_usage": [0.5, ...], "memory_usage": [13.77, ...], "connections": [0, ...]}`
`**/traffic/trend`：** `{"labels": ["2026-06-06T10:45:57+08:00", ...], "...": "各时间点的请求量/拦截量序列"}`

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/stats"
```

`**/stats` 响应示例：**

```json
{
  "total_requests": 125840,
  "blocked_requests": 312,
  "cache_hit_rate": "42.50%",
  "total_rules": 1500,
  "total_sites": 3,
  "client_ip": "127.0.0.1"
}
```

---

### 8.9 观察室

```bash
GET  /openapi/v1/obs/config          # 观察室配置
PUT  /openapi/v1/obs/config          # 更新配置
GET  /openapi/v1/obs/rules           # 观察规则列表
POST /openapi/v1/obs/rules           # 添加观察规则
PUT  /openapi/v1/obs/rules/:id       # 更新观察规则
DELETE /openapi/v1/obs/rules/:id     # 删除观察规则
GET  /openapi/v1/obs/records         # 观察记录列表
GET  /openapi/v1/obs/records/:id     # 观察记录详情
GET  /openapi/v1/obs/records/:id/raw # 原始请求/响应内容
POST /openapi/v1/obs/records/clear   # 清空观察记录
GET  /openapi/v1/obs/stats           # 观察统计
```

> 观察室为 PRO 功能，授权失效时统一返回 `{"error":"此功能需要 Pro 授权","pro_required":true}`。

**响应：** GET 类返回对应的配置 / 规则列表 / 记录列表 / 统计对象；写类返回 `{"message":"...成功"}`。

---

### 8.10 证书模板

```bash
GET    /openapi/v1/cert-templates       # 模板列表
POST   /openapi/v1/cert-template        # 添加模板
GET    /openapi/v1/cert-template/:id    # 模板详情
PUT    /openapi/v1/cert-template/:id    # 更新模板
DELETE /openapi/v1/cert-template/:id    # 删除模板
```

**响应：** 列表/详情返回模板对象；`添加` → `{"message":"证书模板创建成功","id":N}`；`更新` → `{"message":"证书模板更新成功"}`；`删除` → `{"message":"证书模板已删除"}`。

---

#### 证书文件上传 / 重载

```bash
POST /openapi/v1/cert/upload          # 上传证书到证书库，multipart/form-data
POST /openapi/v1/cert/reload          # 热重载所有证书到内存
```

| 字段 | 类型 | 说明 |
|---|---|---|
| `cert_file` | file | 证书 PEM 文件 |
| `key_file` | file | 私钥 PEM 文件 |
| `name` | string | 证书名称（可选） |

```bash
# 上传证书
curl -k -H "Authorization: Bearer $KEY" \
  -F "cert_file=@server.crt" -F "key_file=@server.key" \
  "$WAF/openapi/v1/cert/upload"

# 热重载
curl -k -H "Authorization: Bearer $KEY" \
  -X POST "$WAF/openapi/v1/cert/reload"
```

> 上传后自动识别 RSA/ECDSA/SM2 证书类型并写入证书库。`reload` 将证书库中所有证书重新加载到内存 TLS 引擎。

---

### 8.11 插件管理

```bash
GET  /openapi/v1/plugins                  # 已安装插件列表
GET  /openapi/v1/plugins/config           # 插件配置
POST /openapi/v1/plugins/config           # 更新插件配置
POST /openapi/v1/plugins/reload           # 重载所有插件
POST /openapi/v1/plugins/:name/toggle     # 启用/禁用插件，Body: {"enabled": true}
POST /openapi/v1/plugins/:name/order      # 调整插件执行顺序
PUT  /openapi/v1/plugins/:name/sites      # 设置插件站点作用域，Body: {"sites": [1,2]}
DELETE /openapi/v1/plugins/:name          # 删除插件
POST /openapi/v1/plugins/upload           # 上传插件 zip，multipart/form-data
POST /openapi/v1/plugins/import-url       # 从 URL 导入插件，Body: {"url": "..."}
GET  /openapi/v1/plugins/marketplace      # 插件市场列表
GET  /openapi/v1/plugins/events/recent    # 最近插件事件
GET  /openapi/v1/plugins/events/stats     # 插件事件统计
GET  /openapi/v1/plugins/events/ws        # 插件事件 WebSocket 实时推送
POST /openapi/v1/plugins/events/clear     # 清空插件事件
```

```bash
# 禁用某个插件
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled": false}' \
  "$WAF/openapi/v1/plugins/ai-shield-1.0.0/toggle"
```

**响应：**

- `/plugins`、`/plugins/config`、`/plugins/marketplace`、`/plugins/events/`*（GET）：返回插件列表 / 配置 / 市场 / 事件等对象。
- `toggle` → `{"message":"插件 ai-shield-1.0.0 已禁用"}`；`reload` → `{"message":"插件配置重新加载成功"}`；`order` → `{"message":"插件 ... 执行顺序已更新为 N"}`；`config`（POST）→ `{"message":"插件配置文件更新成功"}`；`删除` → `{"message":"插件 ... 已删除"}`。
- `/sites` → `{"message":"插件 ... 站点作用域已更新","plugin":{...}}`（空 `sites:[]` 表示全局生效）。
- `/upload` 用 `multipart/form-data`，字段 `file`（zip 包）；`/import-url` Body `{"url":"https://..."}`，均返回 `{"message":"插件安装/导入成功"}`。
- `/events/ws` 为 WebSocket 长连接，需在 `Authorization` 头传 Bearer Token 后升级。推送 AES-GCM 加密的二进制帧，需前端解密后获得 JSON。不建议脚本调用。`read` scope 即可。返回格式同面板内事件流。

---

### 8.12 WAF 协议设置

```bash
GET  /openapi/v1/waf/http3           # 查询 HTTP/3 状态（PRO）
POST /openapi/v1/waf/http3           # 开启/关闭 HTTP/3，Body: {"enabled": true}
GET  /openapi/v1/waf/tls-versions    # 查询 TLS 版本配置
POST /openapi/v1/waf/tls-versions    # 更新 TLS 版本，Body: {"versions": ["1.2","1.3"]}
POST /openapi/v1/waf/cc-challenge/generate  # 生成 CC 人机验证挑战
POST /openapi/v1/waf/cc-challenge/verify    # 验证 CC 挑战响应
GET  /openapi/v1/waf/ja4-block             # 查询 JA4 指纹拦截配置（PRO）
POST /openapi/v1/waf/ja4-block             # 更新 JA4 指纹拦截配置（PRO）
GET  /openapi/v1/waf/language              # 面板语言设置（仍需 Key，scope=waf）
```

```bash
# 开启 HTTP/3
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled": true}' \
  "$WAF/openapi/v1/waf/http3"
```

**响应：**

- `GET /waf/http3` → `{"enabled": true}`；`POST` → `{"success": true, "enabled": true, "message": "HTTP/3 已开启（UDP :443）"}`。
- `GET /waf/tls-versions` → 当前 TLS 版本配置；`POST` → `{"success": true, "message": "TLS 已切换到 1.1 ~ 1.3（新连接立即生效）"}`。
- 均为 PRO 功能，授权失效返回 `{"error":"此功能需要 Pro 授权","pro_required":true}`。

**JA4 指纹拦截（TLS 指纹防护）：**

```bash
# 查询当前配置
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/waf/ja4-block"

# 更新配置
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "enabled": true,
    "observe": false,
    "use_bc": false,
    "disabled_families": []
  }' \
  "$WAF/openapi/v1/waf/ja4-block"
```

**字段说明：**

| 字段                | 类型       | 说明                             |
| ----------------- | -------- | ------------------------------ |
| `enabled`          | bool     | 总开关（默认关闭，防误拦截）               |
| `observe`          | bool     | 观察模式：只记录不拦截，用于上线前评估误伤        |
| `use_bc`           | bool     | `b_c` 段兜底匹配（误伤更大，默认关闭）        |
| `disabled_families`| []string | 禁用的家族（命中不拦截）                  |

`GET` 响应额外返回 `high_families`（高风险家族列表，元素含 `name`/`count`/`disabled`）与 `default_off: true`（出厂默认关闭）。开启后仅命中**高风险家族且完整 JA4 精确匹配**的 TLS 指纹才拦截，仅 HTTPS 请求参与检测。

#### 超长载荷溢出阻断

```bash
GET  /openapi/v1/waf/overflow-guard
POST /openapi/v1/waf/overflow-guard
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/waf/overflow-guard"
```

```bash
curl -k -X POST "$WAF/openapi/v1/waf/overflow-guard" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"enabled":true,"observe":true,"limits":{"url_total":16384}}'
```

规则之外的中间阻断层，拦截畸形超长载荷。`POST` 为**增量 patch**：只应用本次提交的字段，未提交的保持原值。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `enabled` | bool | 总开关 |
| `observe` | bool | 观察模式：只记录不拦截，用于上线前评估误伤 |
| `exempt_paths` | []string | 豁免路径 |
| `exempt_params` | []string | 豁免参数名 |
| `limits` | object | 各维阈值，见下表 |

`limits` 字段与出厂默认值：

| 字段 | 默认 | 含义 |
| --- | --- | --- |
| `url_total` | 8192 | URL(path+query) 总长上限 |
| `path_segment` | 4096 | 单个 path 段长度上限 |
| `query_total` | 8192 | query 总长上限 |
| `param_value` | 8192 | 单个参数值长度上限 |
| `header_value` | 8192 | 单个 header 值长度上限 |
| `header_total` | 32768 | header 总字节上限 |
| `content_length` | 536870912 | 绝对体积上限（防内存耗尽） |
| `body_min_bytes` | 8192 | 形态分析长度门：短于此一律不判定 |
| `run_length` | 512 | S1 单字节连续重复次数 |
| `period_run` | 256 | S2 4 字节周期块连续重复次数 |
| `control_ratio` | 60 | S3 控制字符比例下限（百分比） |
| `token_repeat` | 200 | S5 URL 编码 token 连续重复次数 |
| `scan_window` | 65536 | 形态扫描有界窗口 |

> 阈值**不照单全收**：服务端会把过小值收敛到安全下限、过大值封顶（阈值调得过小会直接制造误报，扫描窗口失控放大会吃内存）。`GET` 响应里的 `default_limits` 即当前出厂默认，可据此对照。
>
> 成功返回 `{"success":true,"message":"超长载荷溢出阻断已开启"}`；参数非法时**仍返回 HTTP 200**，但 `{"success":false,"error":"..."}` —— 判定成败要看 `success` 字段，不能只看状态码。

---

### 8.13 全局设置

#### 查询设置

```bash
GET /openapi/v1/settings
```

```bash
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/settings"
```

**响应示例：**

```json
{
  "settings": {
    "enable_anti_devtools": false,
    "enable_anti_crawler": false,
    "enable_user_agent_check": false,
    "feedback_waf_enabled": false,
    "feedback_cc_enabled": false,
    "feedback_acl_enabled": false,
    "base64_depth": 2,
    "url_depth": 2,
    "unicode_depth": 2,
    "rule_match_rate": 100,
    "sqlai_enabled": false
  }
}
```

---

#### 更新设置

```bash
POST /openapi/v1/settings
```

```bash
curl -k -X POST \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "base64_depth": 3,
    "url_depth": 3,
    "unicode_depth": 2,
    "sqlai_enabled": true
  }' \
  "$WAF/openapi/v1/settings"
```

**响应：** `{"message": "系统设置更新成功"}`。

> **字段说明：**
> - `enable_anti_devtools`：启用反开发者工具检测（默认关）。
> - `enable_anti_crawler`：启用反爬虫检测（默认关）。
> - `enable_user_agent_check`：启用 UA 检查（默认关）。
> - `feedback_waf_enabled` / `feedback_cc_enabled` / `feedback_acl_enabled`：WAF 规则 / CC / ACL 拦截反馈（默认关）。
> - `base64_depth` / `url_depth` / `unicode_depth`：Base64 / URL / Unicode 解码最大深度（0-10）。
> - `rule_match_rate`：规则匹配率（0-100，未 Pro 授权最高 100）。
> - `sqlai_enabled`：SQLAI Rust 引擎（SQL 注入 AI 检测，规则漏检兜底），默认关。

#### 运行时热更新设置

```bash
POST /openapi/v1/settings/runtime
```

```bash
curl -k -X POST "$WAF/openapi/v1/settings/runtime" \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{"base64_depth":5,"sqlai_enabled":true}'
```

与 `POST /openapi/v1/settings`（全量保存）不同，本接口是**增量 patch**：四个字段均可选，只应用本次提交的项，立即生效、无需重启。

| 字段 | 类型 | 范围 | 说明 |
| --- | --- | --- | --- |
| `base64_depth` | int | 0-10 | Base64 解码最大深度 |
| `url_depth` | int | 0-10 | URL 解码最大深度 |
| `unicode_depth` | int | 0-10 | Unicode 解码最大深度 |
| `sqlai_enabled` | bool | - | SQLAI Rust 引擎开关 |

成功：

```json
{
  "message": "已生效",
  "settings": {
    "base64_depth": 5,
    "url_depth": 5,
    "unicode_depth": 5,
    "sqlai_enabled": true
  }
}
```

> 一个字段都没传时返回 `400 没有需要更新的设置项`；深度越界返回 `400 <对应>解码深度必须在0-10之间`。
>
> 落盘行为不一致，写自动化脚本时注意：**三个深度会顺带落盘**（重启保留），而 `sqlai_enabled` **只改内存态**（重启回落配置文件值）——这是刻意保留的历史行为，避免启动期就去加载 Rust 模型。

---

### 8.14 反馈管理

```bash
GET    /openapi/v1/feedbacks?page=1&page_size=20    # 反馈列表
PUT    /openapi/v1/feedbacks/:id/status              # 更新反馈状态
DELETE /openapi/v1/feedbacks                         # 删除反馈
```

**响应：** 列表返回分页的反馈数组；`更新状态` → `{"message":"反馈状态已更新"}`；`删除` → `{"message":"反馈删除成功"}`（删除全部：`{"message":"全部反馈已删除"}`）。

---

### 8.15 Let's Encrypt

```bash
GET  /openapi/v1/letsencrypt/alerts          # 证书到期提醒列表
GET  /openapi/v1/letsencrypt/list            # 待处理订单列表
GET  /openapi/v1/letsencrypt/status/:id      # 订单状态
GET  /openapi/v1/letsencrypt/check-dns/:id   # 检查 DNS 验证
POST /openapi/v1/letsencrypt/order           # 创建新订单
POST /openapi/v1/letsencrypt/save            # 保存证书
POST /openapi/v1/letsencrypt/renew-order     # 续期
POST /openapi/v1/letsencrypt/cancel/:id      # 取消订单
POST /openapi/v1/letsencrypt/dismiss-alert/:id  # 忽略到期提醒
```

```bash
# 查看证书到期提醒
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/letsencrypt/alerts"
```

**响应：** GET 类（alerts/list/status/check-dns）返回对应的提醒/订单/状态对象；`取消` → `{"message":"已取消申请","order_id":N}`；`忽略提醒` → `{"message":"已暂时忽略，24 小时后再次提醒","template_id":N}`；`创建订单`/`保存`/`续期` 返回订单结果对象或 `{"message":"...成功"}`。

---

### 8.16 统计 & 健康检查

```bash
GET /openapi/v1/stats          # WAF 全局统计（请求量、拦截量、缓存命中率等）
GET /openapi/v1/health         # 所有站点健康状态
GET /openapi/v1/health/:id     # 单站点健康检查
GET /openapi/v1/realtime/ws    # 实时数据 WebSocket 推送（每秒 tick + 首帧 snapshot）
```

**响应示例：** 见 [8.8 系统监控](#88-系统监控)（`/stats`）与 [8.4 站点管理 · 健康检查](#84-站点管理)（`/health`）。

---

### 8.17 辅助接口（经 OpenAPI 仍需 Key 与 scope）

下面这些接口在**面板侧**（`/api/...`）是免登录的，供前端初始化与健康探测使用；但**经 OpenAPI 通道访问时并不免鉴权**。`/openapi/v1/*` 整组挂着 `openapiAuthMiddleware`，任何路径都要依次通过 HTTPS → Bearer Key → Key 有效/启用/未过期 → PRO 授权 → 限流 → 模块屏蔽 → scope 七道闸，代码中**没有公开路径豁免**。

```bash
GET  /openapi/v1/ping                      # 存活探测，返回 "OK"
GET  /openapi/v1/config                    # 面板公共配置（前端初始化用）
GET  /openapi/v1/maintenance-server-status # 维护服务器状态
GET  /openapi/v1/maintenance-server        # 维护服务器地址
GET  /openapi/v1/captcha/challenge         # 获取滑块验证码 challenge
POST /openapi/v1/captcha/verify            # 提交滑块验证，Body: {"challenge_id":"...","user_ratio":0.5,"trail":[...],"duration_ms":N}
GET  /openapi/v1/qrcode                    # 生成二维码图片（data URI）
```

每个路径按首段取 scope 模块（`<模块>:read` / `<模块>:write`，`*:read` 可一并覆盖）：

| OpenAPI 路径 | scope 模块 | 面板侧对应路径 |
| ------------ | ---------- | -------------- |
| `/openapi/v1/ping` | `ping` | `/api/ping` |
| `/openapi/v1/config` | `config` | `/api/config` |
| `/openapi/v1/maintenance-server*` | `maintenance-server` | `/api/maintenance-server*` |
| `/openapi/v1/captcha/*` | `captcha` | `/api/captcha/*` |
| `/openapi/v1/qrcode` | `qrcode` | 面板侧需登录，仅 OpenAPI 通道可用 |
| `/openapi/v1/waf/language` | `waf` | `/api/waf/language` |

```bash
# 经 OpenAPI 通道：不带 Key 会返回 401 {"code":"missing_token"}
curl -k -H "Authorization: Bearer $KEY" "$WAF/openapi/v1/ping"
# → "OK"

# 只想免凭据探活，直接用面板侧路径（不属于 OpenAPI，不占限流与审计）
curl -k "https://127.0.0.1:8088/api/ping"
# → "OK"
```

> **作用域怎么给**：`ping` / `config` / `captcha` / `qrcode` / `maintenance-server` 这些模块**不在面板的「预设作用域」下拉里**，但创建 Key 时服务端只校验冒号后的动作是否为 `read`/`write`/`*`，**模块名不限**，因此可以手工写入 `ping:read` 这类自定义作用域；图省事直接给 `*:read` 也能覆盖。
>
> **审计**：经 OpenAPI 通道的调用**一律写审计日志**（`data/openapi_audit.log`，含 key 前缀 / method / path / status / 客户端 IP），与其它接口一致。只有直接访问面板侧 `/api/...` 才不留 OpenAPI 审计痕迹。
>
> **面板侧可达性**：实测 `/api/ping`、`/api/config`、`/api/maintenance-server*`、`/api/license/status` 免凭据返回 200；`/api/captcha/*`、`/api/waf/language`、`/api/health` 在未走安全入口时返回 404，受面板入口与功能开关影响，自动化请优先使用 OpenAPI 通道。

---

## 9. 屏蔽接口说明

以下接口**永远不对外暴露**，即使使用 `*:write` 也会返回 `endpoint_not_exposed (403)`：


| 前缀                       | 原因                              |
| ------------------------ | ------------------------------- |
| `/openapi/v1/update/`*   | 升级/重启/回滚，高危操作                   |
| `/openapi/v1/panel/*`    | 面板配置（端口、TLS、密码），高危操作            |
| `/openapi/v1/license/*`  | License 激活/迁移                   |
| `/openapi/v1/order*`     | 订单相关（order-config/order-list 等） |
| `/openapi/v1/internal/*` | 内部接口                            |
| `/openapi/v1/openapi/*`  | 禁止用 API Key 管理 API Key 自身（防提权）  |


---

## 10. 安全说明

### Key 安全

- Secret 仅在创建时明文展示一次，请立即保存到密码管理器
- 不同用途建议创建不同 Key（最小权限原则）
- 定期吊销不再使用的 Key
- 不要将 Key 明文写入代码仓库，使用环境变量或密钥管理服务

### 网络安全

- 强制 HTTPS，请确认 WAF 面板已配置有效证书
- 生产环境建议在 Key 上设置 IP 白名单（后续版本支持）
- 面板管理端口不应直接暴露到公网

### PRO 授权

- OpenAPI 通道是 PRO 专属功能，Key 生成和调用均实时验证
- 授权到期后，无需吊销 Key，调用会自动返回 `pro_required (403)`
- 续期后，所有 Key 立即恢复可用

### 审计

- 每次成功调用会记录到审计日志（含 Key 前缀、路径、时间、来源 IP）
- `last_used_at` 字段每 30 秒持久化一次，用于判断 Key 活跃度

---

*文档基于 FoxWAF 当前版本生成，接口行为以实际部署版本为准。*