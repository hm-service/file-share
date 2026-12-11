# file-share

自托管的**只读**文件浏览前端：单二进制、目录即分组、不需要数据库。数据源是部署方提供的
只读数据目录（SMB 共享的数据根），页面只做浏览、搜索、收藏、下载与签名分享链接，
不持有文件副本、不写文件内容。后端 Go（标准库 `net/http` + `yaml`），
前端 Vue 3 + Vite + TypeScript，前端构建产物通过 `go:embed` 编进二进制。

## 界面

| 登录页（中文） | 主界面（中文） |
| --- | --- |
| ![登录页中文](docs/screenshot-login-zh.png) | ![主界面中文](docs/screenshot-main-zh.png) |

| 登录页（English） | Main page (English) |
| --- | --- |
| ![Login](docs/screenshot-login-en.png) | ![Main](docs/screenshot-main-en.png) |

| 移动端（中文） | 移动端（English） |
| --- | --- |
| ![移动端中文](docs/screenshot-mobile-zh.png) | ![移动端英文](docs/screenshot-mobile-en.png) |

## 功能

- **只读浏览**：目录即分组、文件即文件，目录深度不限制；空目录也显示，行尾是子树文件数。
  每次列表请求实时扫描只读目录，SMB 侧增删文件刷新即见，不做同步。
- **目录树与列表**：桌面端左侧是快捷入口（全部 / 最近 / 收藏）与至多三层的目录树（默认全部折叠，
  只按上次访问路径展开祖先链，第三层不再展开；更深目录从内容区进入并高亮第三层祖先）；
  右侧内容区是当前目录的表格，子目录行在前、文件行在后，列为名称、大小、修改时间、操作。
  顶部搜索全局按文件名过滤（写进 `?q=`）。
- **下载与分享**：文件行可下载、分享；分享按钮单击展开菜单，「复制链接 / 复制 curl / 复制 wget」
  三组各给 10 分钟与 24 小时两档（curl / wget 是可直接粘贴执行的下载命令）。当前视图可「下载全部」
  （逐个签 10 分钟有效的签名地址并触发下载，不打包成 zip）。分享链接是签名 URL，
  对方免登录即可下载，过期或改路径都会失效。
- **收藏**：每个用户一份本地元数据 `DATA_DIR/favorites/<用户名>.json`，不碰只读数据目录；
  需要 `fav` 权限（没有时界面不显示星标与收藏入口）；「收藏」视图列出该用户收藏的文件。
- **用户、权限与可见范围**：用户表固定放在数据目录 `DATA_DIR/users.yaml`。`permissions` 支持
  `read`（浏览 / 下载 / 分享）与 `fav`（收藏）；`access` 是可见范围数组（`["/"]` 表示整个数据目录，
  `["/目录A"]` 表示只显示该目录，多值取并集），未授权目录与文件直接从视图里消失，但路径仍显示
  数据目录下的完整位置。登录用用户名 + 密码换 30 天会话，除 `/api/auth` 外的 `/api/*` 都需要
  `Authorization: Bearer`。未登录打开深链接会先跳登录页，登录后回到原地址（含搜索词）。
- **中英双语**：前端文案可切换，后端错误文案按 `Accept-Language` 本地化。
- **响应式工作台**：桌面为左侧目录树 + 内容区表格，工具栏有刷新按钮；≤900px 把目录树收进抽屉，
  表格只保留名称与操作列，「下载全部」收进右下角悬浮按钮；窄屏禁用页面缩放，列表支持下拉刷新。
- **单文件交付**：静态链接的 Go 二进制（amd64/arm64），容器以 rootless podman 运行、只读根文件系统、
  丢弃全部 capabilities；只读数据目录由部署方以只读方式挂载。

## 快速开始

需要 Go 1.27.5、Node 26.15.0、pnpm 12.28.0。

```bash
export DATA_DIR=./.data                     # 可写数据目录：用户表 + 收藏元数据
export FILES_DIR=./.scratch/files           # 只读数据目录（测试时指向任意目录）
mkdir -p "$DATA_DIR" "$FILES_DIR"
cat > "$DATA_DIR/users.yaml" <<'EOF'        # 用户表：固定放在数据目录，改完重启生效
users:
  - name: admin
    password: change_me_please
    permissions: [read, fav]
    access: ["/"]
EOF
export SESSION_SIGNING_KEY=change_me_please_0123456789abcdef  # 32-128 位 [A-Za-z0-9_]
export URL_SIGNATURE_KEY=change_me_please_9876543210abcdef    # 32-128 位 [A-Za-z0-9_]
export READYZ_TOKEN=optional_readyz_token              # 可选
pnpm --dir frontend install --frozen-lockfile && pnpm --dir frontend build   # go:embed 需要前端产物
go run .
```

打开 <http://127.0.0.1:8080>，在 `/auth` 输入用户表里的用户名与密码登录；前台运行时 Ctrl+C 停止服务。

