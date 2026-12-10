/**
 * ESLint：Vue 3 + TypeScript，只查正确性问题，排版交给 Prettier。
 *
 * `flat/essential` 与 `vueTsConfigs.recommended` 覆盖 Vue 与 TypeScript 的推荐规则；
 * 末尾的 prettier 配置关掉所有与 Prettier 冲突的格式类规则。
 */
import {
  defineConfigWithVueTs,
  vueTsConfigs,
} from "@vue/eslint-config-typescript";
import prettier from "eslint-config-prettier/flat";
import pluginVue from "eslint-plugin-vue";

export default defineConfigWithVueTs(
  { name: "app/files-to-lint", files: ["**/*.{ts,mts,tsx,vue}"] },
  {
    name: "app/files-to-ignore",
    ignores: ["**/dist/**", "**/node_modules/**"],
  },
  pluginVue.configs["flat/essential"],
  vueTsConfigs.recommended,
  prettier,
);
