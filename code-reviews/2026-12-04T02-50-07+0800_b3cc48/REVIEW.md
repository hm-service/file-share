# Cross review：file-share

- **被审查提交**：`b3cc4812af927945c76309107147b96ad5016fd1`（分支 `user-roots`，短 SHA `b3cc48`，`git rev-parse HEAD` 与该值一致）
- **审查开始时间**：2026-12-04T02:50:07+08:00（Asia/Shanghai）
- **上一轮审查**：`code-reviews/2026-11-22T00-32-17+0800_279dc0/`（`REVIEW.md` + `RESPONSE.md`），上轮修复提交 `4b969375155964b72e45fc868f962469a665a14e`
- **审查者**：cross-reviewer（本文件即正式审查记录；修复由 fixer 逐项处理并写同目录 `RESPONSE.md`）
- **审查方式**：逐提交阅读 `4b96937..HEAD` 的改动；全项目静态阅读（后端、前端、构建/部署/CI、文档、测试与测试脚手架）；
  执行 `just check`、`go test -race`、`go test -cover`、`just build`；在独立临时实例上跑契约探针、缺陷复现探针与登录跳转检查；
  只读核对部署机运行态（未改动其任何配置）。**未修改任何生产、测试、文档、配置代码，未提交。**

## 1. 审查范围

### 1.1 A 部分：上次审查之后的变更（`4b96937..HEAD`，共 15 个提交）

| 提交 | 主题 |
| --- | --- |
| `99ceae8`、`4430d7f`、`f6992d6` | 上传时代的 UI 调整（本轮只作历史背景，相关功能已被后续提交删除） |
| `18f247b` | **只读化重写**：数据源改为只读 `FILES_DIR`，删除 SQLite / S3 / 上传与全部写接口，收藏改为 `DATA_DIR/favorites.json`，签名下载改为 `/s/<path>` |
| `156d662` | 用户表 `access` 可见范围；收藏改为每用户 `DATA_DIR/favorites/<用户名>.json`；权限改为 `read` / `fav` |
| `aa7796f`、`397e751` | 隐藏文件照常展示；可见范围大小写敏感；`/` 改为「全部」、`/recent` 为「最近」 |
| `25f12bd`、`9fd84b7` | 窄屏缩放限制、下拉刷新 |
| `90f6de4`、`b984797`、`bbc5ac5` | 部署改 Quadlet，删除 k8s 清单；单元先按真实部署写成专用单元、再回到通用模板 |
| `d2fb4bc`、`24140dd` | i18n 表拆分为前后端各一份 `.lang`；dev server 与 Dockerfile 同步 |
| `b3cc481` | Quadlet 健康检查改 busybox wget，镜像不再安装 curl |

`git diff --stat 4b96937..HEAD`：82 个文件，`+3219 / −12728`（删除 `db/`、`app/blobstore*`、上传与 S3 相关代码及大量测试）。
本轮逐项确认上轮 F1–F6 的修复是否成立、是否被这次重写回退（见 §2）。

### 1.2 B 部分：全项目

Go：`main.go`、`web.go`、`api/`、`app/`、`core/`、`httpx/`、`i18n/`、`internal/testenv/`、全部 `*_test.go`；
前端：`frontend/src/**`、`frontend/i18n/*.lang`、`index.html` / `auth.html`、`vite.config.ts`、`package.json`；
构建与部署：`justfile`、`Dockerfile`、`file-share.container`、`.github/workflows/`、`.dockerignore`、`.gitignore`；
文档：`DESIGN.md`、`README.md`、`AGENTS.md`、`docs/*.png`、`docs/design/*.png`。
契约以 `DESIGN.md` / `README.md` / `AGENTS.md` 为准绳；`AGENTS.md` 明列的有意取舍不作为问题上报。

### 1.3 审查开始时的工作区状态

```text
$ git status --short
（空——工作区干净）
```

`git rev-parse HEAD` = `b3cc4812af927945c76309107147b96ad5016fd1`，`git branch --show-current` = `user-roots`。

审查期间工作区的变化只有两类：新增本目录（未跟踪的审查产物）；`just check` / `just build` 重写了
`.gitignore` 忽略的 `frontend/dist/`、`.dist/` 构建产物。审查结束时 `git status --short` 仍只有
`?? code-reviews/2026-12-04T02-50-07+0800_b3cc48/`，没有修改任何被跟踪文件。探针实例全部监听 `127.0.0.1`
随机高位端口，`DATA_DIR` / `FILES_DIR` 均为 `mktemp -d` 临时目录，结束时已停止进程并删除。

## 2. 上一轮修复复核（279dc0 → 4b96937 → 本轮 HEAD）

