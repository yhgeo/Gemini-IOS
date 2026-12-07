# Gemini-IOS

iPhone 13 / iOS 16.6.1 + 巨魔（TrollStore）环境下的 Gemini 公式渲染修复。

两条路线并存：

| 路线 | 产物 | 状态 |
|---|---|---|
| **A. 注入原生 App**（当前主线） | `GeminiMathFix.dylib` → 注入官方 Gemini IPA | v2.0.0 |
| B. WebView 封装（旧方案） | `GeminiWeb.tipa`（SwiftUI + WKWebView 包 `gemini.google.com`） | v1.8.1，保留可用 |

路线 B 是因为官方 App 停在旧版本、不支持新模型输出的公式。既然有巨魔能直接注入，路线 A 更彻底：不换壳、不丢原生能力，只在渲染链路上打补丁。

---

## 一、诊断结论（从 91MB 解密包实测）

拆 `Gemini_Decrypted.ipa` 得到的事实，不是猜的：

| 项 | 值 |
|---|---|
| Bundle ID | `com.google.gemini` |
| 版本 | 1.2026.1870010 |
| MinimumOSVersion | 16.0（16.6.1 可装可跑） |
| 架构 | 单架构 arm64，`cryptid=0`（已解密） |
| 加载命令 | 136 条，`sizeofcmds=15088`，load commands 结束于 `0x3B10`，`__TEXT,__text` 从 `0x4000` 开始 → **头部 1264 字节零填充** |
| 公式引擎 | **iosMath**（`MTMathUILabel` / `MTMathListBuilder` / `MTMathListDisplay` 全静态链进主二进制） |
| 封装层 | `ROBIOSMathUILabelWrapper`、`ROBChatCellLatexView`、`ROBParagraphParser`、`ROBMathFontLoader` |
| 数学字体 | 运行时从 `https://www.gstatic.com/ios-gsa/fonts/LatinModernMathFont/latinmodern-math.otf` 下载 |
| 相关开关 | `RobinApolloChatView__enable_latex_block_rendering`、`TagoreAssistant__unsupported_latex_markup_replacements` |

**失败链路**：服务端把公式作为 `LatexBlock` 下发 → `ROBChatCellLatexView` 交给 iosMath 解析 → iosMath **不支持** `\xrightarrow`、`\substack`、`\overset`、`\begin{pmatrix}` 的部分组合、`\operatorname`、`\begin{array}{ccc|c}` 的某些列格式 → 解析抛错 → 整块回退成原始 TeX 文本，就是截图里那行被右侧裁掉的 `\vert|A\vert = \begin{vmatrix}\lambda & -1 ...`。

顺带确认：WebView 版遇到的是同一个上游问题（`|` 被写成 `\c`），两条路线根因一致，只是发生在不同层。

---

## 二、方案：iosMath 的 TeX 兼容层

不替换渲染器，只在 **解析咽喉** 上加一层"失败就重写再试"的兜底。

### 2.1 四个挂点

| 挂点 | 作用 |
|---|---|
| `+[MTMathListBuilder buildFromString:]` / `:error:` | iosMath 唯一解析入口。原串失败 → 按四级阶梯重写 → 再解析，成功就返回修复后的结果 |
| `-[MTMathUILabel setLatex:]` | Google 的 `ROBIOSMathUILabelWrapper` 走这里；提前修好，Google 自己的错误回调不会被触发（避免它把源码塞回文本） |
| `+[UIFont fontWithName:size:]` | 名字含 `LatinModern` 且查不到时，回退到 `LatinModernMath-Regular` / `Latin Modern Math` |
| `-[UILabel setAttributedText:]` / `-[UITextView setAttributedText:]` | 兜底抢救：如果 Google 在解析前就放弃（把 TeX 当普通文本），把残留的 `$…$` / `$$…$$` / `\[…\]` / `\begin{…}…\end{…}` 抠出来，用 iosMath 渲染成图片替换 |

### 2.2 四级重写阶梯（`Tweak/Sources/GMFTexRepair.c`）

