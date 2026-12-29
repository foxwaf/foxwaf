# foxwaf-plugins

FoxWAF 官方插件仓库：源码 + 版本 Release（插件市场镜像清单）。

## 插件列表

| 插件 | 最新版本 | 说明 | Release |
|---|---|---|---|
| ai-shield | 1.0.0 | AI 训练爬虫识别 + Prompt Injection 防御插件。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/ai-shield-v1.0.0 |
| auth-guard | 1.0.0 | 登录暴力破解 / 撞库 / 认证探测防御插件。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/auth-guard-v1.0.0 |
| cloud-ssrf | 1.0.0 | SSRF（服务器端请求伪造）+ 云元数据防御插件，阻止攻击者通过服务端代理访问内网 / 云厂商 IMDS。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/cloud-ssrf-v1.0.0 |
| filename-validator | 1.0.0 | 用于在请求进入主 WAF 规则前检查 `multipart/form-data` 上传中的文件名安全性。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/filename-validator-v1.0.0 |
| graphql-guard | 1.0.0 | GraphQL 端点滥用防御插件（Introspection / 深度爆炸 / Alias 爆炸 / 批量查询 DoS）。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/graphql-guard-v1.0.0 |
| scan-guard | 1.0.0 | 目录扫描 / 404 爆破拦截插件。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/scan-guard-v1.0.0 |
| smuggler-guard | 1.0.0 | HTTP 请求走私（HTTP Request Smuggling）防御插件，纵深防御层。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/smuggler-guard-v1.0.0 |
| tool-fingerprint | 1.0.0 | 安全扫描器 / 渗透工具指纹识别插件，把"拿工具来扫"的行为在第一个请求就拦下。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/tool-fingerprint-v1.0.0 |
| useragent-validator | 1.0.0 | 用于在请求进入主 WAF 规则前进行 User-Agent 基础风控。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/useragent-validator-v1.0.0 |

## 安装

插件市场镜像清单：`https://raw.githubusercontent.com/foxwaf/foxwaf-plugins/main/manifest.json`

## 发布新版本

```bash
bash scripts/publish.sh <name>@<version>
```
