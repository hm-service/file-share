# 响应：file-share 交叉审查（2026-12-04T02-50-07+0800_b3cc48）

- 对应审查记录：[REVIEW.md](REVIEW.md)，被审查提交 `b3cc4812af927945c76309107147b96ad5016fd1`。
- 响应时间：2026-12-04T03:21:00+08:00（Asia/Shanghai）。
- 修复提交：`交叉审查 2026-12-04T02-50-07+0800_b3cc48：修复 F1–F13 并补 RESPONSE`。
  本轮修复、审查记录与本文件在同一个提交里。
- 验证环境：go1.27.4、node v26.14.0、pnpm 12.25.1（`/opt/workbench/app/pnpm/pnpm`）；所有测试与
  探针都在本机运行，临时实例使用 `/tmp` 下的临时 `DATA_DIR` / `FILES_DIR`，结束后已清理。

## 1. 逐条回应

### [P2][F1] 已修复

- 位置：`app/files.go` 的 `issueSignedURL`。
- 做法：存在性检查得到的 `*os.File` 立即 `Close()`（原实现丢弃返回值，签一次 URL 泄漏一个 fd）。
- 验证：新增回归测试 `TestIssueSignedURLClosesFileHandle`（签发后在 `/proc/self/fd` 里搜不到目标文件）；
  复跑审查方的 `scripts/probe-defects.sh`：「缺陷1」由复现变不复现——300 次串行请求后 fd 8→8，
  `ulimit -n 48` + 200 并发全部 200，日志无 `too many open files`。

### [P2][F2] 已修复

- 位置：`app/filesystem.go` 的 `scan`，`app/files.go` 的 `Snapshot`。
- 做法：`WalkDir` 回调和 `d.Info()` 遇到 `fs.ErrPermission` / `fs.ErrNotExist` 时跳过该子树（或该条目）
  并记 WARN，其余可读部分照常返回；目录元数据可读、内容不可读时把已收集的该目录一并去掉，
  避免列出永远为空的目录。`/api/storage` 的探测范围不变：列表不再因单目录失败而 500，
  「storage 绿 / 列表 500」的矛盾随之消失。
- 验证：新增回归测试 `TestScanSkipsUnreadableSubtree`（`chmod 000` 子目录后扫描成功、不含该子树）；
  `probe-defects.sh`「缺陷2」中 `/api/files` 由 500 变 200。

### [P2][F3] 已修复

- 位置：`main.go` 的 `newRootHandler` / `readConcurrencyLimits`，`api/middleware.go` 的默认值，
  `api/files.go` 的 `serveDownload`。
- 做法：`/s` 与页面 / 静态资源分成两组闸门，新增 `MAX_DOWNLOAD_CONCURRENCY`（默认 8，
  `api.DefaultDownloadConcurrency`）；下载响应用 `http.ResponseController.SetWriteDeadline` 在每次写入前
  刷新一个 5 分钟写空闲 deadline，慢客户端不读响应体时写调用超时、连接断开、槽位释放。
  `DESIGN.md` §9 与 README 环境变量表记录该取舍与新变量。
- 验证：新增 `TestRootHandlerSeparatesDownloadGateFromStatic`（下载组 0 槽位时页面仍 200）、
  `TestIdleTimeoutWriterPassesThrough`，并更新 `TestReadConcurrencyLimits` 覆盖新变量；
  `probe-defects.sh`「缺陷5」中两个慢速 `/s` 连接占满下载闸门时页面仍 200（原来超时）。

### [P2][F4] 已修复

- 位置：`app/app.go` 的 `warnLegacyLayout`，`README.md` 的「数据与升级」。
- 做法：启动时检测 `DATA_DIR` 下的 `favorites.json`、`blobs/`、`files.db`、`favorite.json`，命中即打 WARN
  （含路径与处理提示），不自动迁移；README 增加旧版本升级表（全局收藏文件需拆成每用户
  `favorites/<用户名>.json`、`blobs/` 与 `files.db` 可清理、`S3_*` / `MAX_FILE_SIZE` 已移除、
  `FILES_DIR` 为新增必配项），并说明启动只提示不迁移。
- 验证：新增 `TestWarnLegacyLayout`；`probe-defects.sh`「缺陷4」启动日志出现 2 条旧布局提示。

### [P3][F5] 已修复

- 位置：`app/favorites.go` 的 `Toggle` / `saveLocked`。
- 做法：先复制出下一版集合、写盘成功后再替换内存态；写盘失败时返回错误且内存不变，
  保证「接口 500 = 状态没变」。
