# KOMO

> 纯净、极简、轻量、美观、现代的本地小说阅读器 · Windows + Android

KOMO（中文名「扣墨」，仅用于文档、关于页与安装包描述）是一个开源的本地小说阅读器：
把 TXT / EPUB 放进一个文件夹，添加该目录为书库即可阅读；也可以导入 legado 书源在线阅读。

- **无账号、无云同步、无广告、无推荐位**——所有数据都在本机。
- **一本正经的排版**：分页在独立 isolate 中计算，字号/边距变化后按字符偏移保持阅读位置。
- **单一默认外观**：只有亮/暗色调可选，阅读正文永远是纯色纸张。
- **legado 书源兼容**：CSS / JSONPath / 正则 / JS / XPath 五引擎 + 沙箱 + 调试面板。

---

## 一、快速开始

```bash
# 环境：Flutter 3.24+ / Dart 3.5+
flutter pub get

# Windows（需要 Visual Studio 2022 +「使用 C++ 的桌面开发」）
flutter run -d windows

# Android（需要 Android SDK + JDK 17）
flutter run -d <device-id>

# 产物
flutter build windows --release
flutter build apk --release
```

首次启动会自动创建一个空的「本地书库」。进入 **书库 → 右上角 + → 本地目录**，选择一个存放
`.txt` / `.epub` 的文件夹，然后点 **同步** 扫描入库。

12 个 TXT 验收样例可以随时重新生成并自测：

```bash
dart run tool/verify_samples.dart
```

---

## 二、目录结构

```
lib/
├── main.dart                 启动：打开数据库 → 读取设置 → 运行应用
├── app/                      入口、路由表、导航壳、桌面窗口
│   ├── app.dart              MaterialApp、亮暗主题解析、窗口状态恢复
│   ├── router.dart           go_router 路由表与深链接
│   └── shell.dart            底部 NavigationBar / 左侧 NavigationRail
├── core/
│   ├── theme/                设计令牌、默认主题、色彩语义
│   ├── storage/              SQLite 初始化、版本化迁移、全部 Repository
│   ├── rule_engine/          规则语法解析、CSS / JSONPath / 正则 / JS 调度
│   ├── js_runtime/           ES5 子集解释器 + isolate 沙箱
│   ├── txt_parser/           编码探测、章节识别、流式扫描、解析 isolate
│   ├── epub_parser/          EPUB 2/3 解析（OPF / spine / NCX / nav）
│   ├── pagination/           分页引擎（isolate + LRU 缓存）
│   ├── parsers/              BookParser 统一抽象
│   └── utils/                日志、错误类型、防抖、格式化、ID
├── features/
│   ├── bookshelf/            书架：筛选、排序、多选、批量操作
│   ├── library/              书库：容器管理、扫描导入、元数据、重新解析
│   ├── reader/               阅读器：双模式、进度、菜单、设置面板
│   ├── source/               legado 书源：映射、请求、四引擎、导入、调试
│   ├── settings/             设置中心四分区、备份恢复
│   └── profile/              个人页与阅读统计
└── shared/                   通用模型与 Widget（封面、面板面、空状态…）
```

每个 feature 内部按 `data / domain / presentation` 分层；跨 feature 只允许引用对方的
`domain`（或 `shared/models`），不允许直接引用对方的 `data`。

---

## 三、架构与数据流

```
Widget ──watch──► Notifier / AsyncNotifier ──► Repository ──► SQLite / 文件系统
   ▲                     │
   └──── state ◄─────────┘
```

- **状态**：Riverpod。Widget 只读 Provider、只调 Notifier 方法；业务状态不放在 State 里。
- **持久化**：SQLite（`sqflite`，Windows 上由 `sqflite_common_ffi` 提供同一套 API），
  设置项走 `shared_preferences`。两者边界清晰：设置不落库，业务数据不进 KV。
- **重活全部出主线程**：TXT 解析（`TxtParseIsolate`）、分页（`Isolate.run`）、JS（独立 isolate）
  都在主 isolate 之外运行，主线程只收进度与结果。
- **规则求值**：`RuleEvaluator` 负责 `&&` / `||` / `{{var}}` / `##替换##` / `@属性` 语法，
  再按前缀或启发式分派到具体引擎；遇到 XPath 会抛出可读错误而不是返回空。

