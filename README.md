# Gemini-IOS

iPhone 13 / iOS 16.6.1 + 巨魔（TrollStore）环境下的 Gemini 使用方案。

- **主线**：SwiftUI + WKWebView 封装 `gemini.google.com`，云端编译为 `.tipa`，巨魔安装
- **备选**：给官方 IPA 打 `MinimumOSVersion` 补丁，直接装最新版官方 App（见文末）

当前版本：**1.7.1**（build 12）

---

## 功能

| 能力 | 说明 |
|---|---|
| 登录态 | WKWebView 默认数据存储，Google Cookie 持久保存 |
| UA 标识 | iPad Safari 身份，避免被引导跳转官方 App（`Tweaks.userAgentMode` 可切 desktop/mobile） |
| 导航 | 侧滑返回、下拉刷新、外部链接跳系统 Safari、Google 系页面留在应用内 |
| 弹窗 | 网页 alert / confirm / prompt 均已桥接为原生弹窗 |
| 权限 | 已声明相机、麦克风、相册（语音输入、拍照识别、保存图片） |
| 排版 | 长公式/代码/表格横向滑动，不裁剪；行高与段距统一 |
| 外观 | 深/浅色自适应，安全区底色跟随网页背景色，无黑边 |

## 构建

### GitHub Actions（默认）

推送 `main` 自动构建，产物发布到 **Releases**（不走 artifact，不占存储配额）。
提交信息带 `[skip ci]` 时跳过构建。

### CodeMagic（备用）

仓库内已含 `codemagic.yaml`：登录 https://codemagic.io → 添加仓库 → 直接构建，产物在 Artifacts 面板。免费额度按实际分钟计，无 macOS 10 倍系数。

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
3. 巨魔商店设置中确认 `ldid` 已安装

## 自定义

全部页面调整集中在 `Sources/Tweaks.swift`：

- `userAgentMode`：`.iPad` / `.desktop` / `.mobile`
- `css`：静态样式（排版、字号、隐藏元素）
- `js`：运行时兜底（超宽公式包滚动层、代码块表格横向滚动）

### 设计约束（踩过的坑）

1. **绝不给公式容器加 `overflow-y: hidden`** —— 根号横线向上延伸，会被裁成空白
2. **绝不批量清空祖先链的 `min-height`** —— 会把主内容列压塌，键盘弹出后整页变黑
3. **只扫最新一条 `model-response`** —— 流式输出时全量扫描会持续吃 CPU
4. **包装层限定安全父节点** —— 行内公式外层若是 `<p>`/`<span>`，插入 div 会破坏排版

## 目录

```
Gemini-IOS/
├── project.yml                  # XcodeGen 工程定义（iOS 14.0+，免签名）
├── Sources/
│   ├── App.swift                # 入口
│   ├── WebView.swift            # WKWebView 封装、导航、底色同步、失败重试
│   └── Tweaks.swift             # CSS/JS 注入层
├── Resources/Assets.xcassets    # App 图标（1024 单尺寸）
├── tools/
│   ├── make_icon.py             # 图标生成（Pillow 绘制渐变 + 四角星）
│   └── patch_ipa.py             # 官方 IPA 的 MinimumOSVersion 补丁
├── codemagic.yaml               # CodeMagic 备用构建
└── .github/workflows/build.yml  # GitHub Actions 构建 + Release 发布
```

## 版本记录

| 版本 | 变更 |
|---|---|
| 1.3.0 | 修复键盘弹出后整页黑屏（撤销祖先 min-height 批量修改）；修复根号被裁剪；公式改为包装层横向滑动；观察器防抖降耗；加载失败自动重试；键盘交互式收起 |
| 1.2.0 | 长公式/代码/表格横向滑动；压缩输入框；排版调整 |
| 1.1.1 | 修复顶部被遮挡与底部黑边（安全区内布局 + 底色预估与延时同步） |
| 1.1.0 | App 图标、改名 Gemini Web、iPad UA 防跳转 |
| 1.0.0 | 首个可安装版本 |

---

## 附：官方 IPA 补丁路线（备选）

巨魔安装时不强制校验最低系统版本；把 IPA 内所有 `Info.plist` 的 `MinimumOSVersion` 改低即可绕过安装检查。风险是新版二进制调用了老系统没有的 API 会启动闪退。

```bash
python tools/patch_ipa.py Gemini.ipa 14.0   # 输出 Gemini-patched.tipa
```

注意：App Store 渠道直接抓取的 IPA 带 FairPlay 加密，需使用已解密的 IPA 才能运行。
