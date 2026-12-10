<script setup lang="ts">
/**
 * 主应用壳：顶栏（搜索 / 当前账号） + 左侧目录树 + 内容区表格（当前目录的子目录与文件）。
 *
 * 只读视图：数据源是 SMB 共享的只读目录，界面只提供浏览、搜索、收藏、下载与分享链接，
 * 不提供上传、删除、重命名、移动与排序。
 *
 * 视图与地址栏一一对应：`/`「全部」（根目录）、`/recent`「最近」、`/favorites`「收藏」、
 * `/<任意深度路径>`「文件夹」。
 * 切换视图用 pushState 进历史，前进 / 后退与直接打开链接都通过 routes.ts 还原；搜索词写在 `?q=` 里。
 *
 * 列表数据只在这里维护；每次操作成功后重新拉一次列表，保持与服务端一致。
 * 目录树默认全部折叠，不保存展开状态；打开页面时只按上次访问路径展开其祖先链。
 */
import { computed, onBeforeUnmount, onMounted, ref, watch } from "vue";

import ContentTable from "@/components/ContentTable.vue";
import DirTree from "@/components/DirTree.vue";
import LocaleSwitch from "@/components/LocaleSwitch.vue";
import {
  ApiError,
  downloadFile,
  getMe,
  getStorageInfo,
  listFiles,
  toggleFavorite,
} from "@/api";
import { formatSize } from "@/format";
import { ICONS } from "@/icons";
import { t } from "@/i18n";
import { viewFromPath, viewPath, type View } from "@/routes";
import { toLogin } from "@/session";
import type {
  DirEntry,
  FileItem,
  GroupItem,
  StorageInfo,
  UserInfo,
} from "@/types";

/** 「最近」最多列这么多条；搜索时不受限制。 */
const RECENT_LIMIT = 20;
const SEARCH_PARAM = "q";
const LAST_PATH_KEY = "file-share.last-path";

/* ---------- 数据 ---------- */

const files = ref<FileItem[]>([]);
const groups = ref<GroupItem[]>([]);
const loaded = ref(false);
const refreshing = ref(false);
const loadError = ref("");
const actionError = ref("");
let actionErrorTimer = 0;
let refreshSeq = 0;
const currentUser = ref<UserInfo | null>(null);
/** 当前账号能否收藏：没有 fav 权限时星标与收藏入口都不显示。 */
const canFavorite = computed(
  () => currentUser.value?.permissions.includes("fav") ?? false,
);
/** 顶部账号提示：受限账号直接列出可见目录，方便确认自己处在什么范围。 */
const userAccessHint = computed(() => {
  const user = currentUser.value;
  if (!user || (user.access.length === 1 && user.access[0] === "/"))
    return user?.name ?? "";
  return `${user.name} · ${user.access.join(", ")}`;
});
const storage = ref<StorageInfo | null>(null);
const query = ref("");
const view = ref<View>({ kind: "recent" });
/** 窄屏抽屉：侧栏在移动端默认收起。 */
const sidebarOpen = ref(false);

/* ---------- 视图与派生数据 ---------- */

/** 当前文件夹路径；非文件夹视图为空串。 */
const currentPath = computed(() =>
  view.value.kind === "group" ? view.value.group : "",
);
const keyword = computed(() => query.value.trim().toLowerCase());
const searching = computed(() => keyword.value.length > 0);
const viewKind = computed(() => view.value.kind);

function subtreeFiles(path: string): FileItem[] {
  return files.value.filter(
    (file) =>
      file.group_path === path || file.group_path.startsWith(`${path}/`),
  );
}

/** 每个文件夹子树（含后代）的文件数，给侧栏徽标与文件夹行用。 */
const counts = computed<Map<string, number>>(() => {
  const map = new Map<string, number>();
  for (const group of groups.value)
    map.set(group.path, subtreeFiles(group.path).length);
  return map;
});

/** 当前视图要列出的文件：搜索时跨全部目录，按时间倒序。 */
const visibleFiles = computed<FileItem[]>(() => {
  const all = files.value;
  if (searching.value) {
    return all
      .filter((file) => file.filename.toLowerCase().includes(keyword.value))
      .sort((a, b) => b.created_at - a.created_at);
  }
  const current = view.value;
  if (current.kind === "root") {
    return all.filter((file) => file.group_path === "").sort(byName);
  }
  if (current.kind === "recent") {
    return [...all]
      .sort((a, b) => b.created_at - a.created_at)
      .slice(0, RECENT_LIMIT);
  }
  if (current.kind === "favorites") {
    return all
      .filter((file) => file.is_favorite)
      .sort((a, b) => b.created_at - a.created_at);
  }
  return all.filter((file) => file.group_path === current.group).sort(byName);
});

function byName(a: FileItem, b: FileItem): number {
  return a.filename.localeCompare(b.filename, undefined, {
    sensitivity: "base",
  });
}

