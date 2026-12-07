# Gemini-IOS

iPhone 13 / iOS 16.6.1 + 巨魔（TrollStore）环境下的 Gemini 客户端：SwiftUI + WKWebView 封装 `gemini.google.com`，GitHub Actions 云端编译为 `.tipa`。

当前版本：**1.8.1**（build 22）｜仓库：`github.com/yhgeo/Gemini-IOS`

---

## 功能

| 能力 | 说明 |
|---|---|
| 登录态 | WKWebView 默认数据存储，Google Cookie / localStorage 持久化 |
| UA 标识 | iPad Safari 身份，避免被引导跳转官方 App（`Tweaks.userAgentMode` 可切 desktop/mobile） |
| 导航 | 侧滑返回、下拉刷新、外链跳系统 Safari、Google 系页面留在应用内 |
| 弹窗 | 网页 alert / confirm / prompt 桥接为原生弹窗 |
| 权限 | 相机、麦克风、相册（语音输入、拍照识别、保存图片） |
| 公式 | 内置 KaTeX 0.16.10，按 `data-math` 重渲染，补回被裁掉的根号 / 伸延符号 SVG |
| 排版 | 左右 18px 留白（border-box）、输入框 90 → 60px、长公式横向滑动 |
| 外观 | 深灰 `#1B1C1D` 背景、深色启动屏、状态栏与页面同色、底部无死区无渐变遮罩 |
| 缩放 | 禁止双指缩放（viewport meta + 手势拦截） |
| 诊断 | 双指轻点导出 JSON 到 `Documents/`，系统分享面板，文件 App 可见 |

## 构建

### GitHub Actions（默认）
推送 `main` 自动构建，产物发布到 **Releases**（不走 artifact，不占存储配额）。提交信息含 `[skip ci]` 时跳过。

### CodeMagic（备用）
仓库含 `codemagic.yaml`：codemagic.io 登录 → 添加仓库 → 直接构建，产物在 Artifacts。免费额度按实际分钟计，无 macOS 10 倍系数。

### 本地（需 Mac）
```bash
brew install xcodegen
xcodegen generate
xcodebuild -project GeminiWeb.xcodeproj -scheme GeminiWeb -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/GeminiWeb.app Payload/
zip -qry GeminiWeb.tipa Payload
```

## 安装

1. `GeminiWeb.tipa` 传到手机（隔空投送 / 网盘 / 文件 App）
2. 分享给巨魔商店安装（覆盖旧版，登录态保留）
3. 巨魔商店设置确认 `ldid` 已安装

## 自定义

全部页面调整集中在 `Sources/Tweaks.swift`：`userAgentMode`、`css`、`viewportLockScript`、`diagnosticScript`。
公式重渲染逻辑在 `Sources/KatexFix.swift`。

### 设计约束（踩过的坑，勿重犯）

1. **禁止移动 / 重排网页节点** —— 搬动公式节点会破坏 Angular 渲染树，整页白屏（v1.3.0 事故）
2. **禁止批量清祖先链 `min-height`** —— 主列塌陷，键盘弹出后黑屏（v1.2.0 事故）
3. **公式元素不设 `overflow`** —— `overflow-x: auto` 会强制 `overflow-y: auto`，根号被裁
4. **`.markdown` 加 padding 必须配 `box-sizing: border-box`** —— 否则内容盒溢出，右侧贴边
5. **`UILaunchScreen` 默认白底** —— 启动屏颜色靠 colorset，SwiftUI 改色无效
6. **`WKWebView` 首帧白底** —— 需 `isOpaque = false`
7. **`scrollView.contentInsetAdjustmentBehavior` 默认 `.automatic`** —— 会按安全区缩页面视口，底部形成死区
8. **Swift 多行字符串里的反斜杠** —— JS 正则需 `\\\\`，注释里也不能写裸 `\c`
9. **不要全量扫描 DOM** —— 选择器猜不中，且流式输出时吃 CPU

## 已知问题

### 公式渲染（未完全解决）

**现象**：含 `\begin{array}{ccc|c}` 一类增广矩阵的公式，偶发以红色原始 TeX 呈现。

**已确认的链路**：