| 级 | 名称 | 处理内容 |
|---|---|---|
| 0 | normalize | **补回被 markdown 吃掉的块首反斜杠**（`left(`→`\left(`、`begin{cases}`→`\begin{cases}`）；去 `$$` / `$` / `\[` / `\(` 定界符；`\c` → `|`（上游竖线损坏残留）；`\vert`/`\lvert`/`\rvert` → `|`；删 `\displaystyle` `\limits` `\label` `\tag` `\!` `\hline`；`\left\vert` → `\left|` |
| 1 | environment | `pmatrix`/`bmatrix`/`Bmatrix`/`vmatrix`/`Vmatrix` → `\left…\begin{matrix}…\end{matrix}\right…`；`array` 列格式只留 `l/c/r`（`{ccc\|c}` → `{cccc}`，列数不丢）；`aligned`/`split`/`eqnarray` → `array{rl}`；`cases` → `\left\{\begin{array}{ll}`；`gathered` → `matrix` |
| 2 | command | `\xrightarrow[下]{上}` → `\overset{上}{\underset{下}{\longrightarrow}}`；`\substack{a\\b}` → `\begin{matrix}a\\b\end{matrix}`；`\overset`/`\underset`/`\stackrel` 保留待判；`\underbrace{X}_{Y}` → `X_{Y}`；`\operatorname`→`\mathrm`；`\boldsymbol`→`\mathbf`；`\dfrac`/`\tfrac`→`\frac`；`\boxed`/`\textcolor` 降级 |
| 3 | whitelist | 白名单外命令一律去掉反斜杠降级成普通字母；`\overset`→`^{}`、`\underset`→`_{}`；未知环境 → `matrix`。**保证再差也不是源码** |

每一级的结果都会真的丢给 `MTMathListBuilder` 试解析，**谁先成功用谁**，所以阶梯不会误伤本来能渲染的公式（原串能过就直接返回原串，一次重写都不做）。

### 2.3 字体内嵌进 dylib

`latinmodern-math.otf`（733KB，PostScript 名 `LatinModernMath-Regular`）由 `tools/embed_font.py` 在构建时转成 C 数组编进 dylib，`constructor` 里用 `CTFontManagerRegisterGraphicsFont` 注册到进程。

所以**注入只需要一个 `.dylib` 文件**，不用再往 App 里塞 otf。若 `Frameworks/` 下恰好有 otf 也会顺带注册（兜底路径，幂等）。gstatic 在国内基本拿不到，这一步同时解决"字体下载失败导致公式整体发虚/缺字"。

### 2.4 诊断

**不需要手势**：App 启动 3 秒后开始，只要计数器有变化就更新 `Documents/gmf-live.json`（每 10 秒检查一次）。文件在 `文件 App → 我的 iPhone → Gemini → gmf-live.json`。

双指双击任意界面 → 额外导出一份带视图树的 `gmf-diag-<时间戳>.json`，并弹一个原生提示框（路径同时复制到剪贴板）。**不再弹分享面板**——那是最容易在别人的 App 里炸的一步。

v1.1.0 起抗崩：

- 常驻心跳 `gmf-live.json`：不依赖手势，只要 tweak 被加载就一定有文件（没文件 = dylib 没进 App）
- 先落一份 `gmf-diag-lite-<ts>.json`（环境 + hook + 计数器），再做重活写全量，**任何情况下都有文件**
- 类枚举改成固定容量 + clamp（原来 `objc_getClassList` 第二遍返回的是类总数，可能大于分配容量，拿它当上界会越界读垃圾指针 → 闪退，这就是 v1.0.0 双击崩的根因）
- 每段（类转储 / 视图树 / 偏好）单独 `@try`，单段炸不影响整份
- `NSUserDefaults` 只留 String/Number，`NSData`/`NSDate` 会让 `NSJSONSerialization` 抛异常
- 装 `NSSetUncaughtExceptionHandler`，未捕获异常写 `Documents/gmf-crash.log`（name + reason + callStackSymbols）