/** 内容区里的子文件夹行：根目录与目录视图（且不在搜索）才列子目录。 */
const dirs = computed<DirEntry[]>(() => {
  if (searching.value) return [];
  const kind = view.value.kind;
  if (kind !== "group" && kind !== "root") return [];
  const parent = kind === "group" ? view.value.group : "";
  return groups.value
    .filter((group) => group.parent === parent)
    .map((group) => ({
      path: group.path,
      name: group.name,
      fileCount: counts.value.get(group.path) ?? 0,
    }));
});

const pageFilesSize = computed(() =>
  visibleFiles.value.reduce((sum, file) => sum + file.size, 0),
);

/** 最近与搜索结果是跨目录的，行内要标出文件所在目录。 */
const showGroup = computed(
  () => searching.value || view.value.kind === "recent",
);

/** 搜索时面包屑只显示「搜索结果」，不显示当前目录路径。 */
const visibleCrumbs = computed(() => (searching.value ? [] : crumbs.value));

/** 面包屑：目录视图逐级展开；其它视图只有当前项。 */
const crumbs = computed<{ name: string; path: string }[]>(() => {
  if (view.value.kind !== "group") return [];
  const segments = view.value.group.split("/");
  return segments.map((name, index) => ({
    name,
    path: segments.slice(0, index + 1).join("/"),
  }));
});

/** 「最近 / 收藏」视图在面包屑末尾的视图名：作为不可点的当前项，其它视图没有这一项。 */
const viewCrumb = computed(() => {
  if (searching.value) return "";
  if (view.value.kind === "recent") return t("nav.recent");
  if (view.value.kind === "favorites") return t("nav.favorites");
  return "";
});

/** 当前视图的「全部下载」提示：下载当前可见文件（搜索结果 / 收藏 / 目录）。 */
const downloadAllCount = computed(() => visibleFiles.value.length);

/* ---------- 侧栏展开状态 ---------- */

function loadLastPath(): string | null {
  try {
    return localStorage.getItem(LAST_PATH_KEY);
  } catch {
    return null;
  }
}

/** 只记上次访问的视图路径：展开状态不落本地，刷新后重新按这条路径展开。 */
function saveLastPath(): void {
  try {
    localStorage.setItem(LAST_PATH_KEY, viewPath(view.value));
  } catch {
    /* 存不下就只在本次会话里生效 */
  }
}

/** 路径的各级前缀（不含自身）：展开后正好让该目录可见。 */
function ancestorsOf(path: string): Set<string> {
  const segments = path.split("/");
  const expanded = new Set<string>();
  for (let depth = 1; depth < segments.length; depth += 1) {
    expanded.add(segments.slice(0, depth).join("/"));
  }
  return expanded;
}

/** 上次访问路径是文件夹时返回其路径；快捷入口与根目录返回 null。 */
function groupFromStoredPath(raw: string | null): string | null {
  const parsed = raw ? viewFromPath(raw) : null;
  return parsed?.kind === "group" ? parsed.group : null;
}

/** 默认全部折叠：只展开当前目录（深链接）或上次访问目录的祖先链。 */
function initialExpanded(): Set<string> {
  const current = viewFromPath(location.pathname);
  const target =
    current?.kind === "group"
      ? current.group
      : groupFromStoredPath(loadLastPath());
  return target ? ancestorsOf(target) : new Set();
}

const expanded = ref<Set<string>>(initialExpanded());

/** 只切换展开状态：窄屏抽屉保持打开，让用户看到展开 / 收起的结果。 */
function toggleFolder(path: string): void {
  const next = new Set(expanded.value);
  if (next.has(path)) next.delete(path);
  else next.add(path);
  expanded.value = next;
}

/** 进入文件夹时展开其祖先链，保证当前目录在侧栏里可见；展开状态仍不落本地。 */
function revealCurrentFolder(next: View): void {
  if (next.kind !== "group") return;
  const current = new Set(expanded.value);
  for (const ancestor of ancestorsOf(next.group)) current.add(ancestor);
  if (current.size !== expanded.value.size) expanded.value = current;
}

/* ---------- 地址栏 ---------- */

function syncLocation(mode: "push" | "replace"): void {
  const params = new URLSearchParams();
  const search = query.value.trim();
  if (search) params.set(SEARCH_PARAM, search);
  const queryString = params.toString();
  const url = `${viewPath(view.value)}${queryString ? `?${queryString}` : ""}`;
  if (location.pathname + location.search === url) return;
  if (mode === "push") history.pushState(null, "", url);
  else history.replaceState(null, "", url);
}

/** 切换视图并同步地址栏：点导航用 push，回退 / 修正失效链接用 replace。 */
function applyView(next: View, mode: "push" | "replace" = "push"): void {
  view.value = next;
  sidebarOpen.value = false;
  syncLocation(mode);
}