### 关键设计决策

| 决策 | 理由 |
|---|---|
| **sqflite**（而非 Isar） | 桌面端可用 `sqflite_common_ffi` 复用同一套 SQL 与 Repository；迁移可手写、可测试；无需代码生成，构建链更短。 |
| **EPUB 导入时规范化为纯文本** | spine 内的 XHTML 在导入时转成一份 UTF-8 文本缓存，章节只记录字节区间。阅读器因此只需一套「按偏移读取」逻辑，TXT 与 EPUB 完全同构。 |
| **自研 JS 解释器而非原生 QuickJS 绑定** | 免去 Windows/Android 双端原生库与工具链，沙箱由构造决定（无文件、无网络、无动态代码），并用指令预算兜住死循环。代价是不支持 class/async 等语法，见 `SOURCE_COMPAT.md`。 |
| **分页走「度量 + isolate 断行」** | 文本排版无法在后台 isolate 使用 `TextPainter`；因此在 UI isolate 只测量一次字宽，断行与翻页在 isolate 中按度量计算，返回页边界。缓存键包含全部排版参数。 |
| **正文层零装饰** | 阅读页背景只取 `PaperTone.background`；外壳面板也一律纯色不透明，不使用模糊或渐变。 |

---

## 四、模块职责

| 模块 | 职责 | 明确不做 |
|---|---|---|
| `features/bookshelf` | 展示书架、继续阅读、排序筛选、多选批量操作 | 不扫描目录、不发书源请求 |
| `features/library` | 书库容器 CRUD、目录扫描、增量合并、文件丢失标记、元数据编辑、重新解析 | 不展示阅读进度详情 |
| `features/reader` | 章节加载、分页、进度保存与恢复、阅读菜单、阅读设置 | 不管理书库、不改书目元数据 |
| `features/source` | 书源模型映射、请求层、规则求值、导入/导出、状态与调试 | 不直接操作书架 |
| `features/settings` | 四分区设置、防抖持久化、备份恢复、日志 | 不写业务数据 |
| `features/profile` | 阅读统计、设置与书源入口 | 无账号/会员/积分 |
| `core/storage` | 数据库、迁移、Repository | 不含 UI |
| `core/rule_engine` | 规则语法与四种引擎 | 不含任何 legado 原始 JSON 结构 |
| `core/txt_parser` | 编码、章节、分卷、流式扫描、无章节回退 | 不做 UI 提示 |
| `core/pagination` | 断行与分页缓存 | 不读文件 |

### 主题系统

- 代码中**不存在** `Color(0x…)` 字面量（`core/theme/tokens.dart` 除外）。
- 间距/圆角/字阶/动效时长全部来自 `Space` / `Radii` / `Shapes` / `TypeScale` / `Motion`。
- 外观固定为**单一默认样式**：无磨砂玻璃、无 MD3、无液态玻璃、无形态切换，也没有低性能模式。
- `ToneMode`（亮 / 暗 / 跟随系统 / 自动）只决定亮暗来源，由 `buildKomoTheme()` 统一装配。
- 阅读纸张色（8 种预设）只影响正文，不影响外壳。

**默认样式的固定尺度**：

| 项目 | 值 |
|---|---|
| 卡片 / 弹层 / 控件 / 输入框 / 菜单圆角 | 10 / 20 / 10 / 12 / 6 |
| 面板填充 | 与页面同色，完全不透明 |
| 边框 | 8% 发丝边，无投影 |
| 导航指示器 | `primary` 12%（暗色 20%） |
| 点击效果 | `InkRipple` |

- 外壳一律是平整纯色；没有背景模糊、饱和度滤镜、镜面高光、色散、环境色晕染或指针跟随光。
- 「跟随品牌色」关闭后，配色退回基于种子派生的 M3 色阶（选中态、进度、指示器、封面随之改变）；
  实心按钮**不参与**该开关：亮色用深品牌墨色，暗色用 seeded primary 与配套前景，对比度始终 ≥ 4.5:1。


---

## 五、已实现的功能

