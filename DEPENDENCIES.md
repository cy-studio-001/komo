# 依赖清单

> 版本为 `pubspec.lock` 中锁定的实际解析结果（Flutter 3.24.5 / Dart 3.5.4）。
> 凡未在规格书「技术栈锁定项」中列出的包，都在表格后附「替换/引入理由」。

## 一、直接依赖

| 包 | 版本 | 用途 | 许可证 | 说明 |
|---|---|---|---|---|
| `flutter` / `flutter_localizations` | SDK | 框架与中文本地化 | BSD-3-Clause | 锁定项 |
| `flutter_riverpod` | 2.6.1 | 状态管理（Notifier / AsyncNotifier） | MIT | 锁定项 |
| `go_router` | 14.8.1 | 路由、深链接、StatefulShell 分支 | BSD-3-Clause | 锁定项 |
| `shared_preferences` | 2.5.3 | 设置项 KV 存储 | BSD-3-Clause | 锁定项 |
| `sqflite` | 2.4.1 | Android/macOS 上的 SQLite 实现 | BSD-2-Clause | 锁定项（二选一，选型理由见 README） |
| `sqflite_common_ffi` | 2.3.4+4 | Windows/Linux 上以 FFI 提供同一套 sqflite API | BSD-2-Clause | `sqflite` 的桌面端实现，**不是**替换方案 |
| `path` | 1.9.0 | 跨平台路径处理 | BSD-3-Clause | 锁定项 |
| `path_provider` | 2.1.5 | 应用数据目录 | BSD-3-Clause | 锁定项 |
| `file_picker` | 8.3.7 | 目录/文件选择、保存对话框 | MIT | 锁定项 |
| `html` | 0.15.6 | HTML DOM 解析（CSS 引擎、EPUB、正文清洗） | BSD-3-Clause | 锁定项 |
| `csslib` | 1.0.2 | CSS 选择器语法支持 | BSD-3-Clause | 锁定项 |
| `enough_convert` | 1.6.0 | GBK / GB18030 / BIG5 编解码 | **MPL-2.0** | 引入理由见下 |
| `archive` | 3.6.1 | EPUB 的 ZIP 容器读取 | MIT | 引入理由见下 |
| `xml` | 6.5.0 | OPF / NCX / container.xml 解析 | MIT | 引入理由见下 |
| `window_manager` | 0.4.3 | 最小窗口尺寸、窗口位置恢复、关闭拦截 | MIT | 引入理由见下 |
| `crypto` | 3.0.7 | SHA-1 文件指纹、JS 沙箱 `java.md5` | BSD-3-Clause | 引入理由见下 |
| `http` | 1.6.0 | 书源请求层 | BSD-3-Clause | 引入理由见下 |

## 二、间接依赖（由上述包引入，不直接调用）

`async`、`boolean_selector`、`characters`、`clock`、`collection`、`cross_file`、
`fake_async`、`ffi`、`file`、`flutter_plugin_android_lifecycle`、`flutter_web_plugins`、
`http_parser`、`intl`（`flutter_localizations` 引入）、`json_annotation`、`leak_tracker*`、
`logging`、`matcher`、`material_color_utilities`、`meta`、`petitparser`、`platform`、
`plugin_platform_interface`、`riverpod`、`screen_retriever*`（`window_manager` 引入）、
`sky_engine`、`source_span`、`sqflite_common`、`sqflite_android`、`sqflite_darwin`、
`sqflite_platform_interface`、`sqlite3`（FFI 后端）、`stack_trace`、`state_notifier`、
`stream_channel`、`string_scanner`、`synchronized`、`term_glyph`、`test_api`、`typed_data`、
`vector_math`、`vm_service`、`web`、`win32`、`xdg_directories`。

## 三、引入理由与替换说明

### `enough_convert`（MPL-2.0）

- **为什么需要**：Dart 标准库只提供 UTF-8/UTF-16/ASCII。中文 TXT 大量使用 GBK/GB18030，
  规格书第 6.1 条要求 GB18030 与 BIG5 校验，必须有一个纯 Dart 解码器。
- **为什么选它**：纯 Dart、无原生依赖，Windows 与 Android 行为一致；提供 GBK 与 BIG5 两张码表。
- **许可证注意**：MPL-2.0 是**文件级** copyleft，不传染本项目的 MIT 代码；我们只以依赖形式
  链接使用，未修改其源码。若需要 100% 宽松许可，可替换为 `fast_gbk`（Apache-2.0，仅 GBK），
  代价是失去 BIG5 支持。
- **已知差异**：其 `GbkCodec` 覆盖 GBK 字符集（GB18030 的子集），对四字节 GB18030 扩展区
  字符会落在替换字符上。对常见中文小说文本无影响。

### `archive`

- **为什么需要**：EPUB 是 ZIP 容器，规格书第 7 章要求读取 OPF / spine / 封面。
- **为什么选它**：pub 上最成熟、纯 Dart、可随机读取条目内容。
- **替换**：若后续需要流式读取超大 EPUB，可换成 `archive_io` 或自行用 `dart:io` +
  `ZLibDecoder` 实现，接口处只需改 `EpubParser`。

### `xml`

- **为什么需要**：OPF / NCX / container.xml 是严格 XML，正则解析不可靠。
- **替换**：`xml2json` 等均可，但 `xml` 更轻、无代码生成。

### `window_manager`

- **为什么需要**：规格书第 4.4 条要求最小窗口 720×520、恢复上次尺寸与位置、关闭前保存状态。
- **为什么选它**：桌面端事实标准，提供 `setPreventClose` 与 `getBounds/setBounds`。
- **影响面**：仅 Windows/Linux/macOS 生效；Android 上不初始化（`Platform.isWindows` 守卫）。

### `crypto`

- **为什么需要**：文件指纹（size + head + tail 的 SHA-1）用于「重新定位」与重复检测；
  同时为 JS 沙箱提供 `java.md5`。
- **替换**：可用 `dart:convert` + 自写 MD5，但没必要。

### `http`

- **为什么需要**：书源请求需要 header、超时、重定向、gzip、非 200 状态处理。
- **为什么不用 `dart:io HttpClient`**：`http` 的 API 更简洁，且自动处理 gzip 与重定向；
  将来若迁移到 Web 端也无需改请求层。
- **替换**：`dio` 亦可，但依赖更重。

## 四、刻意未引入的包

| 能力 | 决定 | 原因 |
|---|---|---|
| QuickJS / `flutter_js` | 不引入 | 需要 Windows 与 Android 各自的原生产物与构建链；改为自研 ES5 解释器（`core/js_runtime`），沙箱更可控 |
| 玻璃/主题特效包（如 `liquid_glass` 类） | 不引入 | 产品已收敛为单一默认外观，不再需要模糊/折射类特效，也不需要额外的原生依赖 |
| 字体包 | 不引入 | 规格书明确禁止内置大体积字体；改用系统 CJK 字体栈（`KomoFonts`） |
| `flutter_screenutil` 等适配包 | 不引入 | 只用 `LayoutBuilder` + 600dp 断点 + 令牌间距，避免引入第二套度量体系 |
| `freezed` / `build_runner` | 不引入 | 状态与模型手写 `copyWith`，减少生成步骤与构建时间 |
| `intl`（直接依赖） | 不引入 | 仅由 `flutter_localizations` 间接引入；日期格式化由 `core/utils/formatters.dart` 完成 |