/** 按地址栏还原视图与搜索词（首次加载与前进 / 后退都走这里）。 */
function syncViewFromLocation(): void {
  const params = new URLSearchParams(location.search);
  query.value = params.get(SEARCH_PARAM) ?? "";
  const next = viewFromPath(location.pathname);
  if (!next) {
    view.value = { kind: "root" };
    sidebarOpen.value = false;
    syncLocation("replace");
    return;
  }
  view.value = next;
  sidebarOpen.value = false;
  syncLocation("replace");
  if (loaded.value) validateView();
}

/** 目录不存在（或账号没有收藏权限）时回退根目录，免得刷新后停在空视图。 */
function validateView(): void {
  const current = view.value;
  if (
    current.kind === "group" &&
    !groups.value.some((group) => group.path === current.group)
  ) {
    applyView({ kind: "root" }, "replace");
  }
  // 直接打开 /favorites 时列表可能先于当前用户返回：用户还没拿到就先不回退，等 loadMe 再判断。
  if (
    current.kind === "favorites" &&
    currentUser.value !== null &&
    !canFavorite.value
  ) {
    applyView({ kind: "root" }, "replace");
  }
}

watch([query, view], () => syncLocation("replace"));
watch(
  view,
  (next) => {
    saveLastPath();
    revealCurrentFolder(next);
  },
  { immediate: true },
);

function showRoot(): void {
  applyView({ kind: "root" });
}

function showRecent(): void {
  applyView({ kind: "recent" });
}

function showFavorites(): void {
  if (!canFavorite.value) return;
  applyView({ kind: "favorites" });
}

function openFolder(path: string): void {
  applyView({ kind: "group", group: path });
}

/* ---------- 列表数据与操作 ---------- */

function isUnauthorized(error: unknown): boolean {
  return error instanceof ApiError && error.status === 401;
}

function errorText(error: unknown): string {
  if (error instanceof ApiError) return error.message;
  if (error instanceof Error && error.message) return error.message;
  return t("error.network");
}

function showActionError(error: unknown): void {
  if (isUnauthorized(error)) return; // api 客户端已经清会话跳登录页
  actionError.value = errorText(error);
  window.clearTimeout(actionErrorTimer);
  actionErrorTimer = window.setTimeout(() => {
    actionError.value = "";
  }, 5000);
  // 操作失败可能是只读目录 / 收藏元数据不可用：顺手刷新一次状态，让侧栏提示跟上。
  void loadStorage();
}

/** 拉当前用户；401 由 api 客户端跳登录页。 */
async function loadMe(): Promise<void> {
  try {
    currentUser.value = await getMe();
  } catch {
    currentUser.value = null;
  }
  // 列表可能先于当前用户返回：拿到用户后重新校验一次视图（例如直接打开 /favorites）。
  if (loaded.value) validateView();
}

/** 拉存储状态给侧栏提示用；失败只影响这行提示，不影响列表与操作。 */
async function loadStorage(): Promise<void> {
  try {
    storage.value = await getStorageInfo();
  } catch {
    storage.value = null;
  }
}

const storageText = computed(() => {
  const info = storage.value;
  if (!info) return "";
  const detail = t("storage.readonly");
  return info.healthy ? detail : `${detail}${t("storage.unreachable")}`;
});

const storageHint = computed(() => {
  const info = storage.value;
  if (!info) return "";
  if (!info.healthy && info.error) return info.error;
  return t("storage.readonly-hint");
});

const storageHealthy = computed(() => storage.value?.healthy !== false);

/**
 * 拉列表；401 由 api 客户端处理，其余错误在内容区显示 error.load。
 * 用递增序号只采用最后一次请求的结果，避免旧响应后到把新列表覆盖回去。
 */
async function refresh(): Promise<void> {
  const seq = ++refreshSeq;
  refreshing.value = true;
  try {
    const payload = await listFiles();
    if (seq !== refreshSeq) return;
    files.value = payload.files;
    groups.value = payload.groups;
    loadError.value = "";
    validateView();
  } catch (error) {
    if (seq !== refreshSeq || isUnauthorized(error)) return;
    loadError.value = t("error.load");
  } finally {
    if (seq === refreshSeq) {
      refreshing.value = false;
      loaded.value = true;
    }
  }
}

async function onFavorite(file: FileItem): Promise<void> {
  try {
    const next = await toggleFavorite(file.id, !file.is_favorite);
    const target = files.value.find((entry) => entry.id === file.id);
    if (target) target.is_favorite = next.is_favorite;
  } catch (error) {
    showActionError(error);
  }
}

async function onDownload(file: FileItem): Promise<void> {
  try {
    await downloadFile(file.id);
  } catch (error) {
    showActionError(error);
  }
}