`DATA_DIR` 未设置时默认 `/data`、`FILES_DIR` 默认 `/data/files`；上面的命令用 `./.data` 与 `.scratch/files` 作本地目录。

## 环境变量

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `DATA_DIR` | `/data` | 可写数据目录：用户表与收藏元数据；必须已存在，启动时收紧到 0700。 |
| `FILES_DIR` | `/data/files` | 只读数据根目录；必须已存在且可读。 |
| `TRUSTED_PROXIES` | 空 | 逗号分隔的 CIDR，用于取客户端 IP。 |
| `SESSION_SIGNING_KEY` | 无（必填） | 会话 HMAC 密钥，32–128 位 `[A-Za-z0-9_]`。 |
| `URL_SIGNATURE_KEY` | 无（必填） | 签名 URL 的 HMAC 密钥，32–128 位 `[A-Za-z0-9_]`。 |
| `READYZ_TOKEN` | 空 | 非空时 `/readyz` 要求 `?token=` 一致；16–128 位 `[A-Za-z0-9_]`。 |
| `HOST` / `PORT` | `0.0.0.0` / `8080` | 监听地址。 |
| `TZ` | 空 | 设了必须是有效的时区名。 |
| `MAX_AUTH_CONCURRENCY` / `MAX_API_CONCURRENCY` / `MAX_STATIC_CONCURRENCY` / `MAX_DOWNLOAD_CONCURRENCY` | 32 / 128 / 64 / 8 | 四组请求的信号量槽位；签名下载与页面 / 静态资源分开。 |

用户表固定读 `DATA_DIR/users.yaml`：`permissions` 取 `read` / `fav`（`fav` 必须同时带 `read`），
`access` 是可见范围数组，条目必须是数据目录下已存在的目录（`"/"` 表示整个数据目录）；
大小写敏感：配置写 `/DOCS` 就只认 `/DOCS`，与实际目录名不一致时启动失败。
受限账号看到的路径仍是数据目录下的完整路径，不会以授权目录为根重写。

## 构建

```bash
# 前端产物（go:embed 需要）
pnpm --dir frontend install --frozen-lockfile && pnpm --dir frontend build

# 交叉编译到 dist/app-<os>-<arch>（纯静态单文件）
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -ldflags="-w -s" -trimpath -o dist/app-linux-amd64 .
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -ldflags="-w -s" -trimpath -o dist/app-linux-arm64 .
```

Windows 本地运行把 `GOOS/GOARCH` 换成 `windows/amd64`（产物加 `.exe`）；Windows 上
`TightenPerm` / `CheckPerm` 退化为存在性检查，`/readyz` 可用。提交前检查：
`gofmt -l .` 无输出、`go vet ./...`、`go test ./...`、`pnpm --dir frontend typecheck`、
`pnpm --dir frontend lint`、`pnpm --dir frontend format:check`。

## 发版

版本号格式 `vYYYY.MM.DD-x`，`x` 是当日第 x 次发版。发版就是打 tag 并推送：

```bash
git tag -a v2026.12.11-3 -m "release v2026.12.11-3"
git push origin v2026.12.11-3
git push local v2026.12.11-3
```

CI 依次跑测试 → 构建 4 个二进制（linux/windows × amd64/arm64）与镜像（`vYYYY.MM.DD-x` + `latest`，
推 GHCR 与 ACR）→ 创建 GitHub Release 并附上二进制。补发用「手动运行 Release 工作流 + 填版本号」，
已存在的 Release 只覆盖同名资产。二进制与镜像内嵌版本号，启动日志的 `version` 字段可见。
二进制文件名、镜像 tag 与内嵌版本号统一用 `vYYYY.MM.DD-x`。

日常 push 到 main 只跑 CI（测试），不构建二进制与镜像；只有发版 tag 才进入构建与发布。

## 容器与部署

`file-share.container` 是 Quadlet 单元：放进部署机的 `~/.config/containers/systemd/` 后启动：

```bash
systemctl --user daemon-reload
systemctl --user start file-share.service
```

- 可写数据卷 `file-share-data` 挂到 `/data`：收藏元数据与（可选）用户表。
- 用户表 `users.yaml` 由部署方提供，两种放置方式：放进 `/data` 数据卷；或放在宿主机上只读挂成
  `/data/users.yaml`。改用户表要重启服务。
- 只读数据目录由部署方挂载，`FILES_DIR` 指向它；应用不写这份数据。
- Secret 环境变量（`READYZ_TOKEN` / `SESSION_SIGNING_KEY` / `URL_SIGNATURE_KEY`）放 `~/.env.file-share`。
- 镜像只在发版时由 CI 构建并推到 GHCR 与 ACR；`latest` 只是便捷指针，不用于部署。
- 部署用「发版 tag + digest」钉住镜像，tag 只作可读提示，实际身份由 digest 决定：
  `Image=ghcr.io/hm-service/file-share:vYYYY.MM.DD-x@sha256:<digest>`，升级时 tag 与 digest 一起换。
