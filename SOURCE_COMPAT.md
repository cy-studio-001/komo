# legado 书源兼容性声明

> **KOMO 不是 legado 的完整替代品，也不宣称「完全兼容 legado」。**
> 本文档逐项列出实际支持与不支持的语法，便于你判断某个书源能否使用。
> 所有「不支持」的语法在运行时会返回**明确错误**（含规则名、源名、URL），不会静默返回空值。

---

## 一、规则引擎

| 引擎 | 状态 | 前缀 | 说明 |
|---|---|---|---|
| CSS 选择器 | ✅ 完整可用 | `@css:` | 基于 `html` + `csslib`；支持类、ID、属性、后代/子代组合、分组、`:first-child`、`:last-child`、`:nth-child()`、`:not()`、`:has()`；csslib 未实现的 `:nth-of-type()`、`:first-of-type`、`:last-of-type` 由内置回退求值器补齐 |
| JSONPath | ✅ 可用 | `@json:` / `@jsonpath:` | 支持 `$`、`.key`、`..key`、`['key']`、`[0]`、`[-1]`、`[*]`、`[1,2]`、`[?(@.k=='v')]`、`[?(@.k)]`；命中数组时**展开为多条记录**（`$.results` 才有书籍列表语义） |
| 正则 | ✅ 可用 | `@regex:` | 首个匹配；有捕获组时按组返回，否则返回整体；支持 `##pattern##replacement##`（`$1` 反向引用） |
| JS | ⚠️ ES5 子集 | `@js:`、`<js>…</js>` | 见第四节；在独立 isolate 中执行，5s 超时 + 指令预算 |
| XPath | ✅ 子集可用 | `@xpath:` | 基于 `html` DOM 的 XPath 子集求值器：轴（`/` `//` `.` `..` `@` `::`）、节点测试（`*` `text()` `node()`）、谓词（`[n]` `[last()]` `[position()]` `[@attr]` `contains()` `starts-with()` `not()` `and/or`）、字符串函数（`string()` `normalize-space()`）。不支持的 XPath 构型抛可读错误，不静默返回空 |
| 纯文本 | ✅ | 无前缀 / `@text:` | 行内包含该文本即命中（不区分位置） |

**无前缀时的判定顺序**（可在日志中追踪）：

1. `@css:` / `@json:` / `@jsonpath:` / `@xpath:` / `@js:` / `@regex:` / `@text:` 显式前缀
2. `<js>…</js>` 代码块
3. 以 `$` 开头（含 `$.`、`$..`、`$[`）→ JSONPath
4. 以 `//`、`/html`、`/body` 开头 → XPath（随后报「不支持」）
5. 以 `class.` / `id.` / `tag.` / `text.` / `children.` 开头 → CSS
6. 含 `.` / `#` / `>` / `[` / `:` 的片段 → CSS
7. 含正则元字符（`\ ^ $ * + ? ( ) | [ ] { }`）→ 正则
8. 其余 → 纯文本

---

## 二、规则组合语法

| 语法 | 状态 | 说明 |
|---|---|---|
| `a && b` | ✅ | 依次在上一级结果上继续求值（链式） |
| `a \|\| b` | ✅ | 取第一个非空结果 |
| `{{key}}` | ✅ | 搜索关键词（在搜索 URL 中自动 URL 编码） |
| `{{page}}` | ✅ | 当前页码 |
| `{{searchKey}}` | ✅ | 同 `{{key}}` |
| `{{searchPage}}` | ✅ | 同 `{{page}}` |
| `{{baseUrl}}` | ✅ | 当前页 URL |
| `@text` | ✅ | 节点文本 |
| `@ownText` | ✅ | 仅取直接文本子节点，不含后代元素文本 |
| `@href` / `@src` / `@url` | ✅ | 自动补全为绝对 URL（基于当前页） |
| `@html` | ✅ | 节点 outerHTML |
| `@content` | ✅ | HTML 节点读取 `content` 属性，缺失时退回节点文本（正文清洗由阅读器完成） |
| `@value` / `@title` / `@alt` / `@data-*` | ✅ | 原样读取同名属性 |
| `.N` / `[N]` 索引 | ✅ | 支持负数（`-1` 取最后一个） |
| `##pattern##replace##` | ✅ | 支持 `$1` 反向引用；仅 `##pattern##` 表示删除匹配 |
| `@` 开头的 URL 拼接 | ✅ | 结果若是相对路径，按当前页 URL 解析 |

