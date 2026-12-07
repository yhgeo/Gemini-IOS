# Gemini-IOS

iPhone 13 / iOS 16.6.1 + 巨魔（TrollStore）环境下，让官方 Gemini App 正确渲染大模型输出的复杂公式。

| 路线 | 产物 | 状态 |
|---|---|---|
| **A. 注入原生 App**（主线） | `GeminiMathFix.dylib` → 注入 `com.google.gemini` | **v2.6.0（dylib v1.9.0 / build 10）**，实测通过 |
| B. WebView 封装（旧方案） | `GeminiWeb.tipa`（SwiftUI + WKWebView 包 `gemini.google.com`） | v1.8.1，留档可用 |

最终交付只需 **一个 dylib**。字体已编进 dylib，不需要再往 App 里塞 otf；文件 App 共享只需第一次注入时改一次 Info.plist，之后只换 dylib。

---

## 一、实测诊断结论

从 91 MB 解密包 `Gemini_Decrypted.ipa` 拆出来的事实：

| 项 | 值 |
|---|---|
| Bundle ID / 版本 | `com.google.gemini` / 1.2026.1870010 |
| MinimumOSVersion | 16.0（16.6.1 可装可跑） |
| 架构 | 单架构 arm64，`cryptid=0`（已解密） |
| Mach-O 头 | 136 条 load command，`sizeofcmds=15088`，结束于 `0x3B10`；`__TEXT,__text` 从 `0x4000` 开始 → **1264 字节零填充**，可直接插 `LC_LOAD_DYLIB`，不搬数据、文件大小不变 |
| 公式引擎 | **iosMath**（`MTMathUILabel` / `MTMathListBuilder` / `MTMathListDisplay` 静态链进主二进制） |
| 封装层 | `ROBIOSMathUILabelWrapper`、`ROBChatCellLatexView`、`ROBParagraphParser`、`ROBMathFontLoader` |
| 字体 | 原版从 `gstatic.com/.../latinmodern-math.otf` 下载，国内基本失败 |
| 相关开关 | `RobinApolloChatView__enable_latex_block_rendering`、`TagoreAssistant__unsupported_latex_markup_replacements` |

**失败链路**：服务端下发 `LatexBlock` → `ROBChatCellLatexView` 交 iosMath 解析 → iosMath 不支持 `\xrightarrow`、`\substack`、`\overset`、`\dfrac`、`\begin{cases}`、`\begin{aligned}`、`\iiint` 等 → 抛错 → 整块回退成灰色原始 TeX。

**第二层损坏**：Markdown 解析器会吞掉块首反斜杠（`\left(`→`left(`、`\begin{cases}`→`begin{cases}`），并把 `|` 转义成 `\|`。这类块根本没进 LaTeX 流程，得靠文本层抢救。

**实测能力探测结果**（`gmf-live.json` 的 `probe` 事件）：

```
unsupportedCmds : iiint iint lt gt implies nexists varnothing lvert rvert lVert rVert surd oiint oiiint
unsupportedFeats: array cases aligned gathered dfrac tfrac operatorname overset underset substack xrightarrow boxed
```

矩阵家族（`matrix`/`pmatrix`/`bmatrix`）、`\quad`、`\Longleftrightarrow`、`\text` 等原生支持。

---

## 二、方案：iosMath 的 TeX 兼容层

不替换渲染器，在**解析咽喉**加"失败就重写再试"的兜底。

### 2.1 九个挂点

| 挂点 | 作用 |
|---|---|
| `+[MTMathListBuilder buildFromString:]` / `:error:` | iosMath 唯一解析入口。原串失败 → 按阶梯重写 → 再解析，成功即返回 |
| `-[MTMathUILabel setLatex:]` | `ROBIOSMathUILabelWrapper` 走这里；提前修好，Google 的错误回调不触发 |
| `+[UIFont fontWithName:size:]` | `LatinModern` 查不到时回退 `LatinModernMath-Regular` / `Latin Modern Math` |
| `-[UILabel setAttributedText:]` / `-[UITextView setAttributedText:]` | 文本层抢救：残留 TeX → 抠出 → iosMath 渲染成 attachment 图片 |
| `-[UILabel setText:]` / `-[UITextView setText:]` | 同上，纯文本入口（未识别成公式块的原始 TeX 走这里） |
| `-[NSTextStorage setAttributedString:]` | TextKit 路径兜底（`ASTextKitComponentsTextView` 这类） |