JSON 包含：

- `hooks`：6 个挂点是否装上 + 5 个目标类是否存在
- `counters`：`builder.fail` / `builder.repaired` / `label.repaired` / `salvage.replaced` / `font.available` / `image.zero` …
- `events`：最近 300 条，每条 `原始 TeX → 修复后 TeX → 生效阶梯`，直接看出是哪一级救回来的
- `classes`：`MTMathListBuilder`、`MTMathUILabel`、`ROBChatCellLatexView`、`ROBParagraphParser`、`ROBMathFontLoader` 等的**全部方法名 + 类型编码**（下一轮要更深的 hook 时不用再猜）
- `mathClassDump`：所有名字含 `Latex`/`Math`/`Markdown`/`Paragraph` 的类（最多 80 个）
- `viewTree`：key window 前 200 个节点的类名与尺寸
- `fontProbe`：三个候选字体名是否可用

---

## 三、构建

### GitHub Actions（默认）

`.github/workflows/build-tweak.yml`：推 `main` 且改到 `Tweak/**` 时自动构建，产物发布到 **Releases**（`GeminiMathFix.dylib` + `latinmodern-math.otf` + `GeminiMathFix.zip`）。

构建脚本 `Tweak/build.sh` 会先在本机跑一遍重写引擎单元测试（`Tweak/Tests/test_repair.c`，9 个用例 × 4 级 + 括号平衡检查），挂了就中止，不会产出坏包。

### 本地（需 Mac）

```bash
bash Tweak/build.sh
# build/GeminiMathFix.dylib
# build/latinmodern-math.otf
```

单独跑重写引擎测试（任何有 gcc/clang 的机器都能跑）：

```bash
cc -O2 -Wall -Wextra -Wno-unknown-pragmas \
   -o build/test_repair Tweak/Tests/test_repair.c Tweak/Sources/GMFTexRepair.c
./build/test_repair
```

---

## 四、注入

### 方式一：一条命令生成可安装 .tipa（推荐）

```bash
python tools/inject_ipa.py "E:/Downlaod/Gemini_Decrypted.ipa" \
    --dylib build/GeminiMathFix.dylib \
    -o GeminiMathFix.tipa
```

做的事：

1. 定位 `Payload/Gemini.app/Gemini`，校验 thin arm64
2. 在 load commands 末尾空隙写 `LC_LOAD_DYLIB @executable_path/Frameworks/GeminiMathFix.dylib`（72 字节，空隙 1264 字节，**不搬动任何数据**，文件大小不变）
3. `Frameworks/` 下放 dylib（字体已在 dylib 内，`--font` 已不需要）
4. 重新打包，保留原 zip 条目权限位（主二进制必须还是 `0755`）
5. 回读校验 `ncmds` / `LC_LOAD_DYLIB` / bundle 内 dylib

纯 Python，Windows / macOS / Linux 都能跑，不需要 `insert_dylib`。重复注入会识别 `already` 并跳过。

### 方式二：TrollFools / 巨魔内注入

只拿 `GeminiMathFix.dylib` 与 `latinmodern-math.otf`，用 TrollFools 注入到已安装的 Gemini，字体需手动放进 `Gemini.app/Frameworks/`。

### 安装

`GeminiMathFix.tipa` 传到手机 → 分享给巨魔商店安装（覆盖旧版，登录态保留）。

> 注入后原代码签名必然失效（改了 Mach-O 头）。巨魔安装时会用自带 `ldid` 重签，不需要本地签名工具。

---

## 五、验证与排查

1. 打开任意含 `\begin{pmatrix}` / `\xrightarrow` 的对话
2. 公式应渲染成排版结果，不再是灰色原始 TeX
3. 双指三击导出诊断，看 `counters`：
   - `builder.fail > 0` 且 `builder.repaired > 0` → 重写生效
   - `builder.fail` 一直涨、`builder.repaired` 为 0 → 四级都没救回来，把 `events` 里最新几条的 `tex` 发我，加规则
   - `font.available = 0` → 字体没注册上，检查 `Frameworks/latinmodern-math.otf` 是否在包里
   - `salvage.replaced = 0` 但界面仍是源码 → Google 走的是既不是 label 也不是 textview 的路径，看 `viewTree` 定位真实类