**legado 点号选择器**：`class.book-list` → `.book-list`，`id.main` → `#main`，`tag.li` → `li`。

---

## 三、书源字段映射

| legado 字段 | KOMO 内部模型 | 说明 |
|---|---|---|
| `bookSourceUrl` | `KomoBookSource.url` | 主键，导入去重依据 |
| `bookSourceName` / `Group` / `Type` / `Comment` | 同名语义字段 | |
| `enabled` / `enabledExplore` | `enabled` / `enabledExplore` | |
| `header` | `header`（`Map<String,String>`） | 支持 JSON 字符串与 `k:v` 行文本 |
| `cookie` | `cookie`（字符串） | 原样作为 `Cookie` 请求头透传到所有书源请求；数据库 v2 迁移新增该列 |
| `searchUrl` + `ruleSearch` | `searchUrl` + `SearchRule` | `searchUrl` 支持三种写法：URL 模板、`<js>…</js>` 脚本、`@js:` 表达式；脚本拿到**未编码**的 `key` 并自行编码；`url,{options}` 后缀可声明 method/body/charset/headers/bodyJs；相对地址按 `bookSourceUrl` 解析 |
| `exploreUrl` + `ruleExplore` | `exploreUrl` + `ExploreRule` | 支持「发现」页：解析分类目录并按 `exploreRule` 拉取分类书目；书库首页会混排已加载的推荐 |
| `ruleBookInfo` | `BookInfoRule` | |
| `ruleToc` | `TocRule` | 同时接受老字段名 `list/name/url` 与 legado 3.x 的 `chapterList/chapterName/chapterUrl`，老字段优先；`formatJs` 对每个章节对象执行，可改名/改 URL/标记 VIP/丢弃（返回 `false`） |
| `ruleContent` | `ContentRule` | `webJs`、`sourceRegex`（HTML 预处理）、`replaceRegex`（`##模式##替换##`，支持 `$1`）、`nextContentUrl` 均生效 |
| `loginUrl` / `loginUi` / `loginCheckJs` | 同名字段 | 支持 `loginCheckJs` 登录态检查；不含内置登录网页 UI |

`bookSourceType` 目前只区分「文本类」；音频/图片书源可以导入但无法阅读，状态会落在「兼容受限」。

---

## 四、JS 沙箱

### 4.1 运行模型

- 每次求值都会 `Isolate.spawn` 一个**一次性 isolate**，执行完立即销毁。
- 硬超时 **5 秒**（`JsSandbox.defaultTimeout`），超时后 `kill` 并返回「书源脚本执行超时」。
- 指令预算 **40 万步**（`stepBudget`），死循环在超时之前就会被终止。
- 无文件系统、无 socket、无 `eval` 之外的动态加载。`java.ajax` 不具备同步网络能力（见 4.3）。

### 4.2 已实现的 JS 子集

语句：`var/let/const`、`if/else`、`for`、`for-in`、`for-of`、`while`、`do-while`、`switch`、
`try/catch/finally`、`throw`、`return`、`break`、`continue`、函数声明与函数表达式、箭头函数、
块级作用域、对象/数组字面量、展开（对象/数组字面量中）。

表达式：成员访问（`.`/`[]`）、调用、`new`、一元（`! - + ~ typeof void delete`）、
二元（算术/比较/位运算/`in`/`instanceof`）、逻辑（`&& ||`）、三元、赋值（含复合赋值）、
自增自减、模板字符串（含 `${}`）、正则字面量。

内置对象：

- `String`：`length charAt charCodeAt indexOf lastIndexOf includes startsWith endsWith slice substring substr split replace replaceAll trim trimStart trimEnd toUpperCase toLowerCase concat match padStart padEnd repeat`
- `Array`：`length push pop shift unshift join slice indexOf includes map filter forEach reduce sort reverse concat`
- `Math`：`PI E floor ceil round abs sqrt trunc log pow max min random`
- `JSON`：`parse stringify`
- `RegExp`（`test` / `exec` / `g i m s` 标志）、`Date`（`now` 及常用 getter）、
  `parseInt`、`parseFloat`、`isNaN`、`encodeURIComponent`、`decodeURIComponent`、`encodeURI`、`decodeURI`、
  `String`、`Number`、`Boolean`、`Array`、`Object.keys/values/assign`