重入保护 `gSalvageActive` 覆盖整个 hook（含调用原实现），防止 UIKit 内部回调造成二次抢救 / 栈溢出。

### 2.2 运行期能力探测（关键设计）

不靠手写白名单猜 iosMath 支持什么，**让 iosMath 自己回答**：

1. **零参数命令**：对 110 个命令逐个试解析 `a\cmd b`，失败即登记为不支持
2. **环境/带参命令**：对 22 个特征用最小样例试解析（`\begin{array}{c}1\end{array}`、`\dfrac{1}{2}`、`\overset{1}{2}`…）
3. **Unicode 字形**：解析成功不算数——iosMath 对未知 Unicode 会建空 atom，能解析但渲染空白。改用**真渲染 + `CGBitmapContext` 读 alpha 检查非透明像素**

探测结果交给重写器，stage 1 就按能力降级，stage 3 只删实测不支持的命令。

### 2.3 重写阶梯（`Tweak/Sources/GMFTexRepair.c`）

| 级 | 名称 | 处理 |
|---|---|---|
| 0 | normalize | 补回被吞的块首反斜杠（`left(`→`\left(`）；去定界符；`\c`→`\|`；`\vert{}`→`\|`；删 `\label`/`\tag`/`\displaystyle`；`\!` 按探测结果保留 |
| 1 | environment + commands | 按特征表降级：`cases`→`\left\{\begin{matrix}`、`aligned`→按 `&` 数列生成 `array` 或直接 `matrix`、`array`→`matrix`、`\dfrac`→`\frac`、`\xrightarrow`→`\longrightarrow^{…}`、`\iiint`→`\int\!\!\int\!\!\int`；不支持的命令做等价替换（`\lt`→`<`、`\Longleftrightarrow`→`\Leftrightarrow`…） |
| 2 | rewrite | `\substack`→`matrix`、`\underbrace{X}_{Y}`→`X_Y`、`\operatorname`→`\mathrm`、`\boldsymbol`→`\mathbf` |
| 3 | whitelist | 白名单外命令去掉反斜杠降级成普通字母；未知环境→`matrix`。**保证再差也不是源码** |

每级结果都真的丢给 `MTMathListBuilder` 验证，**谁先成功用谁**；原串能解析就原样返回，一次重写都不做。

**多重积分的最终结论**：字体 cmap 里 `∬`(U+222C)/`∭`(U+222D)/`∯`/`∰` 字形齐全，但 iosMath 渲染这些 Unicode 会空白（解析过、像素空）。渲染探针自动否掉 Unicode，退回 `\int\!\!\int\!\!\int`（负细空格收紧，实测显示正常）。

### 2.4 字体内嵌

`latinmodern-math.otf`（733 KB，PostScript 名 `LatinModernMath-Regular`）由 `tools/embed_font.py` 在构建时转成 C 数组编进 dylib，`constructor` 里 `CTFontManagerRegisterGraphicsFont` 注册到进程。注入只需一个 dylib。

### 2.5 诊断

**常驻心跳**：启动 6 秒后、每 10 秒（计数器有变化才写）更新 `Documents/gmf-live.json`。不依赖手势——没这个文件 = dylib 没进 App。

**双指双击** → 额外导出带视图树的 `gmf-diag-<时间戳>.json` + 原生提示框（路径复制到剪贴板，不弹分享面板）。

抗崩措施（前几版都在这里翻过车）：

- 重活全在后台队列，主线程只抓 UIKit 快照；UIKit 绝不在后台碰
- 每步写 `gmf-diag-progress.log`（时间戳 + 立即 flush），崩了能定位到步骤
- 装 `NSSetUncaughtExceptionHandler`（`gmf-crash-exception.log`）+ 6 种信号处理器（`gmf-crash-signal.log` + backtrace）
- **彻底不用 `objc_getClassList`** —— 在该 App 里遍历到 Swift 单例类会触发 `swift_getSingletonMetadata` 段错误，必崩。改为 20 个固定候选 + `NSClassFromString`
- 每段单独 `@try`；偏好只留 String/Number；视图树限深度 5 / 80 节点
- 崩溃自检：`gmf-boot.pending` 残留即判上次崩溃 → 写 `<build>:2` 安全锁 → 跳过全部 salvage，只保留低风险挂点；换版本自动作废，连续 2 次正常启动解除