- 验证：新增 `TestToggleFavoriteKeepsMemoryOnWriteFailure`（收藏目录只读时失败，已收藏项仍在、
  新项不出现）；`probe-defects.sh`「缺陷3」写失败后列表仍为未收藏。

### [P3][F6] 已修复

- 位置：`app/app.go` 的 `Ready` / `probeReady`。
- 做法：就绪探针改用 `os.CreateTemp` 生成随机名字并删除，不再使用固定 `.ready` 文件。
- 验证：新增 `TestConcurrentReadyProbesSucceed`（20 并发探针全部成功）；
  `probe-defects.sh`「缺陷7」三轮 20 并发全部 200，日志无 `remove data dir probe` 失败。

### [P3][F7] 已修复

- 删除 `core/validate.go`、`core/uuid.go` 与对应测试：`MaxViewSegments` 改为 `web.go` 的
  `maxViewSegments`，保留路径清单由新的 `core/viewpath.go` 提供。
- 前端删除无引用的 `formatSpeed`、`docs/design/file-detail-panel.png`、`docs/design/file-row-before-after.png`。
- 逐条更新失效注释：`core/fileperm.go`（库 / blob）、`api/probes.go`（数据库）、`api/middleware.go`（碰库）、
  `web.go`（`/ungrouped`）、`i18n/i18n.go`（不落库）、`main_test.go`（一到三段）、
  `frontend/src/App.vue` 与 `DialogFrame.vue` 的过时说明；`AGENTS.md` 的字段命名示例改为现行字段。
- 验证：`just check`（gofmt / vet / test / typecheck）全绿；`gofmt -l` 无输出；`git grep` 确认删除项
  在仓库内无引用（`code-reviews/` 历史脚本除外）。

### [P3][F8] 已修复

- 位置：`app/files.go` 的 `Snapshot`，`app/filesystem.go` 的 `scan`，`api/files.go` 的 `handleListFiles`。
- 做法：`scan` 直接返回导出的 `Snapshot{Files, Groups}`；`api` 的列表接口只调用一次 `App.Snapshot`。
  `ListFiles` / `ListGroups` 保留为基于 `Snapshot` 的薄封装，测试继续使用。
- 验证：现有扫描 / 可见范围测试全部通过；一次 `/api/files` 只遍历一次目录树（代码可见），
  响应内容与旧实现一致。

### [P3][F9] 已修复

- 位置：`app/storage.go` 的 `CheckStorage` / `probeStorage`，`app/app.go` 的 `Ready`。
- 做法：文件系统调用不接受 context，因此把探测放进 goroutine，用 `select` 等结果或 2 秒超时；
  超时按不可用 / 未就绪回报。注释说明挂起期间后台 goroutine 会滞留到挂载恢复（数量与探测频率同阶）。
- 验证：并发就绪测试覆盖正常路径；挂起挂载下的超时行为未做运行时复现（见 §3 未验证项），
  代码路径可证。

### [P3][F10] 已修复

- 位置：新增 `core/viewpath.go`，`app/filesystem.go` 的 `viewBlocked`，`app/files.go` 的 `fileFailure`，
  `DESIGN.md` §9。
- 做法：统一保留一级名（`api`、`s`、`auth`、`assets`、`livez`、`readyz`、`favicon.svg`、`recent`、`favorites`），
  扫描时跳过保留名的一级目录、`*.html` 结尾的目录（整棵子树）与含反斜杠的名字（文件与目录）；
  `fileFailure` 把 `fs.ErrPermission` 映射为 403 与新文案键 `file.forbidden`（中英两份 `.lang` 已加，
  后端契约测试同步）。`DESIGN.md` §9 把保留名、跳过的名字与「无读权限文件下载 403」写全。
- 验证：新增 `TestScanSkipsPathsSiteCannotRoute`、`TestOpenDownloadReportsPermissionDenied`；
  `probe-defects.sh`「缺陷6」列表只剩正常目录，保留名与 `报告.html` 目录不再出现，
  反斜杠文件不进入列表。

### [P3][F11] 已修复（7 项）

| # | 处置 |
| --- | --- |
| 1 | `DESIGN.md` / README 的安全表述改为准确描述：rootless podman、容器内 uid 0 映射宿主非特权用户、只读根文件系统、`NoNewPrivileges`、drop ALL capabilities（镜像未设 `USER`，不声称非 root 运行）。 |
| 2 | 面包屑实现对齐文档：第一项恒为可点的「全部」（搜索时为「搜索结果」），「最近 / 收藏」在其后作为不可点的当前项；`App.vue` 已改。 |
| 3 | `DESIGN.md` 树一节补「首次打开默认展开到第二级」。 |
| 4 | `DESIGN.md` §9 补「不设请求体读超时、交给反向代理」与下载独立闸门 / 写空闲超时的取舍。 |
| 5 | README 的 Node 版本改为 26.13.1。 |
| 6 | TTL 写法在 README 与 DESIGN 写全（省略 / `"10m"` / `"600"` → 10 分钟；`"24h"` / `"86400"` → 24 小时）。 |
| 7 | `DESIGN.md` 中内部机器昵称改为「部署机」，全文复查无主机名、IP、真实卷名与真实路径（仅回环地址与占位符）。 |