/** 逐个签下载地址并触发下载；浏览器可能询问是否允许下载多个文件。 */
async function onDownloadAll(): Promise<void> {
  const targets = visibleFiles.value;
  try {
    for (const file of targets) await downloadFile(file.id);
  } catch (error) {
    showActionError(error);
  }
}

function logout(): void {
  toLogin();
}

/* ---------- 侧栏宽度与窗口尺寸 ---------- */

const SIDEBAR_DEFAULT_WIDTH = 248;
const SIDEBAR_MIN_WIDTH = 200;
const SIDEBAR_MAX_RATIO = 0.5;

function maxSidebarWidth(): number {
  return Math.max(
    SIDEBAR_MIN_WIDTH,
    Math.floor(window.innerWidth * SIDEBAR_MAX_RATIO),
  );
}

function clampSidebarWidth(width: number): number {
  return Math.min(
    Math.max(Math.round(width), SIDEBAR_MIN_WIDTH),
    maxSidebarWidth(),
  );
}

/** 侧栏宽度只存内存：刷新或重开页面回到默认宽度。 */
const sidebarWidth = ref(SIDEBAR_DEFAULT_WIDTH);
const resizingSidebar = ref(false);
let stopSidebarResize: (() => void) | null = null;

/**
 * 按住两栏边界的 grip 拖动：宽度实时跟随指针，只在本次会话内生效。
 * 移动 / 抬手监听挂在 window 上，指针滑出 grip 也能继续拖。
 */
function startSidebarResize(event: PointerEvent): void {
  if (event.button !== 0 || resizingSidebar.value) return;
  event.preventDefault();
  const startX = event.clientX;
  const startWidth = sidebarWidth.value;
  resizingSidebar.value = true;

  const onMove = (moveEvent: PointerEvent): void => {
    sidebarWidth.value = clampSidebarWidth(
      startWidth + moveEvent.clientX - startX,
    );
  };
  const finish = (): void => {
    resizingSidebar.value = false;
    window.removeEventListener("pointermove", onMove);
    window.removeEventListener("pointerup", finish);
    window.removeEventListener("pointercancel", finish);
    stopSidebarResize = null;
  };
  stopSidebarResize = finish;
  window.addEventListener("pointermove", onMove);
  window.addEventListener("pointerup", finish);
  window.addEventListener("pointercancel", finish);
}

/** 窄屏断点与样式里的 @media (max-width: 900px) 保持一致。 */
const NARROW_QUERY = window.matchMedia("(max-width: 900px)");
const isNarrow = ref(NARROW_QUERY.matches);

/** 窗口变窄时把侧栏夹回上限以内（宽度只存内存，不覆盖任何持久值）。 */
function onWindowResize(): void {
  sidebarWidth.value = clampSidebarWidth(sidebarWidth.value);
  isNarrow.value = NARROW_QUERY.matches;
}

/* ---------- 窄屏下拉刷新 ---------- */

/** 下拉超过这个距离（px）松手就刷新；拉得再深，指示器也最多占 PULL_MAX。 */
const PULL_THRESHOLD = 56;
const PULL_MAX = 96;
/** 手指位移到指示器位移的阻尼：比 1:1 更跟手，也不会把列表推得太远。 */
const PULL_DAMPING = 0.5;

const contentEl = ref<HTMLElement | null>(null);
const pullDistance = ref(0);
/** 手指正在往下拉：此时指示器高度直接跟随手指，不走过渡动画。 */
const pullDragging = ref(false);
const pullRefreshing = ref(false);
let pullStartY = 0;
let pullTracking = false;

/** 只有列表已经在顶部、并且是单指触摸时，才开始跟踪这次下拉。 */
function onPullStart(event: TouchEvent): void {
  if (!isNarrow.value || pullRefreshing.value) return;
  const el = contentEl.value;
  if (!el || el.scrollTop > 0 || event.touches.length !== 1) return;
  pullStartY = event.touches[0].clientY;
  pullTracking = true;
}

function onPullMove(event: TouchEvent): void {
  if (!pullTracking) return;
  const el = contentEl.value;
  if (!el || el.scrollTop > 0) {
    pullTracking = false;
    pullDragging.value = false;
    pullDistance.value = 0;
    return;
  }
  const dy = event.touches[0].clientY - pullStartY;
  // 往上滑是正常滚动：不接管手势，只把指示器收回去。
  if (dy <= 0) {
    pullDragging.value = false;
    pullDistance.value = 0;
    return;
  }
  // 到顶后继续下拉：接管手势，挡住列表回弹与浏览器自带的下拉刷新。
  if (event.cancelable) event.preventDefault();
  pullDragging.value = true;
  pullDistance.value = Math.min(PULL_MAX, dy * PULL_DAMPING);
}