### 4.3 宿主 polyfill

| API | 状态 | 说明 |
|---|---|---|
| `java.base64Encode(s)` | ✅ | |
| `java.base64Decode(s)` | ✅ | 解码失败返回空串 |
| `java.md5Encode(s)` / `java.md5(s)` | ✅ | 32 位小写十六进制 |
| `java.timeFormat(t, pattern)` | ✅ | 支持 `yyyy MM dd HH mm ss` |
| `java.log(...)` | ✅ | 空操作（沙箱内不落盘） |
| `java.getString(k)` / `java.get(k)` / `java.getInt(k)` | ✅ | 读取跨步骤变量包，缺省返回空串 / `null` / `0` |
| `java.put(k,v)` / `java.putInt(k,v)` | ✅ | 写入变量包，在同一次搜索/目录/正文流程内的多次脚本求值间持久化（isolate 往返同步） |
| `java.ajax(url)` | ❌ | 需要异步宿主，调用即抛出可读错误：*“java.ajax 需要异步宿主，KOMO 沙箱不支持”* |
| `baseUrl` | ✅ | 当前页 URL |
| `result` | ✅ | 上一步结果（字符串或 JSON 对象） |
| `book` / `chapter` / `source` | ✅ | 注入 `url`/`name` 等常用字段，均带 `getVariable`/`putVariable` 且与 `java.*` 共享同一变量包；字段覆盖常用项，不保证与 legado 完全一致 |
| `key` / `page` | ✅ | `searchUrl` 脚本里 `key` 是**原始关键词**；普通 URL 模板里是 `encodeURIComponent` 结果 |
| `searchPage` | ✅ | 与 `page` 同值 |

### 4.4 与 Rhino（legado）的已知差异

| 差异点 | Rhino | KOMO | 影响 |
|---|---|---|---|
| `var` 作用域 | 函数级 | 函数级（块内 `let/const` 为块级） | 基本一致 |
| `this` 指向 | 依调用方式 | 方法调用时绑定宿主对象；箭头函数沿用外层 | 复杂原型代码可能不同 |
| 隐式类型转换 | 完整 ES5 | `+` / `==` 已实现常用路径 | `null + 1` 等边角行为可能不同 |
| 正则实现 | Java RegExp | Dart RegExp（ECMAScript 语义） | 后行断言等 Java 特性不支持 |
| 原型链 / `prototype` | 完整 | **不支持** | 依赖原型扩展的脚本会失败 |
| `class` / `async` / 生成器 / 解构 / 展开参数 / `Proxy` / `Reflect` | 支持 | **不支持** | 会得到「脚本语法错误」 |
| `java.ajax` | 同步阻塞 | 不支持 | 需要二次请求的脚本不可用 |

---

## 五、请求层

- GET / POST（表单），自定义 header、Cookie 透传。
- 超时默认 15s（搜索独立超时）、重试默认 1 次、请求间隔默认 300ms（防限流）。
- 字符集：`Content-Type` 的 `charset` → GBK/BIG5 专用解码 → UTF-8 → 失败时按 GBK 重试。
- 非 2xx、超时、DNS 失败都会抛出 `NetworkException`，同时写入请求记录（调试面板可见）。
- 每次请求记录 URL、状态码、耗时、响应大小，最多保留 60 条。

---

## 六、书源状态

| 状态 | 触发条件 |
|---|---|
| 未校验 | 刚导入 |
| 可用 | 探测搜索返回 ≥1 条结果且耗时 ≤ 8s |
| 兼容受限 | 规则含 XPath、或使用了不支持的 JS API，但其余步骤可用 |
| 失效 | 探测抛错 / 无结果 / HTTP 非 2xx |
| 已禁用 | 用户手动关闭 |

探测在「首次使用该源搜索」时进行，结果写回数据库。

---

## 七、故障排查

1. 打开 **书源管理 → 某个书源 → 调试面板**。
2. 输入关键词点「运行」，面板会依次显示：搜索 URL、命中节点数、第一条结果的字段解析、
   目录前 3 章、正文前 200 字。
3. 任一步失败会显示规则名与 URL，可一键复制。
4. 常见原因：源站改版（选择器失效）、需要 JS 渲染（`java.ajax` 不可用）、
   规则使用 XPath、源站封禁 UA（在书源 header 里补 `User-Agent`）。
