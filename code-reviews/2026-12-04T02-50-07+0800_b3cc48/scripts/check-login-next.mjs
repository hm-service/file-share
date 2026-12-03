#!/usr/bin/env node
/**
 * 复核上一轮 F2（登录 ?next= 开放重定向）的修复是否在 HEAD 上成立。
 *
 * 不是重写一份逻辑：直接从 frontend/src/LoginPage.vue 里截出 isAuthPage / afterLoginURL
 * 两个函数原文，用 Function 注入一个假的 location 执行 —— 验证的是仓库里的真实代码。
 * 判定标准：所有会被解析成外站 origin 的 next 都必须回 "/"；站内路径原样返回。
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const vuePath = path.resolve(here, "../../../frontend/src/LoginPage.vue");
const source = fs.readFileSync(vuePath, "utf8");

const start = source.indexOf("function isAuthPage");
const end = source.indexOf("async function submit");
if (start < 0 || end < 0 || end <= start) {
  console.error("无法从 LoginPage.vue 截出 isAuthPage / afterLoginURL");
  process.exit(2);
}
// 去掉 TS 类型标注，交给 Function 当 JS 执行
const functions = source.slice(start, end).replace(/:\s*(string|boolean|number|URL)\b/g, "");
const ORIGIN = "http://127.0.0.1:18100";

function afterLoginURL(search) {
  const location = { origin: ORIGIN, search };
  // eslint-disable-next-line no-new-func
  return new Function("location", `${functions}\nreturn afterLoginURL();`)(location);
}

const cases = [
  { name: "无 next", search: "", want: "/" },
  { name: "站内路径", search: "?next=%2Frecent%3Fq%3Da", want: "/recent?q=a" },
  { name: "站内中文路径", search: "?next=%2F%E7%BB%84A", want: "/%E7%BB%84A" },
  { name: "绝对外站", search: "?next=https%3A%2F%2Fevil.example%2Fx", want: "/" },
  { name: "协议相对 //", search: "?next=%2F%2Fevil.example", want: "/" },
  { name: "反斜杠 /\\", search: "?next=%2F%5Cevil.example", want: "/" },
  { name: "反斜杠开头 \\\\", search: "?next=%5C%5Cevil.example", want: "/" },
  { name: "javascript: scheme", search: "?next=javascript%3Aalert(1)", want: "/" },
  { name: "回到登录页自身", search: "?next=%2Fauth", want: "/" },
  { name: "登录页带参数", search: "?next=%2Fauth%3Fnext%3D%2F%2Fevil.example", want: "/" },
  { name: "编码过的 // 保持在同一路径下", search: "?next=%2F%252Fevil.example", want: "/%2Fevil.example" },
];

let pass = 0;
let fail = 0;
for (const item of cases) {
  let got;
  try {
    got = afterLoginURL(item.search);
  } catch (error) {
    got = `throw:${error.message}`;
  }
  const ok = got === item.want;
  if (ok) {
    pass += 1;
    console.log(`PASS  ${item.name} :: ${got}`);
  } else {
    fail += 1;
    console.log(`FAIL  ${item.name} :: want=${item.want} got=${got}`);
  }
}

console.log(`\n== 结果：PASS=${pass} FAIL=${fail} ==`);
process.exit(fail === 0 ? 0 : 1);