async function onPullEnd(): Promise<void> {
  if (!pullTracking) return;
  const triggered = pullDragging.value && pullDistance.value >= PULL_THRESHOLD;
  pullTracking = false;
  pullDragging.value = false;
  if (!triggered) {
    pullDistance.value = 0;
    return;
  }
  // 保留阈值高度显示「正在刷新」，列表与存储状态一起重拉，完成后回弹。
  pullRefreshing.value = true;
  pullDistance.value = PULL_THRESHOLD;
  try {
    await Promise.all([refresh(), loadStorage()]);
  } finally {
    pullRefreshing.value = false;
    pullDistance.value = 0;
  }
}

/** 桌面端刷新按钮：与下拉刷新同一套动作，列表与存储状态一起重拉。 */
function onRefresh(): void {
  void Promise.all([refresh(), loadStorage()]);
}

onMounted(() => {
  window.addEventListener("popstate", syncViewFromLocation);
  window.addEventListener("resize", onWindowResize);
  syncViewFromLocation();
  void loadMe();
  void refresh();
  void loadStorage();
  // 定时重新探测存储状态：SMB 卷恢复后侧栏提示能自己变回绿色，不用等用户操作。
  storageTimer = window.setInterval(() => {
    if (document.visibilityState === "visible") void loadStorage();
  }, 30000);
});

let storageTimer = 0;

onBeforeUnmount(() => {
  window.removeEventListener("popstate", syncViewFromLocation);
  window.removeEventListener("resize", onWindowResize);
  window.clearInterval(storageTimer);
  stopSidebarResize?.();
  window.clearTimeout(actionErrorTimer);
});
</script>