1. Gemini 输出的 TeX 里，`|` 被上游转义成非法命令，形态不稳定：`|` → `\c` → `\|`
2. KaTeX 报 `Undefined control sequence`，`throwOnError: false` 时把原始 TeX 以 `.katex-error`（红字）输出
3. 现有处理：`sanitize()` 重建 array 列格式（只留 `l/c/r`）+ 主流程重渲染 `[data-math]` + `fixErrorNodes()` 兜底裸 `.katex-error`

**最后一次诊断（v1.8.1）**：

```
errorHost = has-data-math
errorParent = DIV.math-block
errorTry = 0
errorSan = -
```

`errorTry = 0` 说明主流程 `render()` 从未被调用，根因是 `run()` 里的性能护栏：

```js
var nodes = document.querySelectorAll('[data-math]');
if (nodes.length === lastMathCount) return;   // ← 数量不变就整段跳过
```

Angular 把已有公式重渲染成错误态时，节点总数不变，扫描被跳过。

**下一步修法**：把护栏从"节点总数"改为"失败节点签名"——记录 `.katex-error` 的数量与文本哈希，签名变化才跳过；或在 `MutationObserver` 回调里直接判断 `mutations` 是否包含 `.katex-error`。

## 目录

```
Gemini-IOS/
├── project.yml                  # XcodeGen 工程定义（iOS 14.0+，免签名）
├── Sources/
│   ├── App.swift                # 入口、加载态、背景跟随
│   ├── WebView.swift            # WKWebView 封装、导航、底色同步、诊断导出
│   ├── Tweaks.swift             # CSS / viewport 锁定 / 诊断脚本
│   └── KatexFix.swift           # 公式重渲染（含 sanitize 与错误节点兜底）
├── Resources/
│   ├── Assets.xcassets          # App 图标 + LaunchBackground 色
│   └── katex.min.js             # KaTeX 0.16.10（269KB）
├── tools/
│   ├── make_icon.py             # 图标生成（Pillow）
│   └── patch_ipa.py             # 官方 IPA 的 MinimumOSVersion 补丁
├── codemagic.yaml               # CodeMagic 备用构建
└── .github/workflows/build.yml  # Actions 构建 + Release 发布
```

## 版本记录

| 版本 | 变更 |
|---|---|
| 1.8.1 | 裸 `.katex-error` 节点重渲染；诊断增加 `errorHost/errorParent` |
| 1.8.0 | array 列格式整段重建（只留 lcr），修 `\c` 非法命令；重试 5 次；`gwSan` 版本重置 |
| 1.7.9 | 清洗 array 列格式竖线；失败节点重试；成功才打标记 |
| 1.7.8 | `input-gradient-overlay` 首帧封杀 + 多段清理；公式扫描护栏 |
| 1.7.7 | 诊断改文件导出 + 分享面板；开启文件 App 共享 |
| 1.7.6 | 背景渐变压平（`background-image`），底部取点清理 |
| 1.7.5 | 关闭自动安全区内缩，消除底部死区 |
| 1.7.4 | 去底部渐变遮罩；近黑钳制为 `#1B1C1D` |
| 1.7.3 | `viewport-fit=cover`，页面渐变铺到屏底 |
| 1.7.2 | 输入框按实测 DOM 压到 60px；状态栏同色；底边铺满 |
| 1.7.1 | 修 WKWebView 首帧白屏；`.markdown` border-box |
| 1.7.0 | 内置 KaTeX 重绘公式（修根号）；深色启动屏；纵向间距回滚 |
| 1.6.0 | 深灰背景、缓存尝试、左右留白、公式 SVG 三重兜底 |
| 1.5.0 | 按真实 DOM（`.math-block` / `ms-katex`）重构横滑范围；双指诊断 |
| 1.4.0 | 横滑职责移交消息容器；键盘 `ignoresSafeArea`；禁止缩放 |
| 1.3.1 | 修白屏（撤销 DOM 重排）；加载指示器 |
| 1.3.0 | 撤销祖先 `min-height` 改动；根号裁剪修复尝试 |
| 1.2.0 | 公式/代码横滑；输入框压缩（引入祖先链改动，埋雷） |
| 1.1.1 | 顶部遮挡 + 黑边修复 |
| 1.1.0 | 图标、改名 Gemini Web、iPad UA |
| 1.0.0 | 首个可安装版本 |