**首次使用与导入**
- 零配置导入：任意位置选 TXT / EPUB（可多选）→ 没有本地书库时自动创建「我的书库」，落库即可读
- 四个入口：书架空态、书架菜单、书库页、书库详情；导入过程有独立进度弹窗与取消
- 结果即时反馈：新增 / 跳过（已存在）/ 失败（可展开详情）三类分别计数，导完可直接「打开」

**书库**
- 多书库（本地 / 书源）、重命名、删除（可选保留书籍）、设为默认、调整扫描深度与扩展名
- 云端书库：从书源加入的书籍统一归入固定的「云端书库」，不混入本地书库
- 书源推荐混排：书库首页把已加载的书源推荐与馆藏随机混排展示（同一份数据下顺序稳定，点开可进入书源详情）
- 异步可取消扫描，逐文件进度，增量合并，文件丢失标记与手动重新定位
- 元数据编辑（书名/作者/简介/标签/系列/状态/置顶/封面），`metadataDirty` 保护用户编辑

**TXT 解析**
- BOM / 严格 UTF-8 / GB18030 / BIG5 四级探测，识别失败会明确提示并可手动切换
- 章节识别覆盖中英格式、分卷、特殊章节名、目录页剔除、密度异常回退严格模式
- 无章节自动按字数切分；空章节标记；超长章节提示
- 自定义正则 + 实时预览 + 重新解析 + 阅读位置映射（标题匹配优先，失败按比例）
- 章节重命名 / 合并 / 删除

**EPUB**
- OPF 元数据、spine 顺序、NCX / nav 目录、封面提取、XHTML 转文本、加密 EPUB 明确报错

**阅读器**
- 上下滚动 / 左右翻页；无 / 平移 / 覆盖 / 仿真四种翻页动画
- 分页 isolate + 缓存；字号、行距、边距变化后保持字符偏移
- 进度落盘（节流 + 切后台 + 退出）、空章跳过、章末自动续章
- 阅读菜单（目录抽屉、进度条跳章、亮度、纸张、排版）、9.6 全表设置项
- 目录抽屉：打开即定位当前章、滚动到当前章、搜索高亮命中、正倒序切换、章号可关
- 进度条拖动实时显示「第 N 章 · 章节名」；退出确认可开；睡眠定时、自动滚动、护眼、亮度
- 键盘（桌面）：`←/→/空格/PageUp/PageDown` 翻页，`[`/`]` 上下章，`T` 或 `Ctrl+F` 目录，
  `Ctrl` `+/-` 调字号，`F` 全屏，`Esc` 收起菜单，`↑/↓` 音量键（可关）

**书架**
- 网格 / 列表、封面色块与进度发丝线、置顶、多选批量（加入书库 / 标记已读 / 删除）
- 按书库筛选、书名/作者/简介搜索、五种排序键 + 升/降序（`app.shelf.sort.desc` 持久化）

**书源**
- 单文件 / 剪贴板 / URL / repository.json 四种导入，去重、校验、无效标记、批量启用禁用删除、导出
- 发现页：按书源 `exploreUrl` 分类拉取推荐书目，并写入内存缓存供书库首页复用
- CSS / JSONPath / 正则 / JS / XPath 五引擎；`@css:` 等前缀与启发式判定
- JS 宿主：`java.getString/put/get/getInt/putInt`、`source.getVariable/putVariable`
  跨步骤变量持久化；`book`/`chapter`/`source` 对象注入
- legado 规则字段：`ruleToc.formatJs`（章节改名/过滤/VIP 标记）、
  `ruleContent.sourceRegex`/`replaceRegex`（`$1` 反向引用）、`webJs`、`nextContentUrl`
- 登录态：`cookie` 字段原样透传为 `Cookie` 请求头；`loginCheckJs` 校验登录态
- 请求层：header、cookie、超时、重试、间隔、字符集、请求日志
- 调试面板：搜索 → 字段解析 → 目录前 3 章 → 正文抽样，逐步可见可复制
- 换源：按书名在已启用书源中重新搜索并重建目录
- 手动缓存：阅读器菜单对云端书籍提供缓存入口，可按本章 / 后50章 / 后200章 / 整本 / 自定义章节数量离线缓存，跳过已缓存与空章，支持进度显示与取消
- 封面：搜索结果卡片直接显示书源封面缩略图（仅对可见条目下载、并发 3、失败记忆不重试）；
  加入书架时下载书源封面并缓存到本地；详情页封面规则失效时自动从
  `og:image` / 封面图兜底；已有的书在打开书架时后台回填；编辑页可手动重取。
  缓存按图片 URL 哈希去重，只接受 PNG/JPEG/GIF/WEBP/BMP 真实图片（防盗链返回的
  HTML 会被丢弃），单张上限 4MB，写入采用临时文件 + 重命名避免半截文件。