---

## 六、设计约束（踩过的坑，勿重犯）

1. **不做 DOM / 视图节点重排** —— WebView 版搬公式节点导致 Angular 渲染树崩、整页白屏
2. **不在 `setAttributedText:` 里改结构** —— 只替换文本区间为 attachment，不动 paragraphStyle 与容器
3. **重写必须"原串先试"** —— 原串能解析就原样返回，绝不因为清洗破坏本来正常的公式
4. **阶梯必须真解析验证** —— 字符串层重写不是完整 TeX 解析，唯一可信的判定器是 `MTMathListBuilder`
5. **`\c` 是竖线损坏的残留**，不是 cedilla（cedilla 一定跟 `{`）
6. **`array` 列格式只能删 `|`/`:`，不能只留三个 `lcr`** —— `{ccc|c}` 是 4 列，删成 3 列会错位（WebView 版踩过）
7. **不要全量扫描** —— 文本抢救有长度上限（8000）与反斜杠预判，流式输出时不吃 CPU

---

## 七、目录

```
Gemini-IOS/
├── Tweak/                          # 路线 A：注入插件
│   ├── build.sh                    # 测试 → 编译 → 签名 → 拷字体
│   ├── Resources/
│   │   └── latinmodern-math.otf    # 733KB，构建时内嵌进 dylib
│   ├── Sources/
│   │   ├── GMFTexRepair.h/.c       # 四级重写引擎（纯 C，可桌面测试）
│   │   ├── GMFMathFix.m            # 4 个 hook + 图片抢救 + 字体注册
│   │   ├── GMFDiagnostics.m        # 计数器 / 事件 / 类转储 / 视图树 / 导出
│   │   └── GMFShared.h             # 共享声明
│   └── Tests/
│       ├── test_repair.c           # 9 用例 × 4 级 + 括号平衡
│       └── stubs/                  # 无 SDK 机器上做 clang -fsyntax-only 的桩
├── tools/
│   ├── inject_ipa.py               # Mach-O LC_LOAD_DYLIB 注入 + 重打包
│   ├── embed_font.py               # otf → C 数组，编进 dylib
│   └── patch_ipa.py                # 旧方案：只改 MinimumOSVersion
├── Sources/                        # 路线 B：WebView 封装（保留）
│   ├── App.swift / WebView.swift / Tweaks.swift / KatexFix.swift
├── Resources/katex.min.js          # KaTeX 0.16.10
├── project.yml                     # XcodeGen（路线 B）
├── .github/workflows/
│   ├── build-tweak.yml             # 构建 dylib
│   └── build.yml                   # 构建 WebView .tipa
└── dist/GeminiWeb.tipa             # 路线 B 产物
```

---

## 八、版本记录

### 路线 A（注入插件）