验证：Playwright（chrome-headless-shell）在临时实例上检查 `/recent` 与 `/favorites` 面包屑：
第一项为可点按钮「全部」，第二项为不可点的 span 当前视图名，点「全部」回到根目录；浏览器控制台无错误。

### [P3][F12] 已修复

- `file-share.container` 增加注释掉的通用挂载示例（用户表只读文件挂载、只读数据卷挂载 +
  `Environment=FILES_DIR`，全部占位符）；README 部署段给出同样的最小片段，并说明 `users.yaml`
  的两种放置方式（放进数据卷 / 只读文件挂载）。
- 验证：`systemd-analyze`/quadlet 静态格式未变（只加注释）；模板仍能通过 `quadlet -dryrun -user` 解析。

### [P3][F13] 已修复

- 删除 `frontend/src/main.ts` 的 `window.__app` 与 `declare global`，同步文件头注释；
  `git grep -n "__app" -- ':!code-reviews'` 无命中。
- 验证：`pnpm typecheck` 与 `pnpm build` 通过；Playwright 加载页面控制台无错误。

## 2. 待确认事项

1. **`/favorites` 直达链接的权限竞态**：已修复。`validateView` 在 `currentUser` 尚未返回时不按权限回退，
   `loadMe` 拿到用户后重新校验一次；用只有 `read` 权限的账号直接打开 `/favorites`，
   页面回退到根目录「全部」（Playwright 验证）。
2. **`READYZ_TOKEN` 长度 / 字符集约束未写进文档**：已按实现补进 README 与 DESIGN 的环境变量表
   （16–128 位 `[A-Za-z0-9_]`）；实现未放宽。
3. **前端 `counts` 的 O(分组数 × 文件数)**：维持现状（已知取舍，当前规模可接受），本轮未改；
   若后续文件规模上升，可与 `/api/files` 的响应结构一起调整。

## 3. 构建与测试

| 命令 | 结果 |
| --- | --- |
| `just check` | 通过：gofmt 检查、`go vet ./...`、`go test ./... -count=1`、`pnpm typecheck` |
| `go test ./... -count=1` | 全部通过（`file-share`、`api`、`app`、`core`、`httpx`、`i18n`） |
| `go test -race ./... -count=1` | 全部通过，无 data race |
| `just build` | 通过：`vite build` + linux/amd64、linux/arm64 静态链接二进制 |
| `bash code-reviews/2026-12-04T02-50-07+0800_b3cc48/scripts/probe-defects.sh` | 缺陷 1、2、3、4、5、6、7 均不再复现（原 PASS 变为 FAIL，即修复生效） |
| Playwright UI 检查（临时实例） | 重拍 `docs/screenshot-*.png` 6 张；面包屑、语言切换、`/favorites` 权限回退通过；控制台无错误 |

测试数量变化：新增 9 个测试函数（`app` 7 个：F1、F2、F4、F5、F6、F10 ×2；`api` 1 个：写空闲包装；
`main` 1 个：下载闸门分离），并更新 `TestReadConcurrencyLimits` 覆盖 `MAX_DOWNLOAD_CONCURRENCY`；
顶层测试函数共 98 个。

## 4. 未自动验证 / 未修复项

1. **挂起挂载下的超时行为（F9）**：需要真实挂起的 SMB/NFS，本轮未做运行时复现，仅代码可证。
2. **容器镜像与 Quadlet 运行**：`docker build` / `podman build` 与 `systemctl --user start`
   未在本轮重跑（本机构建依赖网络镜像，非必要）；Dockerfile 本轮只改注释级内容，
   `file-share.container` 只加注释示例，静态检查通过。
3. **大目录与超大文件压测**：未做十万级目录、大文件慢速下载的压测；F3 的写空闲超时只在
   探针层面验证了不破坏正常输出，真实慢连接断开行为未压测。
4. **`counts` 的 O(分组数 × 文件数)**：维持已知取舍（见 §2 第 3 条）。
5. **`window.__app` 的历史验收脚本**：`code-reviews/` 里的旧脚本仍引用它，历史记录未改动。