文件内容：`hooks`（9 挂点 + 目标类）、`counters`、`events`（最近 80 条，含 `原始 TeX → 修复后 TeX → 阶梯` 和 `ERR: iosMath 报错原文`）、`classes`、`mathClassNames`、`viewTree`、`fontProbe`、`prefs`。

注入时自动给主 App Info.plist 打开 `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`，Documents 出现在 **文件 → 我的 iPhone → Gemini**。代码还会尽力镜像到 `/var/mobile/Documents` 与 iCloud Drive。

---

## 三、构建

```bash
bash Tweak/build.sh
# 1/5 单元测试 → 2/5 内嵌字体 → 3/5 编译 dylib → 4/5 ad-hoc 签名 → 5/5 产物
# build/GeminiMathFix.dylib
```

CI：`.github/workflows/build-tweak.yml`，推 `main` 且改到 `Tweak/**` / `tools/**` 时构建，发布 `GeminiMathFix.dylib` + `GeminiMathFix.zip` 到 Release。runner 用 `macos-15-intel`（arm64 池 `macos-15` 经常 15 分钟抢不到 runner）。

无 SDK 机器上跑重写引擎测试：

```bash
cc -O2 -Wall -Wextra -Wno-unknown-pragmas \
   -o build/test_repair Tweak/Tests/test_repair.c Tweak/Sources/GMFTexRepair.c
./build/test_repair
# 12 用例 × 4 级 + 括号平衡
```

无 SDK 机器上做 ObjC 语法检查：

```bash
clang -fsyntax-only -target arm64-apple-ios16.0 -x objectivec -fobjc-arc -fblocks \
  -I Tweak/Tests/stubs -I Tweak/Sources Tweak/Sources/GMFMathFix.m
```

---

## 四、注入

### 方式一：一条命令生成可安装 .tipa

```bash
python tools/inject_ipa.py "E:/Downlaod/Gemini_Decrypted.ipa" \
    --dylib dist/tweak/GeminiMathFix.dylib \
    -o GeminiMathFix.tipa
```

做的事：定位 `Payload/Gemini.app` → 校验 thin arm64 → 在 load commands 空隙写 `LC_LOAD_DYLIB`（72 字节 / 1264 字节空隙，不搬数据）→ 放 dylib 到 `Frameworks/` → 打开 Info.plist 文件共享 → 重打包保留权限位 → 回读校验。纯 Python，无需 `insert_dylib`；重复注入识别 `already`。

> 注入后原代码签名失效，巨魔安装时用自带 `ldid` 重签，无需本地签名。

### 方式二：TrollFools（日常更新用这个）

只注入 `GeminiMathFix.dylib` 一个文件即可——字体已在 dylib 内，File App 共享在第一次整包注入时已打开，之后不用再动 Info.plist。

---

## 五、验证与排查

1. 打开含 `\begin{pmatrix}` / `\iiint` 的对话 → 应正常排版，不再是灰色原始 TeX
2. 装完等 10 秒 → **文件 → 我的 iPhone → Gemini → `gmf-live.json`**
3. 看字段：

| 现象 | 判断 |
|---|---|
| `hooks.safeMode = true` | 上次崩过进了安全模式，salvage 被跳过；连续 2 次正常启动自动解除，或手动删 `gmf-safe.lock` |
| `probe` 两条事件 | 列出实测不支持的命令/特征；`unsupportedFeats` 含 `unicode-*` = Unicode 字形被渲染探针否掉，走负细空格降级 |
| `builder.fail` 涨、`builder.repaired` 不涨 | 按 `events` 里 `ERR:` 原文加规则 |
| `font.available = 0` | 字体没注册上 |
| 仍是源码、`salvage.*` 为 0 | 看 `viewTree` 找真实视图类，加挂点 |
| 崩溃 | `gmf-diag-progress.log` 最后一行 = 崩点；`gmf-crash-signal.log` = 信号 + backtrace |

---

## 六、设计约束（踩过的坑，勿重犯）