| 上轮 | 结论 | 依据 |
| --- | --- | --- |
| F1 旧 `DATA_DIR/files` → `blobs/` 迁移：启动 WARN + README 迁移说明 | **已随架构重写失效，且同类兜底被回退 → 本轮 F4（P2）** | 4b96937 加的 `warnLegacyBlobDir`（`git log -S warnLegacyBlobDir` 只命中 4b96937 与 18f247b）和 `files.db` / `favorite.json` 拦截都在 `18f247b` 随 blob 体系一起删除；当前 [`app/app.go:129-150`](../../app/app.go#L129-L150) 的 `prepareDataDir` 只 stat/chmod/写探针。旧布局（`favorites.json`、`blobs/`、旧环境变量）现在被完全静默忽略，README 反而只写「升级前备份 `DATA_DIR` 即可」（探针 `probe-defects.sh` 缺陷4 复现） |
| F2 登录 `?next=` 开放重定向 | **已修复，成立** | [`frontend/src/LoginPage.vue:27-41`](../../frontend/src/LoginPage.vue#L27-L41) 改为 `new URL(next, origin)` 后比较 origin；`check-login-next.mjs` 直接执行登录页源码 11/11 PASS（`//host`、`/\host`、`\\host`、`javascript:`、`/auth?...` 全部回落 `/`，站内路径与中文路径原样返回） |
| F3 `DATA_DIR` 不是目录时错误文案 `%!w(<nil>)` | **已修复，成立** | [`main.go:210-216`](../../main.go#L210-L216) 分开处理 stat 失败与非目录；探针 A1/A2 PASS：`DATA_DIR "…" is not a directory`、`DATA_DIR "…" is not usable: stat …`，无 `%!w` |
| F4 `write`-only 账号不可用 | **已修复（语义随权限模型变为 fav 必须带 read）** | [`app/users.go:153-170`](../../app/users.go#L153-L170) 拒绝 `fav` 无 `read`；探针 A4 PASS：启动失败 `fav requires read; add read to permissions`；只读账号浏览/下载/分享 200，收藏 403（探针 B5） |
| F5 README 覆盖率表过期 | **不再适用（表格已随文档重写删除）** | 当前 `README.md` 无覆盖率数字，只保留 `just test` / `just check` 命令；本轮实测覆盖率见 §5.1，不再有文档对不上的数字 |
| F6 树默认展开级别未进文档 | **部分回退 → 并入本轮 F11** | `README.md:26-27` 仍写「首次打开默认展开到第二级」，代码 [`frontend/src/App.vue:169-178`](../../frontend/src/App.vue#L169-L178) 也仍是该行为，但 `DESIGN.md:95-96` 树一节已只剩「展开 / 折叠状态存 localStorage」，上轮在 DESIGN 侧补的那句在重写中丢失 |

上一轮记录里的「未修复项 / 待确认项」逐条结论：

| 上轮待确认项 | 本轮结论 | 说明 |
| --- | --- | --- |
| 1. 慢请求体没有读超时（不修，交给反代） | **接受「不修」的技术取舍，但文档回退** | 当前 `http.Server` 仍只设 `ReadHeaderTimeout`（[`main.go:87-90`](../../main.go#L87-L90)）；RESPONSE 声称补进 DESIGN §9 的取舍说明在重写后已不存在（见 F11 第 4 小项）。另：本轮发现更实际的同类问题 F3（慢下载占满静态闸门） |
| 2. `App.Blobs` 导出可替换（保留） | **不再适用** | blob 存储与 `App.Blobs` 字段已删除 |
| 3. `/api/groups/delete` 不在未鉴权路由清单（已补测试） | **不再适用** | 接口已删除 |
| 4. `just push` 只推默认远端（已改） | **接受，成立** | [`justfile:125-127`](../../justfile#L125-L127) 已 `git push origin` + `git push local` |
| 5. 其它 UI 默认值不写文档（接受） | **接受**；但树默认展开级别在 DESIGN 侧丢失（F11 第 3 小项） | — |
| 6. `USERS_FILE` 升级提示（已补 README） | **不再适用**；升级说明整体缺失已并入 F4 | 该变量早已移除，当前 README 也无相关说明 |

## 3. 发现

严重度：P0 数据丢失/安全/不可恢复；P1 正常使用功能错误；P2 特定输入、边界或执行时序错误；P3 健壮性/可维护性/体验。
除静态可证外均给出复现脚本与输出；脚本在 `scripts/` 下。

### [P2][F1] `/api/share` 与 `/api/download-url` 每个请求泄漏一个文件句柄：并发下载 URL 会把进程的 fd 配额吃光

**位置**：[`app/files.go:76-88`](../../app/files.go#L76-L88)（`issueSignedURL` 第 83 行 `if _, _, err := openFile(a.files, rel); err != nil`
只做存在性检查，成功时返回的 `*os.File` 既没用也没关）、[`app/filesystem.go:147-181`](../../app/filesystem.go#L147-L181)
（`openFile` 成功时返回已打开的句柄）、[`api/files.go:49-56`](../../api/files.go#L49-L56)（`/api/download-url`）、
[`api/files.go:60-79`](../../api/files.go#L60-L79)（`/api/share`）。

**触发条件**：任何成功的 `GET /api/download-url` 或 `POST /api/share`。页面「下载全部」会对当前视图每个文件各发一次
`download-url`；分享按钮/24h 分享各一次 `share`。

**实际结果**（`bash scripts/probe-defects.sh` 缺陷1）：

```text
PASS  缺陷1 一次 /api/share 后在进程 fd 表里看到被打开的目标文件 :: 1 >= 1
      单请求泄漏可见；300 次串行请求后 fd：8 -> 29（不同轮次 8 -> 36；GC 会关掉一部分，但增长可见）
PASS  缺陷1 300 次串行请求后 fd 数增长 :: 29 >= 9
      ulimit -n 48 + 200 并发：状态码分布      38 200     162 500
PASS  缺陷1 并发爆发下出现非 200 响应 :: 162 >= 1
PASS  缺陷1 服务日志出现 too many open files :: 244 >= 1
```

单请求后 `/proc/<pid>/fd` 中能直接看到 `…/files/sub/a.txt` 的句柄；串行请求时 GC finalizer 会回收一部分，所以增长是
「缓慢 + 依赖 GC」；并发爆发时先耗尽的却是整个进程的 fd 配额：业务请求 500（日志 `unhandled business error:
statat …: too many open files`），`http: Accept error: accept4: too many open files` 连新连接都接不进来。
默认容器 fd 限额较高，实际风险取决于部署；但这是确定存在的资源泄漏，随「下载全部」的请求数线性放大。

**修复建议**：只做存在性检查时立刻关闭句柄；或把「打开以供下载」与「检查存在」拆成两个函数：

```go
if file, _, err := openFile(a.files, rel); err != nil {
    return "", fileFailure(err)
} else {
    file.Close()
}
```

回归测试建议：在 `app` 包内断言连续多次 `IssueShareLink` / `IssueDownloadURL` 后 `len(os.ReadDir("/proc/self/fd"))` 不增长
（Linux 下可用；或做一个可计数的最小包装）。

### [P2][F2] `FILES_DIR` 里单个目录不可读或扫描中途 stat 失败 → 整个 `/api/files` 500，而 `/api/storage` 同时报 `healthy:true`

**位置**：[`app/filesystem.go:53-98`](../../app/filesystem.go#L53-L98)（`scan` 把 `WalkDir` 的 `walkErr`（第 56-58 行）
和 `d.Info()` 的错误（第 83-86 行）原样返回）、[`app/files.go:17-38`](../../app/files.go#L17-L38)
（`ListFiles` / `ListGroups` 把任何错误翻成 500 `store.files` / `store.groups`）、[`api/files.go:18-34`](../../api/files.go#L18-L34)、
[`app/storage.go:19-37`](../../app/storage.go#L19-L37) + [`api/storage.go:20-27`](../../api/storage.go#L20-L27)
（健康检查只 stat/ReadDir 根目录 + 写 `DATA_DIR` 探针，不深入扫描）。

**触发条件**：`FILES_DIR` 任意一层子目录对进程不可读（权限 000、SMB ACL、挂载中途异常）；或者
ReadDir 与逐文件 `d.Info()` 之间文件被删（SMB 侧实时增删是 DESIGN §4 明确支持的场景，`DESIGN.md:10`）。

**实际结果**（`probe-defects.sh` 缺陷2）：

```text
PASS  缺陷2 一个子目录不可读时 /api/files :: 500
PASS  缺陷2 同一时刻 /api/storage 仍报 healthy :: 命中「"healthy":true」
PASS  缺陷2 目录权限恢复后 /api/files :: 200
```

日志：`scan files failed … error="openat secret: permission denied"`。即：目录树里只要有一个坏节点，整个文件视图
（文件 + 分组）都 500，而侧栏健康指示仍是绿的——用户看到「只读目录」正常但列表加载失败，与
`DESIGN.md:117` 对 `/api/storage` 的「只读目录与收藏元数据是否可用」语义矛盾。

**修复建议**：扫描时把「无权限 / stat 时已消失」当作可跳过的子树（例如 `errors.Is(err, fs.ErrPermission)`、
`fs.ErrNotExist` 时记一条 WARN 后继续），保留其余可读部分；`/api/storage` 的「健康」要么做一次浅层扫描、
要么直接复用 `scan` 的错误，避免「storage 绿 / 列表 500」的矛盾。

### [P2][F3] 慢速 `/s` 下载与页面共用静态闸门且服务端没有写超时：少量慢连接即可让整站页面不可用

**位置**：[`main.go:110-128`](../../main.go#L110-L128)（`static` 这一层 mux 同时包住 `/s` 与站点，
`staticHandler := api.Concurrency(limits.static, static)` 后 `/s` 与 `/` 共用 `MAX_STATIC_CONCURRENCY`）、
[`api/middleware.go:37-48`](../../api/middleware.go#L37-L48)（闸门在整个 handler 期间占槽）、
[`main.go:87-90`](../../main.go#L87-L90)（`http.Server` 只有 `ReadHeaderTimeout`，无 `WriteTimeout` / `IdleTimeout`）。

**触发条件**：持有一个签名下载 URL（页面内下载或别人发来的 24 小时分享链接，**匿名可用**），同时打开若干连接
只发请求、不读响应体；槽位默认 64 个（`MAX_STATIC_CONCURRENCY`），可用环境变量调低。

**实际结果**（`probe-defects.sh` 缺陷5，`MAX_STATIC_CONCURRENCY=2` + 2 个慢连接读 8 MiB 文件）：

```text
PASS  缺陷5 基线：页面可打开 :: 200
      2 个慢速 /s 下载占用静态闸门时：页面=000（超时为 000） livez=200 api/files=200
PASS  缺陷5 慢速下载占满静态闸门时页面请求超时 :: 000
PASS  缺陷5 /livez 不受影响 :: 200
PASS  缺陷5 /api/files 不受影响 :: 200
PASS  缺陷5 慢速连接释放后页面恢复 :: 200
```

即 `GET /`（页面）被排到闸门后面直到超时，`/livez`、`/readyz`、`/api/*` 不受影响；默认 64 槽时 64 个慢连接即可
让所有页面与静态资源（含 JS/CSS）不可用。`/assets/*` 是带哈希可长期缓存的，但首次访问与未缓存用户同样受影响。

**修复建议**（任选，建议前两条都做）：给 `/s` 下载单独一组闸门，不让长下载占用页面/静态资源槽位；
给下载响应设置「写空闲超时」（`http.ResponseController.SetWriteDeadline`，每次写后刷新，避免误伤正常大文件）；
在 `DESIGN.md` §7/§9 记录该取舍（限流与超时是否完全交给反向代理）。

### [P2][F4] 升级路径被整体静默忽略：旧 `DATA_DIR`（`favorites.json`、`blobs/`、`files.db`）与旧环境变量不再读取也不提示，README 却写「升级前备份即可」

**位置**：[`app/app.go:129-150`](../../app/app.go#L129-L150)（`prepareDataDir` 只 stat / chmod / 写探针，没有任何旧布局检测；
4b96937 里的 `warnLegacyBlobDir` 与 `files.db` / `favorite.json` 拦截在 `18f247b` 删除）、
[`app/favorites.go:33-55`](../../app/favorites.go#L33-L55)（只读 `DATA_DIR/favorites/<用户名>.json`；旧版 `DATA_DIR/favorites.json` 不再读取）、
[`main.go:186-254`](../../main.go#L186-L254)（`loadConfig` 已完全不读旧版 `S3_*`、`MAX_FILE_SIZE` 等变量）、
[`README.md:134-147`](../../README.md#L134-L147)（「数据与升级」）。

**触发条件**：从 4b96937 及更早版本（blob + SQLite + `S3_*`）或 `18f247b`（`DATA_DIR/favorites.json`）升级到本提交，
沿用旧 `DATA_DIR` 与旧部署环境变量。

**实际结果**（`probe-defects.sh` 缺陷4）：

```text
PASS  缺陷4 旧 favorites.json 的收藏没有出现在列表 :: [False]
PASS  缺陷4 旧 favorites.json 仍原样躺在 DATA_DIR（未被读取/迁移） :: yes
PASS  缺陷4 启动日志里没有任何旧布局提示 :: 0
```

启动成功、无任何 WARN；旧收藏记录留在磁盘上但界面全部消失；旧 `blobs/` 目录成为孤儿（占空间、无人使用）；
旧 `S3_*` / `MAX_FILE_SIZE` 环境变量静默失效。README「升级前备份 `DATA_DIR`（用户表与收藏）即可」会让运维以为
备份 + 启动就够了，而上一轮已采纳的处置（启动 WARN + README 迁移步骤）在重写中整体消失。
全新部署不受影响。

**修复建议**：恢复轻量的启动检测（不要求自动迁移）：发现 `favorites.json` / `blobs/` / `files.db` / `favorite.json`
时打 WARN 并给出「旧布局，请按 README 迁移/清理」的提示；README「数据与升级」补一段旧版本布局与收藏格式
（全局 `favorites.json` → 每用户 `favorites/<用户名>.json`）的迁移说明，并明确 `FILES_DIR` 是新增必配项。

### [P3][F5] 收藏写盘失败时内存态已翻转：接口回 500，但同一进程后续列表显示「已收藏」，重启后丢失

**位置**：[`app/favorites.go:70-86`](../../app/favorites.go#L70-L86)（`Toggle` 先改 `f.paths` 再 `saveLocked`，失败直接返回 error，
没有回滚内存状态）、[`app/favorites.go:90-108`](../../app/favorites.go#L90-L108)、[`api/files.go:38-45`](../../api/files.go#L38-L45)。

**触发条件**：`DATA_DIR/favorites` 不可写（磁盘满、卷被改成只读、权限被运维改掉）。`/api/storage` 的健康检查也覆盖不到这一点。

**实际结果**（`probe-defects.sh` 缺陷3）：

```text
PASS  缺陷3 收藏目录只读时 PUT /api/favorites :: 500
PASS  缺陷3 错误文案 :: 命中「保存收藏失败」
PASS  缺陷3 随后列表被内存态翻成已收藏 :: [True]
PASS  缺陷3 收藏文件没有落盘
PASS  缺陷3 重启后收藏回到未收藏（未持久化） :: [False]
```

用户看到一次「保存收藏失败」的 toast，但同一会话内刷新列表却显示星标已点亮；进程重启后收藏又消失。
接口返回 500 与可观察状态不一致。

**修复建议**：先构造新集合并写盘，写成功后再提交内存（或失败时回滚本次 toggle），保证「500 就代表状态没变」。

### [P3][F6] 并发 `/readyz` 互相删除固定名探针文件，间歇返回 503

**位置**：[`app/app.go:180-214`](../../app/app.go#L180-L214)（`Ready` 用固定路径 `DATA_DIR/.ready` 先写后删，第 206-213 行；
并发时第二个请求的 `os.Remove` 拿到 ENOENT 就当成未就绪）、[`api/probes.go:17-28`](../../api/probes.go#L17-L28)、
[`main.go:122`](../../main.go#L122)（`/readyz` 有 4 个并发槽位）。

**触发条件**：≥2 个 `/readyz` 同时进入 `Ready()`（监控系统的多个探针抓取、人工 curl 与监控撞车）。

**实际结果**（`probe-defects.sh` 缺陷7）：

```text
      20 并发的状态码分布：     19 200       1 503
      20 并发的状态码分布：     17 200       3 503
      20 并发的状态码分布：     18 200       2 503
PASS  缺陷7 并发 /readyz 出现非 200（探针文件互删竞态） :: 6 >= 1
```

日志：`readiness probe failed … error="remove data dir probe: remove …/.ready: no such file or directory"`。
目录与权限都正常，纯属探针实现自相踩踏。

**修复建议**：用 `os.CreateTemp` 生成随机探针名并 `defer` 删除（忽略 ENOENT），或去掉写探针
（`Ready` 已有 `core.CheckPerm` 与对 `FILES_DIR` 的读取检查；「可写」由 `CheckStorage` 的探针负责）。

### [P3][F7] 只读化重写遗留的死代码、死产物与失效注释（含只为测试保留的生产代码）

**位置与内容**：

- [`core/validate.go:8-153`](../../core/validate.go#L8-L153)：只有 `MaxViewSegments`（:19，被 [`web.go:97`](../../web.go#L97) 使用）
  还有生产引用；`MaxFilenameBytes`、`MaxGroupNameBytes`、`MaxGroupDepth`、`MaxOrderItems`、`MaxSortOrder`、`OrderItem`、
  `IsSHA256`、`ValidFilename`、`reservedGroupNames`、`NormalizeGroupPath`、`NormalizeGroupSegment`、`SplitGroupPath`、
  `ValidOrderItems` 现在只被 `core/validate_test.go` 引用——为测试而保留的生产代码。其中
  [`reservedGroupNames`](../../core/validate.go#L65-L79) 的注释声称「名单要和 main.go 的路由、web.go 的页面表以及前端的视图路由保持一致」，
  实际 [`web.go:83-86`](../../web.go#L83-L86) 用的是另一套 `reservedViewRoots`（`assets` / `auth`），名单已分叉。
- [`core/uuid.go:1-14`](../../core/uuid.go#L1-L14)：`UUID4` 只被 `core/uuid_test.go` 使用（文件 id 现在是路径）。
- [`frontend/src/format.ts:19-23`](../../frontend/src/format.ts#L19-L23)：`formatSpeed` 无任何引用（上传/速度显示已删除）；
  同文件 `:4` 注释「年份在详情里看完整时间」也不成立——详情面板同样只显示 `MM-DD HH:mm`。
- `docs/design/file-detail-panel.png`、`docs/design/file-row-before-after.png`：已无任何文档引用，内容还是带「上传文件 / SHA-256 /
  新建分组」的旧界面。
- 失效注释：`core/fileperm.go:10`「库与 blob」、`main.go:133`「关库失败 255」、`api/middleware.go:20`「碰库」、
  `web.go:71`「/ungrouped」、[`frontend/src/App.vue:8`](../../frontend/src/App.vue#L8)「`/`『最近』」（现在 `/` 是「全部」）、
  [`frontend/src/components/DialogFrame.vue:5-7`](../../frontend/src/components/DialogFrame.vue#L5-L7) 提到的
  `ConfirmDialog` / `PromptDialog` / `GroupStatsDialog` 都已删除、`main_test.go:106`「一到三段」、
  `AGENTS.md:15` 用已删除的 `new_name` / `delete_files` / `sort_order` 当字段命名示例。

**修复建议**：删死代码与死图片；`core/validate.go` 只留 `MaxViewSegments`（可挪到 `web.go` 附近）；统一「保留路径」清单为
`web.go` 一处（见 F10）；逐条更新注释与 `AGENTS.md`。

### [P3][F8] `GET /api/files` 每次请求把整棵目录树扫描两遍

**位置**：[`api/files.go:18-34`](../../api/files.go#L18-L34)（先 `ListFiles` 再 `ListGroups`）、
[`app/files.go:17-28`](../../app/files.go#L17-L28) 与 [`app/files.go:31-38`](../../app/files.go#L31-L38)（各自调用 `a.scan`）、
[`app/filesystem.go:53-98`](../../app/filesystem.go#L53-L98)。

**触发条件**：每次 `GET /api/files`（页面刷新、下拉刷新、每次操作后刷新都会触发）。

**实际结果**：一次请求里 `fs.WalkDir` + 逐文件 `Info()` 完整做两遍；空目录也要遍历两遍。除了翻倍的计算代价，
两次扫描之间 SMB 侧的变化还会让同一次响应里的 `files` / `groups` 不一致（例如分组目录刚被删、文件记录还在）。

**修复建议**：`scan` 一次拿到 `treeSnapshot`，由 `Server.handleListFiles` 直接渲染 `files` 与 `groups`（`app` 暴露一个
`Snapshot(user)` 即可），顺带消除两次扫描之间的不一致。

### [P3][F9] `/api/storage` 的 2s 超时没有任何实际作用

**位置**：[`app/storage.go:13-37`](../../app/storage.go#L13-L37)：`context.WithTimeout(…, 2s)` 只用于开头的 `ctx.Err()` 检查（:20-24），
后面的 `fs.Stat` / `os.ReadDir` / `os.WriteFile` 都不接受 ctx，`timeout` 到点不会打断任何阻塞调用。

**触发条件**：`FILES_DIR`（SMB / NFS）或 `DATA_DIR` 所在挂载变慢或挂起——这正是健康检查要发现的场景。

**实际结果**：请求会一直阻塞到挂载返回为止，而不是按常量注释所说「超时就按不可用回报」；`/readyz` 的
`Ready()` 同样没有超时（[`app/app.go:180-214`](../../app/app.go#L180-L214)）。本条可从代码证明，但没有运行时复现
（需要真实的挂起挂载点，见 §6）。

**修复建议**：把探测放进 goroutine，用 `select` 等 `ctx.Done()` 或结果（超时即返回错误；后台探测用带超时的
子 context 收尾），或改用带 deadline 的单独 worker；再给 `/readyz` 也加一层时限。

### [P3][F10] 扫描结果与站点路由 / 路径校验不一致：一批「列表里可见、但永远打不开或下载不了」的条目

**位置**：[`app/filesystem.go:80-93`](../../app/filesystem.go#L80-L93)（反斜杠文件名、任意名字的目录都会进列表）、
[`app/filesystem.go:125-141`](../../app/filesystem.go#L125-L141)（`validateRelPath` 一律拒绝反斜杠）、
[`web.go:38-41`](../../web.go#L38-L41)（`/auth` 页面表）、[`web.go:83-86`](../../web.go#L83-L86)（`reservedViewRoots` = `assets` / `auth`）、
[`web.go:91-107`](../../web.go#L91-L107)（`*.html` 段一律不当视图路由）、[`DESIGN.md:165-177`](../../DESIGN.md#L165-L177)（已知取舍只列 `recent` / `favorites`）。

**触发条件与结果**（`probe-defects.sh` 缺陷6，一次真实实例）：

```text
列表里的分组：['api', 'assets', 'auth', 'favicon.svg', 'livez', 'normal', 'readyz', 's', '报告.html']
PASS  缺陷6 目录 auth 出现在列表 :: 命中「auth」
PASS  缺陷6 /auth 被登录页抢占（不是目录 auth 的页面） :: 命中「doctype」
PASS  缺陷6 目录 assets → 404 :: 404
PASS  缺陷6 目录 livez 被探针占用（空响应体） :: 0
PASS  缺陷6 目录 readyz 被探针占用（空响应体） :: 0
PASS  缺陷6 目录 favicon.svg 被静态文件占用 :: image/svg+xml
PASS  缺陷6 目录 api 被接口路由占用（307 到 /api/） :: 307
PASS  缺陷6 目录 s 被下载路由占用（307 到 /s/） :: 307
PASS  缺陷6 目录 报告.html → 404 :: 404
PASS  缺陷6 反斜杠文件的下载地址 :: 400
PASS  缺陷6 反斜杠文件下载错误文案 :: 命中「文件路径无效」
```

另外（手工验证）：目录里 `chmod 000` 的普通文件会照常出现在列表，点下载 → 500 `服务器内部错误`
（日志 `openat locked.txt: permission denied`；`fileFailure` 只把「不存在 / 路径非法」翻译成 404 / 400）。

**修复建议**：扫描阶段就跳过站点无法路由 / 无法下载的名字（或为其提供可用 URL 形式）；`EACCES` 至少翻译成 403 / 404
而不是 500；并在 `DESIGN.md` §9 把保留一级名（`api`、`s`、`auth`、`assets`、`livez`、`readyz`、`favicon.svg`）以及
`*.html` 结尾目录列全，避免用户看到「文件夹打不开」时没有解释。

### [P3][F11] 文档与实现不一致（DESIGN / README）

| # | 位置 | 问题 |
| --- | --- | --- |
| 1 | [`DESIGN.md:151`](../../DESIGN.md#L151) vs [`Dockerfile:47-61`](../../Dockerfile#L47-L61) / [`file-share.container:6-24`](../../file-share.container#L6-L24) | 写「容器：`readOnlyRootFilesystem`、非 root、drop ALL capabilities」，但 Dockerfile 没有 `USER`、单元也没有 `User=`，镜像默认以 root 运行（rootless podman 下容器内仍是 uid 0）。要么加非 root `USER`（并确认 `/data` 卷归属），要么把文档改成 rootless podman 的准确表述 |
| 2 | [`DESIGN.md:88`](../../DESIGN.md#L88) vs [`frontend/src/App.vue:134-139`](../../frontend/src/App.vue#L134-L139)、[:628-635](../../frontend/src/App.vue#L628-L635) | 文档写「面包屑第一项『全部』可点，随时回到根目录」；实际在「最近 / 收藏」视图第一项显示的是视图名（`最近` / `收藏`）并标成当前项，点击却跳到根目录——当前项可点击跳走，容易误操作 |
| 3 | [`DESIGN.md:95-96`](../../DESIGN.md#L95-L96) | 树一节缺「首次打开默认展开到第二级」；`README.md:26-27` 与代码都有 → 上轮 F6 在 DESIGN 侧补齐的说明在重写中丢失 |
| 4 | [`DESIGN.md:165-177`](../../DESIGN.md#L165-L177) | 上一轮待确认项 1（不加请求体读超时、交给反代）的取舍说明在重写后消失；同类「慢下载占静态闸门」也没有记录（见 F3） |
| 5 | [`README.md:47`](../../README.md#L47) vs [`Dockerfile:4`](../../Dockerfile#L4)、[workflow:63](../../.github/workflows/build-and-push-docker-image.yml#L63) | README 写 Node 26.13.0，镜像与 CI 用 26.13.1 |
| 6 | [`README.md:131`](../../README.md#L131) vs [`api/files.go:83-91`](../../api/files.go#L83-L91) | README 写「接口只认这两档」，实际 `shareLinkTTL` 还接受 `""`（默认 10 分钟）、`"10m"` / `"600"` / `"24h"` / `"86400"` 五种写法；`DESIGN.md:119` 只写 `"10m"|"24h"`。要么收紧为文档声明的两档，要么把接受的写法写全 |
| 7 | [`DESIGN.md:26`](../../DESIGN.md#L26) | 「front 上 `podman pull` 后重启服务」：公共仓库里出现内部机器昵称，违反「不得出现设备/环境特定信息」；应改为「部署机 / 运行 Quadlet 的主机」 |

**修复建议**：逐项同步文档与实现；第 1 项优先（安全表述），第 7 项直接改词。

### [P3][F12] 通用 Quadlet 模板无法按 README 描述直接部署：缺用户表与只读数据目录的挂载

**位置**：[`file-share.container:6-24`](../../file-share.container#L6-L24)（只有 `Volume=%N-data:/data` 与 `EnvironmentFile=%h/.env.%N`，
没有 `users.yaml` 挂载、也没有只读数据目录挂载或 `FILES_DIR` 示例）、[`README.md:98-113`](../../README.md#L98-L113)、
[`DESIGN.md:18-26`](../../DESIGN.md#L18-L26)。

**触发条件**：按文档把模板放进 `~/.config/containers/systemd/`、建好数据卷与 Secret 后 `systemctl --user start file-share`。

**实际结果**：应用默认 `FILES_DIR=/data/files`（[`main.go:30-32`](../../main.go#L30-L32)），而模板只把卷挂到 `/data`，
新卷里没有 `/data/files` → 启动即失败 `FILES_DIR /data/files does not exist; mount the read-only data volume there`
（探针 A3 同文案）。文档说要「只读挂成 /data/users.yaml」「只读数据目录由部署方挂载，`FILES_DIR` 指向它」，
但模板与 README 都没有给出任何挂载示例；只读核对部署机的运行单元，确实在通用模板之外手工补了这两条挂载。
（模板保持通用是对的，缺的是「部署方要补什么」的最小示例。）

**修复建议**：在 `file-share.container` 里加注释掉的通用示例（占位符，不写真实路径/卷名），例如
`# Volume=%h/<配置目录>/users.yaml:/data/users.yaml:ro`、`# Volume=<只读共享卷名>:/mnt/share:ro` +
`# Environment=FILES_DIR=/mnt/share`；或 README 部署段给出同样的最小片段，并说明 `users.yaml` 的两种放置方式
（放进数据卷 / 只读挂载）。

### [P3][F13] `window.__app` 调试句柄把 `api` / `i18n` / `session` 挂到线上页面，只为验收脚本保留

**位置**：[`frontend/src/main.ts:4-25`](../../frontend/src/main.ts#L4-L25)（注释明写「调试句柄先挂上，方便在浏览器控制台/验收脚本里调用」）。

**触发条件**：任何线上页面加载。

**实际结果**：线上页面的 `window` 上固定存在 `__app.api` / `__app.i18n` / `__app.session`。这是为测试 / 验收向生产代码
额外加的全局面；仓库内已没有任何脚本使用它（只有历史审查目录里的旧脚本），`DESIGN.md` / `README.md` 也未提。
它不额外扩大同源脚本本就能做的事（同源 JS 本来就能发请求、读写 localStorage），对正常用户也没有功能价值。

**修复建议**：删除，或用 `if (import.meta.env.DEV)` 守卫；验收脚本改为真实 UI 操作（本轮因无浏览器环境未跑 UI，
见 §6）。

## 4. 待确认事项

1. **前端 `/favorites` 直达链接的权限竞态**：[`frontend/src/App.vue:227-235`](../../frontend/src/App.vue#L227-L235) 的
   `validateView()` 在 `refresh()` 完成后运行；此时若 `loadMe()` 还没返回，`canFavorite` 仍为 false，会把 `/favorites`
   重置回根目录。`/api/me` 通常远快于 `/api/files`，本轮未能构造出失败时序；若确实发生，症状是「收藏视图刷新后跳回全部」。
   建议 `validateView` 等 `currentUser !== null` 再判断，或把 `/api/me` 结果也纳入加载门。
2. **`READYZ_TOKEN` 的长度/字符集约束未写进文档**：[`main.go:217`](../../main.go#L217) 的 `readSecret("READYZ_TOKEN", 16, 128)`
   要求 16–128 位 `[A-Za-z0-9_]`，README / DESIGN 的环境变量表只说「非空时要求 `?token=` 一致」。部署方若用带 `-` / `+` 的
   随机串会在启动时被拒；是否需要把约束写进表格（或放宽该校验）待确认。
3. **前端侧栏计数 `counts` 的 O(分组数×文件数)**（[`frontend/src/App.vue:71-76`](../../frontend/src/App.vue#L71-L76)）：
   上一轮已作为已知性能取舍记录，当前规模（数百文件）可接受；未做大数据量实测。

## 5. 构建、测试与验证记录

### 5.1 静态检查与构建（全部通过）

| 命令 | 结果 |
| --- | --- |
| `go vet ./...` | 通过（无输出，exit 0） |
| `go mod tidy -diff` | 无 diff（exit 0） |
| `git ls-files --cached --others --exclude-standard -z -- '*.go' \| xargs -0 gofmt -l` | 无输出（全部 gofmt-clean） |
| `just check` | 通过：`go vet` + `go test ./... -count=1` + `pnpm install --frozen-lockfile` + `pnpm typecheck`（`vue-tsc -b`） |
| `go test ./... -count=1` | 通过：`file-share` 0.62s / `api` 1.28s / `app` 0.006s / `core` 0.06s / `httpx` 0.004s / `i18n` 0.002s（`internal/testenv` 无测试） |
| `go test -race ./... -count=1` | 通过（6 个包全 ok，无 data race 报告） |
| `go test ./... -cover -count=1` | 通过：`main` 71.9% / `api` 80.6% / `app` 63.6% / `core` 94.8% / `httpx` 90.6% / `i18n` 93.8% |
| `just build` | 通过：前端 `vite build`（45 modules）+ `linux/amd64`、`linux/arm64` 静态链接二进制 |

工具链：`go1.27.4 linux/amd64`；`node v26.14.0`；`pnpm 12.25.1`（用非 dsh 的
`/opt/workbench/app/pnpm/pnpm`；`just check` / `just build` 均以 `PATH` 前置方式运行，`--frozen-lockfile` 未改锁文件）。

### 5.2 契约探针（`bash scripts/probe-contract.sh`，独立临时实例）：**34/34 PASS**

覆盖并通过：

- A. 启动校验：`DATA_DIR` 是普通文件 / 不存在、`FILES_DIR` 不存在、`permissions:[fav]` 无 read → 报错文案正确（复核上轮 F3/F4）。
- B. 认证与可见范围：登录、隐藏文件照常展示、空目录出现在分组；受限账号只看到授权子树 + 祖先链，给不可见文件签地址 404，
  无 fav 权限收藏 403；收藏落盘 `DATA_DIR/favorites/<user>.json` 并可取消。
- C. i18n：`Accept-Language: en-US` → `Content-Language: en` + `Vary: Accept-Language`，错误体按语言本地化（中文/英文）。
- D. 签名 URL：匿名 GET 200、HEAD 200、`Range` 206、篡改签名 403、无签名 404、非法 ttl 400、用正确密钥自签的过期 URL 401
  且文案本地化、`POST /s/…` 405 且 `Allow` 含 GET。
- E. 会话与请求体（脚本 D 段）：删掉用户后旧 token 401、同一密钥的 admin token 仍 200；>64 KiB JSON body 413。

### 5.3 缺陷复现探针（`bash scripts/probe-defects.sh`，独立临时实例）：**34/34 PASS（PASS = 缺陷复现成功）**

| 脚本小节 | 对应发现 | 关键输出 |
| --- | --- | --- |
| 缺陷1 | F1（P2） | 单请求后 fd 表出现目标文件；300 串行 fd 8→29/36；`ulimit -n 48` + 200 并发 → 38 个 200 / 162 个 500，日志 240+ 行 `too many open files` |
| 缺陷2 | F2（P2） | 子目录 000 → `/api/files` 500，同时 `/api/storage` `healthy:true`；恢复权限 200 |
| 缺陷3 | F5（P3） | 收藏目录只读 → PUT 500，随后列表 `is_favorite=true`，文件未落盘，重启后 false |
| 缺陷4 | F4（P2） | 旧 `favorites.json` 不生效、仍在磁盘；启动日志 0 条旧布局提示 |
| 缺陷5 | F3（P2） | 2 个慢 `/s` 连接（闸门=2）时页面请求超时 000，`/livez`、`/api/files` 仍 200，释放后页面 200 |
| 缺陷6 | F10（P3） | `auth`/`assets`/`livez`/`readyz`/`favicon.svg`/`api`/`s`/`报告.html` 都出现在列表却打不开；反斜杠文件下载 400 |
| 缺陷7 | F6（P3） | 20 并发 `/readyz`：每轮 1–3 个 503，日志 `remove data dir probe: no such file or directory` |

### 5.4 登录跳转检查（`node scripts/check-login-next.mjs`）：**11/11 PASS**

脚本从 `frontend/src/LoginPage.vue` 截出 `isAuthPage` / `afterLoginURL` 原文执行（不是复制逻辑）：
无 next、站内路径、站内中文路径、绝对外站、`//host`、`/\host`、`\\host`、`javascript:`、登录页自身、
登录页带参数、编码过的 `//` —— 所有解析成外站 origin 的输入都回 `/`，站内路径原样返回（复核上轮 F2）。

### 5.5 部署机运行态只读核对（可选，未改动任何配置）

只读查看确认：部署机上的 `file-share` 容器处于 `healthy`；运行镜像创建时间（2026-12-02 22:06 +0800）晚于本轮 HEAD 的
提交时间（22:04），与「CI 在 main 推送后构建」一致；容器环境 `FILES_DIR` 指向只读数据卷。其 Quadlet 单元在通用
模板之外**手工补了用户表只读挂载与只读数据目录挂载**（这印证了 F12：通用模板本身不含这两条）。未记录任何凭据，
未登录业务接口，未改动其任何配置。

## 6. 未验证 / 未覆盖的项

1. **容器镜像构建**：未执行 `docker build` / `podman build`（需要拉取 node/golang/alpine 基础镜像且多架构构建较慢，非必要）；
   Dockerfile 与 `.dockerignore` 只做了静态核对（`frontend/i18n/` 在 `COPY frontend/ ./` 范围内，`frontend/dist` 由构建阶段生成）。
   因此 `apk add` 之后的运行时镜像、`busybox wget` 健康检查未实际跑。
2. **Quadlet 实际部署**：未在本机 `systemctl --user start`；只做了模板静态审查与部署机只读核对（§5.5）。
3. **真实浏览器 UI**：本机没有 Playwright 浏览器缓存 / chrome-headless-shell，未跑 UI 探针；窄屏下拉刷新、
   抽屉箭头、移动端「更多」菜单、多文件下载的浏览器拦截、`navigator.clipboard` 回退均未实测。上轮 F2 的修复用
   Node 执行登录页源码验证；F11 第 2 小项的面包屑行为由代码直接证明，未做浏览器截图复核。
4. **挂起挂载下的超时行为（F9）**：需要真实的 SMB/NFS 挂起挂载点，未做运行时复现；该条为代码可证。
5. **大目录/大文件**：未压测十万级目录、超大文件下载、`/api/files` 响应体大小与前端 `counts` 的 O(分组×文件) 开销。
6. **SMB 实时增删与扫描竞态**：`d.Info()` 与 ReadDir 之间的删除竞态（F2 的另一条触发路径）只在代码层确认，
   本轮未构造稳定复现（用并发删除/重建文件压测 400 次请求未触发 500）。

## 7. 结论

本轮 A 部分（`4b96937..HEAD`）以 `18f247b` 的只读化重写为主体：不仅删除了 blob/SQLite/S3/上传，也删掉了上一轮 F1 的
迁移提示与文档兜底；`156d662` 之后权限与收藏模型定型（`access` + 每用户收藏），F2/F3/F4 的修复在重写中被正确保留，
F5 的过时表格随文档重写消失，F6 在 DESIGN 侧部分回退（并入 F11）。

没有发现 P0/P1。本轮共 **13 条**：**4 个 P2**（F1 文件句柄泄漏、F2 单目录不可读导致整表 500 且 storage 误报健康、
F3 慢下载占满静态闸门可让整站页面不可用、F4 旧布局/旧环境变量升级路径完全静默且文档兜底回退）+ **9 个 P3**
（收藏写失败后内存态/持久态分叉、`/readyz` 并发自相踩踏 503、死代码与失效注释/旧截图、列表请求扫描两遍、
`/api/storage` 超时无效、可见但打不开/下不动的条目、DESIGN/README 不一致、通用 Quadlet 模板缺部署示例、
线上 `window.__app` 调试句柄）。

优先建议 fixer 先处理 F1–F4：F1 与 F2 都是小改动、可加回归测试；F3 需要一点设计取舍（下载与页面分离闸门 / 写超时）；
F4 以「启动 WARN + README 升级说明」即可满足上轮已采纳的结论。F7、F11、F12、F13 属文档/清理类，可一并处理。