| 版本 | 变更 |
|---|---|
| 2.6.0 | 多重积分探测改成「真渲染 + 像素检查」：只解析成功不算数（iosMath 对未知 Unicode 建空 atom，能解析但是空白），画不出字形就自动退回 `\int\!\!\int`（负细空格） |
| 2.5.0 | 多重积分改用字体原生字形：`\iint`→`∬`(U+222C)、`\iiint`→`∭`(U+222D)、`\oiint`→`∯`、`\oiiint`→`∰`（内嵌 LatinModernMath 的 cmap 里这些字形齐全）；探测失败时退到 `\int\!\!\int`（负细空格收紧），再退到并排 `\int\int` |
| 2.4.0 | 删掉 `objc_getClassList`（在该 App 里必崩，Swift 单例元数据实例化段错误）；新增启动期命令探测：用 iosMath 自己试解析每个命令，3 级阶梯只删实测失败的，并做等价替换（`\iiint`→`\int`、`\qquad`→`\quad`、`\lt`→`<`、`\Longleftrightarrow`→`\Leftrightarrow`）；`aligned`/`split` 按正文 `&` 数量动态生成列格式；`\vert{}` 空组吞掉 |
| 2.3.0 | 诊断改常驻心跳 `gmf-live.json`（无需手势）+ 注入时开启文件 App 共享 + 手势改双指双击 + 不再弹分享面板；salvage 增加 `UILabel/UITextView setText:` 与 `NSTextStorage setAttributedString:` 三条路径，单行标签抢救后自动放开行数 |
| 2.2.0 | 修「块首反斜杠被 markdown 吞掉」导致整块不渲染（`left(` / `begin{cases}`）；salvage 认裸 TeX（`\|` 列格式、无定界符块）；诊断再抗崩：重活挪后台、progress 日志、信号处理器、取消全类方法转储；手势固定双指三击 |
| 2.1.0 | 字体内嵌进 dylib（单文件注入）；修诊断闪退（classlist 越界 + 分段 @try + lite 兜底 + 异常落盘）；手势增加双指双击 |
| 2.0.0 | 首个注入版：iosMath 四级重写阶梯、4 个 hook、字体本地化、文本层抢救、双指三击诊断导出、Windows 端 Mach-O 注入工具 |

### 路线 B（WebView 封装）

| 版本 | 变更 |
|---|---|
| 1.8.1 | 裸 `.katex-error` 节点重渲染；诊断增加 `errorHost/errorParent` |
| 1.8.0 | array 列格式整段重建（只留 lcr），修 `\c` 非法命令；重试 5 次 |
| 1.7.9 | 清洗 array 列格式竖线；失败节点重试；成功才打标记 |
| 1.7.8 | `input-gradient-overlay` 首帧封杀；公式扫描护栏 |
| 1.7.7 | 诊断改文件导出 + 分享面板；开启文件 App 共享 |
| 1.7.6 | 背景渐变压平（`background-image`），底部取点清理 |
| 1.7.5 | 关闭自动安全区内缩，消除底部死区 |
| 1.7.4 | 去底部渐变遮罩；近黑钳制为 `#1B1C1D` |
| 1.7.3 | `viewport-fit=cover`，页面渐变铺到屏底 |
| 1.7.2 | 输入框按实测 DOM 压到 60px；状态栏同色；底边铺满 |
| 1.7.1 | 修 WKWebView 首帧白屏；`.markdown` border-box |
| 1.7.0 | 内置 KaTeX 重绘公式（修根号）；深色启动屏 |
| 1.6.0 | 深灰背景、缓存尝试、左右留白、公式 SVG 三重兜底 |
| 1.5.0 | 按真实 DOM（`.math-block` / `ms-katex`）重构横滑范围；双指诊断 |
| 1.4.0 | 横滑职责移交消息容器；键盘 `ignoresSafeArea`；禁止缩放 |
| 1.3.1 | 修白屏（撤销 DOM 重排）；加载指示器 |
| 1.3.0 | 撤销祖先 `min-height` 改动；根号裁剪修复尝试 |
| 1.2.0 | 公式/代码横滑；输入框压缩 |
| 1.1.1 | 顶部遮挡 + 黑边修复 |
| 1.1.0 | 图标、改名 Gemini Web、iPad UA |
| 1.0.0 | 首个可安装版本 |

---

## 九、已知限制

1. **重写是字符串级，不是完整 TeX 解析器** —— 极端的嵌套宏展开（`\def`/`\newcommand`）不管，但真实模型输出里几乎不出现
2. **路线 A 只对"走 iosMath"的路径有效** —— 如果 Google 把某类公式换成了服务端图片或别的渲染器，得靠 `viewTree` + `mathClassDump` 再定挂点
3. **文本层抢救会改变排版** —— 替换成图片后行高按图片算，长公式会换行；这是有意的（总比源码强）
4. **App 升级要重注入** —— 新版本二进制布局变了，`tools/inject_ipa.py` 会重新找空隙，找不到会明确报错而不是写坏包