1. **不做视图节点重排** —— WebView 版搬公式节点导致 Angular 渲染树崩、整页白屏
2. **不在文本 hook 里改结构** —— 只替换文本区间为 attachment，不动 paragraphStyle 与容器
3. **原串先试** —— 能解析就原样返回，清洗不能破坏本来正常的公式
4. **阶梯必须真解析验证** —— 字符串重写不是完整 TeX 解析，唯一可信判定器是 `MTMathListBuilder`
5. **能力探测不能只看解析** —— Unicode 能解析但渲染空白，必须做像素检查
6. **UIKit 只在主线程** —— 后台队列碰 `UIScreen`/`UITraitCollection` 会触发主线程检查
7. **禁用 `objc_getClassList`** —— 该 App 必崩（Swift 单例元数据实例化）
8. **`\c` 是竖线损坏残留**，不是 cedilla（cedilla 一定跟 `{`）
9. **`array` 列格式删 `|`/`:` 但不能减列** —— `{ccc|c}` 是 4 列
10. **重入标志要覆盖调用原实现那一段** —— 否则 UIKit 内部回调造成栈溢出
11. **安全模式锁要带版本号** —— 否则升级后还被旧崩溃锁住

---

## 七、目录

```
Gemini-IOS/
├── Tweak/
│   ├── build.sh                    # 测试 → 内嵌字体 → 编译 → 签名
│   ├── Resources/latinmodern-math.otf
│   ├── Sources/
│   │   ├── GMFTexRepair.h/.c       # 四级重写 + 能力探测表（纯 C）
│   │   ├── GMFMathFix.m            # 9 挂点 + 探测 + salvage + 字体
│   │   ├── GMFDiagnostics.m        # 心跳 / 信号 / 安全模式 / 导出
│   │   └── GMFShared.h
│   └── Tests/
│       ├── test_repair.c           # 12 用例 × 4 级 + 括号平衡
│       └── stubs/                  # 无 SDK 的 clang -fsyntax-only 桩
├── tools/
│   ├── inject_ipa.py               # Mach-O 注入 + 重打包 + 文件共享
│   ├── embed_font.py               # otf → C 数组
│   └── patch_ipa.py                # 旧方案：只改 MinimumOSVersion
├── Sources/                        # 路线 B：WebView 封装（留档）
├── Resources/katex.min.js          # KaTeX 0.16.10
├── .github/workflows/
│   ├── build-tweak.yml             # dylib（macos-15-intel）
│   └── build.yml                   # WebView（带 paths 过滤）
└── dist/
    ├── tweak/GeminiMathFix.dylib   # 当前交付
    └── GeminiWeb.tipa              # 路线 B 产物
```

---

## 八、版本记录

### 路线 A

| 版本 | 变更 |
|---|---|
| **2.6.0**（dylib 1.9.0） | **当前实测通过**。Unicode 多重积分探测改为真渲染 + 像素检查，画不出字形自动退回 `\int\!\!\int\!\!\int` |
| 2.5.0 | 多重积分尝试 Unicode 字形 `∬ ∭ ∯ ∰`（字体有字形但 iosMath 渲染空白，已回退） |
| 2.4.0 | 环境与带参命令纳入探测，降级目标从 `array` 改为 `matrix`；安全模式锁版本化 |
| 2.3.0 | 删掉必崩的 `objc_getClassList`；启动期命令探测；动态列格式 |
| 2.2.0 | 诊断改常驻心跳 + 文件 App 可见 + 双指双击 + 分享面板改提示框 |
| 2.1.0 | 补 salvage 三条路径（`setText:` / `NSTextStorage`）；启动崩溃自检 |
| 2.0.0 | 首个注入版：四级重写、9 挂点、字体内嵌、诊断导出、Mach-O 注入 |

### 路线 B

保留 v1.8.1（裸 `.katex-error` 重渲染、诊断字段）及其历史版本，详见 git log。

---

## 九、已知限制

1. **重写是字符串级**，不支持 `\def` / `\newcommand` 这类宏展开（真实模型输出里几乎不出现）
2. **只对走 iosMath 的路径有效**；Google 若换成服务端图片渲染，需靠 `viewTree` 另定挂点
3. **文本抢救会改变排版** —— 替换成图片后行高按图片算，长公式换行
4. **App 升级要重注入** —— 注入工具会重新找头部空隙，找不到会明确报错
5. **多重积分**最终是 `\int\!\!\int\!\!\int` 视觉近似，不是单字形 `∭` —— iosMath 渲染该 Unicode 为空白，无解