<template>
  <div class="app">
    <header class="topbar">
      <button
        type="button"
        class="hamburger"
        :aria-label="t('nav.tree')"
        aria-haspopup="dialog"
        @click="sidebarOpen = true"
        v-html="ICONS.menu"
      ></button>

      <label class="search">
        <span class="search-icon" v-html="ICONS.search"></span>
        <input
          v-model="query"
          type="search"
          :placeholder="t('nav.search-placeholder')"
          :aria-label="t('nav.search-placeholder')"
        />
      </label>

      <div class="top-actions">
        <LocaleSwitch class="lang" />
        <!-- 当前账号：右上角显示名字；只读视图没有写操作 -->
        <div v-if="currentUser" class="user-chip" :title="userAccessHint">
          <span class="user-avatar" v-html="ICONS.user"></span>
          <span class="user-name">{{ currentUser.name }}</span>
          <span class="user-badge">{{ t("user.readonly") }}</span>
        </div>
        <button
          type="button"
          class="icon-btn logout"
          :title="t('action.logout')"
          :aria-label="t('action.logout')"
          v-html="ICONS.logout"
          @click="logout"
        ></button>
      </div>
    </header>

    <div
      class="body"
      :class="{ 'is-resizing': resizingSidebar }"
      :style="{ '--sidebar-width': `${sidebarWidth}px` }"
    >
      <div class="sidebar-wrap" :class="{ 'is-open': sidebarOpen }">
        <DirTree
          :groups="groups"
          :counts="counts"
          :all-count="files.length"
          :recent-count="Math.min(files.length, RECENT_LIMIT)"
          :favorites-count="files.filter((file) => file.is_favorite).length"
          :can-favorite="canFavorite"
          :view-kind="viewKind"
          :active-path="currentPath"
          :expanded="expanded"
          :storage-text="storageText"
          :storage-hint="storageHint"
          :storage-healthy="storageHealthy"
          @show-root="showRoot"
          @show-recent="showRecent"
          @show-favorites="showFavorites"
          @open-folder="openFolder"
          @toggle="toggleFolder"
        />
      </div>

      <!-- 两栏边界的 grip：只覆盖边界几像素，按住左右拖动调侧栏宽度 -->
      <div
        class="sidebar-grip"
        :class="{ 'is-active': resizingSidebar }"
        role="separator"
        aria-orientation="vertical"
        :aria-label="t('nav.resize-sidebar')"
        :title="t('nav.resize-sidebar')"
        @pointerdown="startSidebarResize"
      ></div>

      <div
        v-if="sidebarOpen"
        class="drawer-mask"
        @click="sidebarOpen = false"
      ></div>

      <main
        ref="contentEl"
        class="content"
        @touchstart="onPullStart"
        @touchmove="onPullMove"
        @touchend="onPullEnd"
        @touchcancel="onPullEnd"
      >
        <!-- 窄屏下拉刷新：高度跟随手指，松手后要么回弹，要么停在阈值处转圈刷新 -->
        <div
          class="pull"
          :class="{ 'is-live': pullDragging, 'is-refreshing': pullRefreshing }"
          :style="{ height: `${pullDistance}px` }"
          aria-hidden="true"
        >
          <span
            class="pull-icon"
            :class="{ ready: pullDistance >= PULL_THRESHOLD }"
            v-html="ICONS.refresh"
          ></span>
          <span class="pull-label">
            <template v-if="pullRefreshing">{{
              t("state.refreshing")
            }}</template>
            <template v-else-if="pullDistance >= PULL_THRESHOLD">{{
              t("state.pull-release")
            }}</template>
            <template v-else>{{ t("state.pull-down") }}</template>
          </span>
        </div>

        <div class="toolbar">
          <div class="crumbs">
            <button
              type="button"
              class="crumb"
              :class="{ current: viewKind !== 'group' && !viewCrumb }"
              @click="searching ? (query = '') : showRoot()"
            >
              {{ searching ? t("content.search-results") : t("nav.all") }}
            </button>
            <template v-if="viewCrumb">
              <span class="crumb-sep" v-html="ICONS.chevron"></span>
              <span class="crumb current">{{ viewCrumb }}</span>
            </template>
            <template v-for="(crumb, index) in visibleCrumbs" :key="crumb.path">
              <span class="crumb-sep" v-html="ICONS.chevron"></span>
              <button
                type="button"
                class="crumb"
                :class="{ current: index === visibleCrumbs.length - 1 }"
                @click="openFolder(crumb.path)"
              >
                {{ crumb.name }}
              </button>
            </template>
          </div>

          <div class="toolbar-right">
            <!-- 桌面端手动刷新：窄屏用下拉手势，这里给一个显式入口 -->
            <button
              v-if="!isNarrow"
              type="button"
              class="icon-btn refresh"
              :class="{ 'is-busy': refreshing }"
              :title="t('action.refresh')"
              :aria-label="t('action.refresh')"
              :disabled="refreshing"
              v-html="ICONS.refresh"
              @click="onRefresh"
            ></button>

            <span class="meta">
              <template v-if="searching">{{
                t("content.search-count", { count: visibleFiles.length })
              }}</template>
              <template v-else-if="viewKind === 'group'">
                {{ t("content.folder-count", { count: dirs.length }) }} ·
                {{ t("nav.file-count", { count: visibleFiles.length }) }}
              </template>
              <template v-else>{{
                t("nav.file-count", { count: visibleFiles.length })
              }}</template>
            </span>

            <button
              v-if="visibleFiles.length"
              type="button"
              class="btn download-all"
              :disabled="refreshing"
              :title="
                t('action.download-group-hint', { count: visibleFiles.length })
              "
              @click="onDownloadAll"
            >
              <span class="btn-icon" v-html="ICONS.download"></span>
              {{
                t("action.download-group-size", {
                  size: formatSize(pageFilesSize),
                })
              }}
            </button>
          </div>
        </div>

        <ContentTable
          v-if="dirs.length || visibleFiles.length"
          :dirs="dirs"
          :files="visibleFiles"
          :show-group="showGroup"
          :can-favorite="canFavorite"
          @open-folder="openFolder"
          @favorite="onFavorite"
          @download="onDownload"
          @error="showActionError"
        />

        <div v-else class="empty">
          <span
            class="empty-icon"
            v-html="searching ? ICONS.search : ICONS.folder"
          ></span>
          <p class="empty-title">
            <template v-if="!loaded">{{ t("state.loading") }}</template>
            <template v-else-if="loadError">{{ loadError }}</template>
            <template v-else-if="searching">{{ t("nav.no-results") }}</template>
            <template v-else-if="viewKind === 'favorites'">{{
              t("nav.empty-favorites")
            }}</template>
            <template v-else-if="viewKind === 'root'">{{
              t("content.empty-folder")
            }}</template>
            <template v-else-if="viewKind === 'group'">{{
              t("content.empty-folder")
            }}</template>
            <template v-else>{{ t("nav.empty-recent") }}</template>
          </p>
          <p v-if="loaded && !searching" class="empty-text">
            {{ t("content.empty-hint") }}
          </p>
        </div>

        <div v-if="actionError" class="toast" role="status">
          {{ actionError }}
        </div>
      </main>
    </div>

    <!-- 窄屏：没有工具栏的空间放「下载全部」，改成右下角悬浮按钮 -->
    <button
      v-if="isNarrow && visibleFiles.length"
      type="button"
      class="fab"
      :title="t('action.download-group-hint', { count: downloadAllCount })"
      :aria-label="
        t('action.download-group-size', { size: formatSize(pageFilesSize) })
      "
      @click="onDownloadAll"
    >
      <span class="btn-icon" v-html="ICONS.download"></span>
    </button>
  </div>
</template>

<style scoped>
.app {
  display: flex;
  flex-direction: column;
  height: 100vh;
  overflow: hidden;
}

/* ---------- 顶栏 ---------- */

.topbar {
  flex: 0 0 58px;
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 0 16px;
  background: var(--surface);
  border-bottom: 1px solid var(--line);
  z-index: 20;
}

.hamburger {
  display: none;
  width: 34px;
  height: 34px;
  align-items: center;
  justify-content: center;
  border-radius: 9px;
  color: var(--ink-2);
}

.hamburger:deep(svg) {
  width: 19px;
  height: 19px;
}