**设置**
- 四分区（阅读 / 资源 / 软件 / 主题），`reader.*` / `resource.*` / `app.*` / `theme.*` / `library.*` 前缀
- 阅读排版页顶部有**实时预览卡**：字号 / 行距 / 字距 / 段距 / 缩进 / 对齐 / 字重 / 纸张即时可见
- 高频项内存态 + 350ms 防抖落盘；分区恢复默认与全部恢复
- 当前版本做不到的开关会置灰并写明原因，而不是给一个按下去没反应的假开关
- 备份导出/导入（JSON，含版本头，导入校验兼容性）

---

## 六、已知限制

1. **JS 引擎是 ES5 子集**：不支持 class / async / 生成器 / 解构 / 展开 / Proxy。
   `java.ajax` 需要异步宿主，沙箱内直接抛可读错误（见 `SOURCE_COMPAT.md`）。
2. **XPath 为常用子集**：轴、节点测试、谓词与字符串函数已实现；极冷门的 XPath 2.0+ 构型可能不被覆盖，但会抛可读错误而非空白页。
3. **EPUB 图片**：目前以 `［图片］` 占位；阅读页不渲染内嵌图片。
4. **滚动模式按章加载**：到达章末自动切到下一章（保持进度精确），不是跨章连续画布。
5. **仿真翻页为基础版**：使用淡入 + 位移动画，未做真正的纸张卷曲。
6. **备份不含书籍文件本体**：只含书库、书目、书源、进度与设置；恢复后需重新扫描本地目录。
7. **Android 构建未在本机验证**：本仓库在 Windows 上完成构建验证；Android 侧使用同一套 Dart
   代码与标准 `sqflite`，需在具备 Android SDK 的环境中执行 `flutter build apk`。
8. **屏幕常亮 / 行内图片两个开关为置灰状态**：前者需要原生唤醒锁、后者需要图片提取管线，
   当前构建未实现，因此禁用并标注原因（不做「点了没反应」的假开关）。
9. **未接动态取色**：没有引入 `dynamic_color`，Android 12+ 的壁纸取色不生效，
   配色始终以品牌深蓝为种子（可用「跟随品牌色」开关切换为派生色阶）。

---

## 七、后续扩展方向

1. **格式扩展**：MOBI/AZW3、漫画（CBZ）、PDF——只需新增一个 `BookParser` 实现并注册到
   `LibraryService.parserFor`，阅读器无需改动。
2. **仿真翻页**：把 `_pageBody` 的 transition 换成基于 `CustomPainter` 的卷曲着色器。
3. **图片渲染**：`reader.images.inline` 开关已经存在（当前置灰），接上 `Image` 组件与图片缓存即可。
4. **云同步**：`BackupService` 的 JSON 已经是完整快照，可直接作为同步载荷；冲突合并需要给
   每个实体加 `updatedAt` 向量。
5. **阅读统计增强**：`reading_sessions` 表已按天聚合，可扩展为热力图与书籍维度排行。
6. **多语言**：`MaterialApp` 已接 `supportedLocales`，文案集中在各页面，抽出 ARB 即可。
7. **朗读（TTS）**：阅读器已按页/章暴露文本切片，接系统 TTS 即可，无需改分页。

---

## 八、文档

| 文件 | 内容 |
|---|---|
| `README.md` | 架构、模块职责、运行方式、扩展方向（本文件） |
| `DEPENDENCIES.md` | 依赖清单、版本、用途、许可证与替换理由 |
| `SOURCE_COMPAT.md` | legado 兼容性声明：支持/不支持的语法、JS polyfill、已知差异 |
| `samples/` | 由 `tool/verify_samples.dart` 生成的 12 个测试文件 |

## 九、许可

MIT License。书源内容由第三方站点提供，KOMO 不存储、不分发任何书籍内容；请仅阅读你有权阅读的作品。
