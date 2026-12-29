# foxwaf-plugins

FoxWAF 官方插件仓库：源码 + 版本 Release（插件市场镜像清单）。

## 插件列表

| 插件 | 最新版本 | 说明 | Release |
|---|---|---|---|
| filename-validator | 1.0.0 | 用于在请求进入主 WAF 规则前检查 `multipart/form-data` 上传中的文件名安全性。 | https://github.com/foxwaf/foxwaf-plugins/releases/tag/filename-validator-v1.0.0 |

## 安装

插件市场镜像清单：`https://raw.githubusercontent.com/foxwaf/foxwaf-plugins/main/manifest.json`

## 发布新版本

```bash
bash scripts/publish.sh <name>@<version>
```
