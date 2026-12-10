/**
 * 极简 i18n：文案表在 frontend/i18n/ 下的 zh-cn.lang / en-us.lang（JSON），
 * 键是点号分层的符号名。
 *
 * - 键集合用联合类型写死：`t()` 的参数是 MessageKey，模板里写错键编译不过。
 * - 运行期查不到就原样回键名，不做回退，坏键在界面上一眼可见。
 * - 语言存 localStorage（file-share.locale），切换时同步 <html lang> 与标题；
 *   `t()` 读的是响应式 ref，模板会在切换后自动重渲染，不需要整页 reload。
 */
import { ref } from "vue";

import enSource from "../i18n/en-us.lang?raw";
import zhSource from "../i18n/zh-cn.lang?raw";

const STORAGE_KEY = "file-share.locale";

export interface Language {
  readonly id: LocaleId;
  /** 语言自称，不翻译。 */
  readonly label: string;
  /** 写进 <html lang> 的 BCP 47 值。 */
  readonly htmlLang: string;
}

export type LocaleId = "zh-Hans" | "en";

export const LANGUAGES: readonly Language[] = [
  { id: "zh-Hans", label: "中文", htmlLang: "zh-CN" },
  { id: "en", label: "EN", htmlLang: "en" },
];

/** 所有界面文案的键；中英两栏都缺一不可。 */
export type MessageKey =
  | "app.title"
  | "app.tagline"
  | "auth.hero-title"
  | "auth.point.instant"
  | "auth.point.share"
  | "auth.point.private"
  | "auth.title"
  | "auth.hint"
  | "auth.username-placeholder"
  | "auth.password-placeholder"
  | "auth.submit"
  | "auth.error"
  | "nav.recent"
  | "nav.favorites"
  | "nav.all"
  | "nav.root"
  | "nav.tree"
  | "nav.resize-sidebar"
  | "nav.search-placeholder"
  | "nav.file-count"
  | "nav.no-results"
  | "nav.empty-recent"
  | "nav.empty-favorites"
  | "nav.no-groups"
  | "action.favorite"
  | "action.unfavorite"
  | "action.download"
  | "action.download-group-size"
  | "action.download-group-hint"
  | "action.refresh"
  | "action.share"
  | "action.copy-link"
  | "action.copy-curl"
  | "action.copy-wget"
  | "action.ttl-10m"
  | "action.ttl-24h"
  | "action.copied"
  | "action.expand-group"
  | "action.collapse-group"
  | "action.cancel"
  | "action.close"
  | "action.logout"
  | "column.name"
  | "column.size"
  | "column.modified"
  | "column.actions"
  | "file.detail.title"
  | "file.detail.size"
  | "file.detail.time"
  | "file.detail.group"
  | "file.detail.path"
  | "meta.unknown-time"
  | "lang.label"
  | "state.loading"
  | "state.pull-down"
  | "state.pull-release"
  | "state.refreshing"
  | "error.load"
  | "error.copy"
  | "error.network"
  | "storage.readonly"
  | "storage.readonly-hint"
  | "storage.unreachable"
  | "user.readonly"
  | "content.folder-count"
  | "content.item-count"
  | "content.empty-folder"
  | "content.empty-hint"
  | "content.search-results"
  | "content.search-count";

const messages: Record<LocaleId, Record<string, string>> = {
  "zh-Hans": JSON.parse(zhSource) as Record<string, string>,
  en: JSON.parse(enSource) as Record<string, string>,
};

/** 浏览器语言 / 存下来的值归一化；认不出来返回空串。 */
function normalizeLocale(value: string | null | undefined): LocaleId | "" {
  const text = String(value ?? "").toLowerCase();
  if (text.startsWith("en")) return "en";
  if (text.startsWith("zh")) return "zh-Hans";
  return "";
}

function detectLocale(): LocaleId {
  try {
    const saved = normalizeLocale(localStorage.getItem(STORAGE_KEY));
    if (saved) return saved;
  } catch {
    /* 隐私模式可能禁写 localStorage，忽略，用浏览器语言兜底 */
  }
  return normalizeLocale(navigator.language) || "zh-Hans";
}

/** 当前语言（响应式）。 */
export const locale = ref<LocaleId>(detectLocale());

/** 当前页标题对应的键；setLocale 之后要跟着换。 */
let titleKey: MessageKey = "app.title";

export function getLocale(): LocaleId {
  return locale.value;
}

export function currentLanguage(): Language {
  return (
    LANGUAGES.find((language) => language.id === locale.value) ?? LANGUAGES[0]
  );
}

/** 切语言：写 localStorage + 同步 <html lang> 与标题。 */
export function setLocale(next: LocaleId): void {
  locale.value = next;
  try {
    localStorage.setItem(STORAGE_KEY, next);
  } catch {
    /* 存不下就算了，本次会话里照常生效 */
  }
  document.documentElement.lang = currentLanguage().htmlLang;
  document.title = t(titleKey);
}

/** 页面挂载时调一次：把标题与 <html lang> 换成当前语言。 */
export function applyDocumentLocale(key: MessageKey = "app.title"): void {
  titleKey = key;
  document.documentElement.lang = currentLanguage().htmlLang;
  document.title = t(key);
}

/** 取文案：`{name}` 占位符逐个替换；未知键原样返回键名。 */
export function t(
  key: MessageKey,
  vars?: Record<string, string | number>,
): string {
  const text = messages[locale.value][key];
  if (text === undefined) return key;
  let out = text;
  if (vars) {
    for (const [name, value] of Object.entries(vars)) {
      out = out.split(`{${name}}`).join(String(value));
    }
  }
  return out;
}
