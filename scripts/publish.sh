#!/bin/bash
# foxwaf-plugins 发布脚本
# 用法:
#   bash scripts/publish.sh [--dry-run] <name>[@<version>] [<name>@<version> ...]
# 例:
#   bash scripts/publish.sh filename-validator@1.0.0
#   bash scripts/publish.sh --dry-run filename-validator
# 流程: 打 zip -> 提交源码/清单 -> 建 tag(<name>-v<version>) 与 Release -> 上传 zip 资产 -> 重算 manifest.json/README -> 推 plugins
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GH_REPO="${GH_REPO:-foxwaf/foxwaf}"
PLUGIN_BIN_ROOT="${PLUGIN_BIN_ROOT:-/root/foxwaf/plugins}"
ENV_FILE="${ENV_FILE:-/root/foxwaf/.release.env}"
WORK_DIR="${WORK_DIR:-/tmp/foxwaf-plugins-dist}"

DRY_RUN=0
ENTRIES=()
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        -*) echo "未知参数: $arg" >&2; exit 2 ;;
        *) ENTRIES+=("$arg") ;;
    esac
done
[[ ${#ENTRIES[@]} -gt 0 ]] || { echo "用法: bash scripts/publish.sh [--dry-run] <name>[@<version>] ..." >&2; exit 2; }

log() { echo "[publish] $*"; }
err() { echo "[publish] ERROR: $*" >&2; exit 1; }

git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1 || err "$REPO_ROOT 不是 git 仓库"

GITHUB_TOKEN="${GITHUB_TOKEN:-}"
if [[ -z "$GITHUB_TOKEN" && -f "$ENV_FILE" ]]; then
    GITHUB_TOKEN="$(grep -E '^[[:space:]]*(export )?GITHUB_TOKEN=' "$ENV_FILE" | sed -E 's/^[[:space:]]*(export )?GITHUB_TOKEN=//; s/["'"'"']//g')"
fi

# GitCode 镜像仓库（可选：未配置 GITCODE_TOKEN 时跳过同步，不影响 GitHub 发布）
GITCODE_TOKEN="${GITCODE_TOKEN:-}"
if [[ -z "$GITCODE_TOKEN" && -f "$ENV_FILE" ]]; then
    GITCODE_TOKEN="$(grep -E '^[[:space:]]*(export )?GITCODE_TOKEN=' "$ENV_FILE" | sed -E 's/^[[:space:]]*(export )?GITCODE_TOKEN=//; s/["'"'"']//g')"
fi
GITCODE_REPO="${GITCODE_REPO:-kabubu/foxwaf}"

api() { # api <method> <url> [curl args...]
    local method="$1" url="$2"; shift 2
    curl -sS -m 60 -X "$method" "$url" \
        -H "Authorization: Bearer ${GITHUB_TOKEN}" \
        -H "Accept: application/vnd.github+json" "$@"
}

zip_plugin() { # zip_plugin <name> <version> <release_date> -> prints zip path
    local name="$1" ver="$2" date="$3"
    local src_dir="$REPO_ROOT/plugins/$name"
    local so_file="$PLUGIN_BIN_ROOT/${name}-${ver}/plugin.so"
    [[ -f "$so_file" ]] || err "缺少编译产物 $so_file（请先在主仓库编译该插件版本）"
    local out_dir="$WORK_DIR/$name-$ver"
    mkdir -p "$out_dir"
    local zip_path="$out_dir/${name}-${ver}-go${GO_VERSION}.zip"
    python3 - "$src_dir" "$so_file" "$zip_path" <<'PY'
import os, sys, zipfile
src_dir, so_file, out = sys.argv[1], sys.argv[2], sys.argv[3]
files = []
files.append((so_file, "plugin.so"))
for fn in ("README.md", "version.json"):
    p = os.path.join(src_dir, fn)
    if os.path.isfile(p):
        files.append((p, fn))
srcdir = os.path.join(src_dir, "source")
for root, _dirs, names in os.walk(srcdir):
    for fn in sorted(names):
        p = os.path.join(root, fn)
        files.append((p, "source/" + os.path.relpath(p, srcdir).replace(os.sep, "/")))
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for p, arc in files:
        zi = zipfile.ZipInfo(arc, date_time=(2020, 1, 1, 0, 0, 0))
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.external_attr = 0o644 << 16
        with open(p, "rb") as f:
            z.writestr(zi, f.read())
print(out)
PY
}

update_manifest() { # update_manifest <name> <version> <asset> <size> <sha256> <features_json> <changelog> <channel> <go_version>
    python3 - "$REPO_ROOT" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" <<'PY'
import json, os, sys, time
repo, name, ver, asset, size, sha, features_json, changelog, channel, gover = sys.argv[1:11]

def verkey(v):
    core = str(v).split("-")[0].lstrip("vV")
    parts = []
    for p in core.split("."):
        try: parts.append(int(p))
        except ValueError: parts.append(0)
    while len(parts) < 3: parts.append(0)
    return tuple(parts)

mpath = os.path.join(repo, "manifest.json")
if os.path.isfile(mpath):
    m = json.load(open(mpath))
else:
    m = {"schema": 1, "generated_at": 0, "items": []}
items = m.get("items") or []
item = next((it for it in items if it.get("name") == name), None)
features = json.loads(features_json or "[]")
if item is None:
    item = {"name": name, "title": name, "author": "FoxWaf", "description": "", "homepage": "", "category": "security", "official": True, "versions": []}
    items.append(item)
# description 取 README 第一段
readme = os.path.join(repo, "plugins", name, "README.md")
desc = item.get("description") or ""
if not desc and os.path.isfile(readme):
    lines = [l.strip() for l in open(readme, encoding="utf-8") if l.strip()]
    if len(lines) > 1:
        desc = lines[1]
item["description"] = desc
gh_repo = os.environ.get("GH_REPO", "foxwaf/foxwaf")
url = "https://github.com/%s/releases/download/%s-v%s/%s" % (gh_repo, name, ver, asset)
vr = {
    "name": name, "version": ver, "go_version": gover, "channel": channel or "stable",
    "packaging": "binary", "min_waf_version": "", "changelog": changelog or "",
    "features": features, "force_upgrade": False, "size": int(size),
    "sha256": sha, "sig": "", "url": url,
}
vers = [v for v in item.get("versions") or [] if not (v.get("version") == ver and v.get("go_version") == gover)]
vers.append(vr)
vers.sort(key=lambda v: (verkey(v.get("version")), v.get("go_version") or ""))
item["versions"] = vers
stable = [v for v in vers if v.get("channel") == "stable"] or vers
item["latest"] = max(stable, key=lambda v: (verkey(v.get("version")), v.get("go_version") or ""))
items.sort(key=lambda it: it.get("name", ""))
m["schema"] = 1
m["generated_at"] = int(time.time())
m["items"] = items
json.dump(m, open(mpath, "w"), ensure_ascii=False, indent=2)
open(mpath, "a").write("\n")
PY
}

update_readme() {
    python3 - "$REPO_ROOT" <<'PY'
import json, os, sys
repo = sys.argv[1]
m = json.load(open(os.path.join(repo, "manifest.json")))
lines = ["# foxwaf-plugins", "", "FoxWAF 官方插件仓库：源码 + 版本 Release（插件市场镜像清单）。", "",
         "## 插件列表", "", "| 插件 | 最新版本 | 说明 | Release |", "|---|---|---|---|"]
for it in m.get("items") or []:
    latest = it.get("latest") or {}
    ver = latest.get("version", "-")
    url = latest.get("url", "")
    rel = "https://github.com/foxwaf/foxwaf/releases/tag/%s-v%s" % (it["name"], ver) if ver != "-" else ""
    desc = (it.get("description") or "").replace("\n", " ").replace("|", "/")
    lines.append("| %s | %s | %s | %s |" % (it["name"], ver, desc, rel))
lines += ["", "## 安装", "",
          "插件市场镜像清单：`https://raw.githubusercontent.com/foxwaf/foxwaf/plugins/manifest.json`", "",
          "## 发布新版本", "",
          "```bash",
          "bash scripts/publish.sh <name>@<version>",
          "```", ""]
open(os.path.join(repo, "README.md"), "w", encoding="utf-8").write("\n".join(lines))
PY
}

sync_gitcode_one() { # sync_gitcode_one <name> <ver> <zip_path> <asset>
    local name="$1" ver="$2" zip_path="$3" asset="$4"
    [[ -n "$GITCODE_TOKEN" ]] || { log "  [gitcode] 未配置 GITCODE_TOKEN，跳过同步"; return 0; }
    local tag="${name}-v${ver}"
    local base="https://api.gitcode.com/api/v5/repos/${GITCODE_REPO}"
    local rel
    rel="$(curl -sS -m 60 -H "Authorization: Bearer ${GITCODE_TOKEN}" "${base}/releases/${tag}")"
    if ! echo "$rel" | grep -q '"tag_name"'; then
        local body rel_json
        body="$(python3 -c 'import json,sys;print(json.dumps({"access_token":sys.argv[1],"tag_name":sys.argv[2],"name":sys.argv[3],"body":sys.argv[4],"prerelease":False,"target_commitish":"plugins"},ensure_ascii=False))' "$GITCODE_TOKEN" "$tag" "${name} v${ver}" "插件 ${name} ${ver}")"
        rel_json="$(curl -sS -m 60 -X POST -H "Authorization: Bearer ${GITCODE_TOKEN}" -H 'Content-Type: application/json' "${base}/releases" -d "$body")"
        echo "$rel_json" | grep -q '"tag_name"' || err "[gitcode] 创建 Release 失败: $(echo "$rel_json" | head -c 300)"
        log "  [gitcode] Release 已创建: ${tag}"
        rel="$rel_json"
    fi
    local exists
    exists="$(echo "$rel" | python3 -c 'import sys,json;print("yes" if any(a.get("name")==sys.argv[1] for a in json.load(sys.stdin).get("assets",[])) else "no")' "$asset" 2>/dev/null || echo no)"
    if [[ "$exists" == "yes" ]]; then
        log "  [gitcode] 资产已存在，跳过上传: ${asset}"
        return 0
    fi
    local up
    up="$(curl -sS -m 60 -G -H "Authorization: Bearer ${GITCODE_TOKEN}" "${base}/releases/${tag}/upload_url" --data-urlencode "access_token=${GITCODE_TOKEN}" --data-urlencode "file_name=${asset}")"
    local put_res
    put_res="$(GITCODE_UP_JSON="$up" GITCODE_ZIP="$zip_path" python3 - <<'PY'
import json, os, urllib.request
up = json.loads(os.environ["GITCODE_UP_JSON"])
if not up.get("url"):
    print("no_url: " + json.dumps(up)[:200]); raise SystemExit(0)
data = open(os.environ["GITCODE_ZIP"], "rb").read()
req = urllib.request.Request(up["url"], data=data, method="PUT")
for k, v in (up.get("headers") or {}).items():
    req.add_header(k, v)
with urllib.request.urlopen(req, timeout=300) as r:
    print(r.status)
PY
)"
    [[ "$put_res" == "200" ]] || err "[gitcode] 上传资产失败: ${put_res}"
    log "  [gitcode] 资产已上传: ${asset}"
}

publish_one() { # publish_one <name> <version>
    local name="$1" ver="$2"
    local src_dir="$REPO_ROOT/plugins/$name"
    [[ -d "$src_dir" ]] || err "仓库里没有插件目录: plugins/$name"
    [[ -f "$src_dir/version.json" ]] || err "缺少 $src_dir/version.json"

    # 版本校验：version.json 的 version 要跟命令行一致
    local vj_ver
    vj_ver="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("version",""))' "$src_dir/version.json")"
    [[ "$vj_ver" == "$ver" ]] || err "版本不一致: version.json=$vj_ver, 命令=$ver"

    local so_file="$PLUGIN_BIN_ROOT/${name}-${ver}/plugin.so"
    GO_VERSION="$(go version -m "$so_file" 2>/dev/null | head -1 | grep -oE 'go[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 | sed 's/^go//')"
    [[ -n "$GO_VERSION" ]] || err "无法从 $so_file 读出 go 版本（文件缺失或不是 Go plugin）"

    local zip_path; zip_path="$(zip_plugin "$name" "$ver" "")"
    local size sha
    size="$(stat -c '%s' "$zip_path")"
    sha="$(sha256sum "$zip_path" | awk '{print $1}')"
    local asset; asset="$(basename "$zip_path")"
    local tag="${name}-v${ver}"

    log "插件=${name} 版本=${ver} go=${GO_VERSION} zip=${asset} size=${size} sha256=${sha}"

    if [[ "$DRY_RUN" == "1" ]]; then
        log "  [dry-run] 将创建 tag/Release ${tag} 并上传 ${asset}"
        log "  [dry-run] 将提交 plugins/${name} 与 manifest.json/README.md 并推 plugins"
        return 0
    fi

    # 1. 先提交源码改动（新版本源码应已在 plugins/<name>/）
    git -C "$REPO_ROOT" add -A "plugins/$name"

    # 2. 创建 tag + Release（已存在则复用）
    local rel_id
    rel_id="$(api GET "https://api.github.com/repos/${GH_REPO}/releases/tags/${tag}" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("id") or "")' 2>/dev/null || true)"
    if [[ -z "$rel_id" ]]; then
        local body
        body="$(python3 -c 'import json,sys;print(json.dumps({"tag_name":sys.argv[1],"name":sys.argv[2],"body":sys.argv[3] or "FoxWAF plugin release","prerelease":False,"target_commitish":"plugins"},ensure_ascii=False))' "$tag" "${name} v${ver}" "插件 ${name} ${ver}")"
        local rel_json
        rel_json="$(api POST "https://api.github.com/repos/${GH_REPO}/releases" -H 'Content-Type: application/json' -d "$body")"
        rel_id="$(echo "$rel_json" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get("id") or "")' 2>/dev/null || true)"
        [[ -n "$rel_id" ]] || err "创建 Release 失败: $(echo "$rel_json" | head -c 300)"
        log "  Release 已创建: ${tag} (id=${rel_id})"
    else
        log "  Release 已存在: ${tag} (id=${rel_id})"
    fi

    # 3. 上传资产（同名已存在则跳过）
    local exists
    exists="$(api GET "https://api.github.com/repos/${GH_REPO}/releases/${rel_id}/assets?per_page=100" | python3 -c 'import sys,json;names=[a.get("name") for a in json.load(sys.stdin)];print("yes" if "'"$asset"'" in names else "no")' 2>/dev/null || echo no)"
    if [[ "$exists" == "yes" ]]; then
        log "  资产已存在，跳过上传: ${asset}"
    else
        local up
        up="$(curl -sS -m 300 -X POST "https://uploads.github.com/repos/${GH_REPO}/releases/${rel_id}/assets?name=${asset}" \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" \
            -H "Accept: application/vnd.github+json" \
            -H "Content-Type: application/zip" \
            --data-binary "@${zip_path}")"
        local up_state
        up_state="$(echo "$up" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("state") or "")' 2>/dev/null || true)"
        [[ "$up_state" == "uploaded" ]] || err "上传资产失败: $(echo "$up" | head -c 300)"
        log "  资产已上传: ${asset}"
    fi

    # 3.5 同步到 GitCode 镜像仓库（未配置 GITCODE_TOKEN 则跳过）
    sync_gitcode_one "$name" "$ver" "$zip_path" "$asset"

    # 4. 重算 manifest.json + README.md（需 GH_REPO 供生成 url）
    export GH_REPO
    local features_json
    features_json="$(python3 -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1])).get("features") or [],ensure_ascii=False))' "$src_dir/version.json")"
    update_manifest "$name" "$ver" "$asset" "$size" "$sha" "$features_json" "" "stable" "$GO_VERSION"
    update_readme
    log "  manifest.json / README.md 已更新"
}

# 解析 name[@version]，按插件顺序逐个发布
for e in "${ENTRIES[@]}"; do
    name="${e%%@*}"
    ver=""
    [[ "$e" == *@* ]] && ver="${e#*@}"
    if [[ -z "$ver" ]]; then
        vj="$REPO_ROOT/plugins/$name/version.json"
        [[ -f "$vj" ]] || err "未知插件: $name"
        ver="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("version",""))' "$vj")"
        [[ -n "$ver" ]] || err "无法从 $vj 读出 version"
    fi
    publish_one "$name" "$ver"
done

if [[ "$DRY_RUN" == "1" ]]; then
    log "dry-run 完成，未做任何修改"
    exit 0
fi

cd "$REPO_ROOT"
git add -A manifest.json README.md plugins scripts
if git diff --cached --quiet; then
    log "无改动可提交"
else
    git -c user.name='FoxWaf' -c user.email='dev@foxwaf.local' commit -q -m "release: ${ENTRIES[*]}"
    log "已提交: $(git log --oneline -1)"
fi
log "推送 plugins..."
[[ -n "$GITHUB_TOKEN" ]] || err "GITHUB_TOKEN 未配置，无法推送"
GIT_TERMINAL_PROMPT=0 git push "https://x-access-token:${GITHUB_TOKEN}@github.com/${GH_REPO}.git" plugins 2>&1 | tail -2
if [[ -n "$GITCODE_TOKEN" ]]; then
    log "推送 GitCode 镜像 plugins..."
    GIT_TERMINAL_PROMPT=0 git push "https://kabubu:${GITCODE_TOKEN}@gitcode.com/${GITCODE_REPO}.git" plugins 2>&1 | tail -2
fi
log "完成"