.search {
  position: relative;
  width: 320px;
  margin-left: 6px;
}

.search input {
  width: 100%;
  height: 34px;
  padding: 0 12px 0 34px;
  border: 1px solid var(--line);
  border-radius: 9px;
  background: var(--surface-2);
  color: var(--ink);
  font: inherit;
  font-size: 13px;
  outline: none;
}

.search input::placeholder {
  color: var(--ink-3);
}

.search input:focus {
  border-color: var(--accent);
  background: var(--surface);
  box-shadow: 0 0 0 3px var(--accent-soft);
}

.search-icon {
  position: absolute;
  left: 11px;
  top: 9px;
  color: var(--ink-3);
  pointer-events: none;
}

.search-icon:deep(svg) {
  width: 16px;
  height: 16px;
}

.top-actions {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 8px;
}

/* 当前账号：右上角的小胶囊，右侧挂「只读」徽标 */
.user-chip {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  max-width: 200px;
  height: 30px;
  padding: 0 10px 0 4px;
  border: 1px solid var(--line);
  border-radius: 999px;
  background: var(--surface-2);
  color: var(--ink-2);
  font-size: 12.5px;
}

.user-avatar {
  display: inline-flex;
  width: 22px;
  height: 22px;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  background: var(--surface);
  color: var(--ink-3);
}

.user-avatar:deep(svg) {
  width: 15px;
  height: 15px;
}

.user-name {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.user-badge {
  flex: 0 0 auto;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--surface);
  color: var(--ink-3);
  font-size: 10.5px;
}

/* 工具栏按钮（下载全部）与顶栏图标按钮的共用外观 */
.btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 34px;
  padding: 0 13px;
  border: 1px solid var(--line);
  border-radius: 9px;
  background: var(--surface);
  color: var(--ink);
  font: inherit;
  font-size: 13px;
  white-space: nowrap;
  transition:
    background 0.12s ease,
    border-color 0.12s ease;
}

.btn:hover {
  background: var(--surface-2);
}

.btn:disabled {
  opacity: 0.5;
  cursor: not-allowed;
}

.btn-icon {
  display: inline-flex;
}

.btn-icon:deep(svg) {
  width: 15px;
  height: 15px;
}

.icon-btn {
  width: 32px;
  height: 32px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border-radius: 8px;
  color: var(--ink-3);
  transition:
    background 0.12s ease,
    color 0.12s ease;
}

.icon-btn:deep(svg) {
  width: 17px;
  height: 17px;
}

.icon-btn:hover {
  background: var(--surface-2);
  color: var(--ink);
}

.icon-btn:disabled {
  opacity: 0.55;
  cursor: default;
}

.icon-btn:disabled:hover {
  background: none;
  color: var(--ink-3);
}

/* 刷新请求进行中：图标保持旋转，避免用户以为没点上 */
.icon-btn.is-busy:deep(svg) {
  animation: spin 0.9s linear infinite;
}

@keyframes spin {
  to {
    transform: rotate(360deg);
  }
}

/* ---------- 两栏布局 ---------- */

.body {
  flex: 1;
  display: flex;
  min-height: 0;
}

.body.is-resizing {
  user-select: none;
  cursor: col-resize;
}

.sidebar-wrap {
  display: flex;
}

.sidebar-grip {
  position: relative;
  width: 6px;
  flex: 0 0 6px;
  cursor: col-resize;
}

.sidebar-grip::after {
  content: "";
  position: absolute;
  inset: 0 2px;
  border-radius: 999px;
  background: transparent;
  transition: background 0.15s ease;
}

.sidebar-grip:hover::after,
.sidebar-grip.is-active::after {
  background: var(--accent-soft);
}

.content {
  flex: 1;
  min-width: 0;
  min-height: 0;
  overflow-y: auto;
  /* 窄屏下拉刷新自己处理手势：列表滚到顶后继续下拉不再冒泡成浏览器整页刷新 */
  overscroll-behavior-y: contain;
  padding: 16px 18px 28px;
  background: var(--surface-2);
}

/* ---------- 窄屏下拉刷新 ---------- */

/* 高度由手指位移决定；拖拽期间关掉过渡，松手回弹才走动画 */
.pull {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  height: 0;
  overflow: hidden;
  color: var(--ink-3);
  font-size: 12.5px;
  transition: height 0.2s ease;
}

.pull.is-live {
  transition: none;
}

.pull-icon {
  display: inline-flex;
  opacity: 0.6;
  transition:
    transform 0.2s ease,
    color 0.2s ease;
}

.pull-icon:deep(svg) {
  width: 16px;
  height: 16px;
}

/* 到阈值：图标转半圈并换成主题色，提示松手就刷新 */
.pull-icon.ready {
  color: var(--accent);
  transform: rotate(180deg);
}