- 取 digest：`podman pull <镜像>:<tag>` 后看 `podman images --digests`，或
  `skopeo inspect docker://<镜像>:<tag>`；拉取时先试 ACR（与 GHCR 同一批层），失败再回退 GHCR。
- `/livez` 永远 200；`/readyz` 检查 `DATA_DIR` 可写与 `FILES_DIR` 可读，可配 `READYZ_TOKEN`。

通用模板只含数据卷，部署方按实际数据源补挂载（占位符）：

```ini
# 用户表：只读文件挂载（也可以直接放进 /data 数据卷）
Volume=%h/<配置目录>/users.yaml:/data/users.yaml:ro
# 只读数据目录：挂到任意挂载点，用 FILES_DIR 指过去
Volume=<只读数据卷名>:/mnt/share:ro
Environment=FILES_DIR=/mnt/share
```

## 接口速览

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/auth` | 用户名 + 密码换会话，返回 `{token, expires_at, user}`。 |
| GET | `/api/me` | 当前用户、权限与可见范围：`{name, permissions, access}`。 |
| GET | `/api/files` | 当前用户可见范围内的文件与目录：`{files, groups}`。 |
| GET | `/api/storage` | 只读目录与收藏元数据是否可用：`{backend:"dir", healthy, error?}`。 |
| PUT / DELETE | `/api/favorites?path=` | 收藏 / 取消收藏（需要 `read + fav`），返回 `{is_favorite}`。 |
| POST | `/api/share` | body `{"path","ttl"}`，返回 `{url}`。 |
| GET | `/api/download-url?path=` | 签一个 10 分钟有效的下载地址，返回 `{url}`。 |
| GET | `/s/<相对路径>?sig=&exp=` | 匿名下载入口；签名覆盖转义后的路径。 |
| GET | `/livez`、`/readyz` | 存活 / 就绪探针。 |

**下载与分享**：页面内下载先调用 `/api/download-url` 换一个 10 分钟有效的 `/s/...` 地址，
再让浏览器导航下载（流式、可续传、原生进度都在浏览器侧）。分享菜单按 10 分钟（`ttl="10m"`）
或 24 小时（`ttl="24h"`）签地址，复制形式为链接本身、`curl -fL -o <文件名> <url>` 或
`wget -O <文件名> <url>`；其它 ttl 返回 400。
路径里的中文、空格、括号按逐段百分号编码，签名覆盖的就是这个转义路径。

## 数据

```
DATA_DIR/
  users.yaml                用户表（登录与可见范围的唯一依据，改完重启）
  favorites/<用户名>.json   该用户的收藏元数据（应用维护，{"paths":[...]}）
FILES_DIR/         只读数据目录：SMB 共享的内容，应用只扫描不修改
```

- 只读视图不保存文件内容：文件始终留在只读数据目录（SMB 共享）里。
- 收藏记录与文件解耦：SMB 侧删掉文件后收藏记录仍在，读取时自然匹配不到、不显示。
- 备份 `DATA_DIR`（用户表与收藏）即可；只读数据目录本身由 SMB 共享负责备份。
- `recent` 与 `favorites` 是保留的一级路径：数据目录里同名的顶级目录不会出现在列表里
  （已知限制，只读视图不改数据目录）。

## 目录结构

```
main.go       入口：环境变量 → 应用容器 → 路由 → 监听 / 优雅关闭
web.go        go:embed frontend/dist，页面与静态资源
api/          HTTP 层：路由、中间件、认证、浏览/收藏/下载接口、探针
app/          用例层：只读目录扫描、路径安全、收藏元数据、签名 URL
core/         纯逻辑：会话签名、签名 URL、随机数、文件权限
httpx/        JSON 响应、错误、客户端 IP
i18n/         后端文案表：zh-cn.lang / en-us.lang
frontend/     Vue 3 + Vite + TypeScript，构建产物 frontend/dist；文案表在 frontend/i18n/
internal/     测试脚手架（临时 DATA_DIR / FILES_DIR + 测试服务）
docs/         README 引用的截图
```

## 测试

```bash
go test ./... -count=1
gofmt -l .                 # 无输出即通过
go vet ./...
pnpm --dir frontend typecheck && pnpm --dir frontend lint && pnpm --dir frontend format:check
```

项目以 Linux 为运行目标：依赖 POSIX 权限位、`chmod` 失败注入与大小写敏感文件系统的用例只在非 Windows
平台执行，Windows 本机会自动跳过，仅用于本地编译与试跑。

Go 测试覆盖：`app`（目录扫描任意深度 / 隐藏文件照常展示 / 符号链接 / 可见范围与祖先链 / 收藏按用户隔离 /
路径校验 / 签名 URL）、`api`（列表、收藏与 fav 权限、分享、下载、401/404/405）、
`main`（环境变量解析、站点外壳）。
本地验收：`FILES_DIR` 指向测试目录起服务，用 Playwright 走「登录 → 目录 → 搜索 → 收藏 → 下载 →
分享链接 → 移动端」。

## License

GPL-3.0，见 [LICENSE](LICENSE)。
