/**
 * 主页面（/）的入口：装配根组件。
 *
 * 没有会话就直接去 /auth；页面壳的文案与语言在挂载前先按浏览器语言应用。
 */
import { createApp } from "vue";

import App from "@/App.vue";
import * as i18n from "@/i18n";
import * as session from "@/session";
import "@/style.css";

i18n.applyDocumentLocale("app.title");
if (session.requireSession()) {
  createApp(App).mount("#app");
}