.pull.is-refreshing .pull-icon {
  color: var(--accent);
  animation: pull-spin 0.9s linear infinite;
}

@keyframes pull-spin {
  to {
    transform: rotate(360deg);
  }
}

/* 细滚动条：轨道透明，拇指内缩成圆角胶囊 */
.content::-webkit-scrollbar {
  width: 12px;
}

.content::-webkit-scrollbar-track {
  background: transparent;
}

.content::-webkit-scrollbar-thumb {
  border: 3px solid transparent;
  border-radius: 999px;
  background-clip: padding-box;
  background-color: rgb(20 23 44 / 0.16);
}

.content::-webkit-scrollbar-thumb:hover {
  background-color: rgb(20 23 44 / 0.28);
}

/* ---------- 工具栏 / 面包屑 ---------- */

.toolbar {
  display: flex;
  align-items: center;
  gap: 14px;
  margin-bottom: 14px;
  min-height: 34px;
}

.crumbs {
  display: flex;
  align-items: center;
  gap: 2px;
  min-width: 0;
  flex-wrap: wrap;
}

.crumb {
  max-width: 240px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  padding: 4px 7px;
  border-radius: 7px;
  color: var(--ink-3);
  font-size: 13.5px;
}

.crumb:hover {
  background: var(--surface);
  color: var(--ink);
}

.crumb.current {
  color: var(--ink);
  font-size: 16px;
  font-weight: 650;
  cursor: default;
}

.crumb.current:hover {
  background: none;
}

.crumb-sep {
  display: inline-flex;
  color: var(--ink-3);
}

.crumb-sep:deep(svg) {
  width: 13px;
  height: 13px;
  transform: rotate(-90deg);
}

.toolbar-right {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 8px;
  flex: 0 0 auto;
}

.meta {
  color: var(--ink-3);
  font-size: 12px;
  white-space: nowrap;
}

/* ---------- 空状态 ---------- */

.empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 10px;
  padding: 72px 20px;
  text-align: center;
  color: var(--ink-3);
  background: var(--surface);
  border: 1px dashed var(--line);
  border-radius: var(--radius);
}

.empty-icon {
  display: inline-flex;
  color: var(--ink-3);
  opacity: 0.75;
}

.empty-icon:deep(svg) {
  width: 42px;
  height: 42px;
}

.empty-title {
  margin: 0;
  color: var(--ink-2);
  font-size: 15px;
}

.empty-text {
  margin: 0;
  font-size: 13px;
}

.toast {
  position: fixed;
  left: 50%;
  bottom: 28px;
  z-index: 90;
  max-width: 80vw;
  transform: translateX(-50%);
  padding: 10px 16px;
  border-radius: 10px;
  background: rgb(22 25 38 / 0.92);
  color: #fff;
  font-size: 13px;
  box-shadow: var(--shadow-md);
}

.drawer-mask {
  display: none;
}

/* 窄屏右下角「下载全部」悬浮按钮 */
.fab {
  position: fixed;
  right: 16px;
  bottom: calc(16px + env(safe-area-inset-bottom, 0px));
  z-index: 60;
  width: 54px;
  height: 54px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  background: var(--accent);
  color: #fff;
  box-shadow: var(--shadow-lg);
}

.fab:deep(svg) {
  width: 22px;
  height: 22px;
}

@media (max-width: 900px) {
  .hamburger {
    display: inline-flex;
  }

  .search {
    width: auto;
    flex: 1;
    margin-left: 0;
  }

  .top-actions :deep(.locale-switch) {
    display: none;
  }

  /* 窄屏顶栏只留一个头像，名字和只读徽标收进 title */
  .user-chip {
    height: 34px;
    padding: 0 2px;
    border-color: transparent;
    background: transparent;
  }

  .user-chip .user-name,
  .user-chip .user-badge {
    display: none;
  }

  .sidebar-wrap {
    position: fixed;
    top: 0;
    bottom: 0;
    left: 0;
    z-index: 85;
    transform: translateX(-100%);
    transition: transform 0.2s ease;
    box-shadow: var(--shadow-lg);
  }

  .sidebar-wrap.is-open {
    transform: translateX(0);
  }

  /* 窄屏没有两栏布局，边界 grip 一并隐藏 */
  .sidebar-grip {
    display: none;
  }

  .drawer-mask {
    display: block;
    position: fixed;
    inset: 0;
    z-index: 84;
    background: rgb(22 25 38 / 0.4);
  }

  .content {
    /* 底部留出 FAB 的空间，避免挡住列表最后一行 */
    padding: 14px 14px 92px;
  }

  .toolbar {
    flex-wrap: wrap;
    gap: 8px;
  }

  .meta {
    display: none;
  }

  .crumb {
    max-width: 140px;
  }

  /* 「下载全部」在窄屏收进右下角悬浮按钮 */
  .toolbar-right .download-all {
    display: none;
  }
}
</style>
