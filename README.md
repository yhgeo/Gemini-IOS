# Gemini-IOS

在老系统 iOS + 巨魔（TrollStore）设备上继续用好 Gemini 的两条路线：

- **路线一（补丁装官方最新版）**：拿到最新版 Gemini 的 IPA → 改 `MinimumOSVersion` → 巨魔安装。成本最低，先试。
- **路线二（封装网页版）**：本仓库就是一个 SwiftUI + WKWebView 封装项目，可通过 GitHub Actions 云端编译出 `.tipa`，无需 Mac。

---

## 路线一：打补丁安装官方最新版 Gemini

### 原理

巨魔安装 IPA 时**不强制校验最低系统版本**，App Store 只是按 `Info.plist` 里的 `MinimumOSVersion` 过滤设备。把版本号改低即可绕过安装检查；剩下的风险是新版二进制调用了你系统里不存在的新 API，会启动闪退——这取决于新旧版本差距，只能试了才知道。

### 步骤

1. **获取 IPA（重要）**
   - App Store 渠道直接抓的 IPA（爱思助手 / ipatool 下载）带 **FairPlay 加密**，巨魔安装后大概率无法运行。
   - 需要"已解密（砸壳）"的 IPA。常见途径：
     - 社区解密分发站（如 decrypt.day 之类，搜 `Google Gemini`）；
     - 部分巨魔资源站直接提供打好补丁的"TrollStore ready"包。
   - 仅建议用于免费 App 的个人自用。

2. **打补丁（Windows 可直接跑）**

   ```bash
   python tools/patch_ipa.py Gemini.ipa 14.0
   # 输出 Gemini-patched.tipa
   ```
   脚本会把包内所有 `Info.plist`（含 App 插件）的 `MinimumOSVersion` 统一改低，并把结果重新打包成 `.tipa`。

3. **安装**
   - 把 `.tipa` 通过隔空投送/文件 App 分享给巨魔商店安装；
   - 首次使用请确认巨魔商店里 **ldid 已安装**（设置里为灰色/已开启状态）。

4. **验证**
   - 能正常启动、登录、对话 → 成功；
   - 启动闪退 → 说明新版用了老系统没有的 API，路线一宣告失败，转路线二。

---

## 路线二：封装网页版（本仓库）

### 功能

- 全屏 WebView 加载 `gemini.google.com/app`，Google 账号 Cookie 持久保存
- 侧滑返回、下拉刷新
- 新窗口外部链接自动跳转系统 Safari，Google 系页面留在应用内
- 网页内 alert/confirm/prompt 弹窗正常工作
- 已声明相机/麦克风/相册权限（语音输入、拍照识别、图片保存）
- 自定义 CSS 注入区（`Sources/Tweaks.swift`），可隐藏网页广告位/横幅、自行美化
- 最低支持 iOS 14.0，覆盖所有巨魔可用的系统版本

### 编译出 .tipa（无需 Mac）

1. 在 GitHub 新建仓库，把本项目推上去：
   ```bash
   git init && git add -A && git commit -m "init"
   git remote add origin https://github.com/<你的用户名>/Gemini-IOS.git
   git push -u origin main
   ```
2. 打开仓库的 **Actions** 页，等待 `Build TrollStore .tipa` 跑完（push 自动触发，也可手动 Run workflow）。
3. 在运行结果的 **Artifacts** 里下载 `GeminiWeb-tipa`，解压得到 `GeminiWeb.tipa`。
4. 传到手机（隔空投送/网盘/文件分享），分享给巨魔商店安装。

### 修改界面样式

编辑 `Sources/Tweaks.swift` 里的 `css` 字符串后推送，Actions 会自动重新构建。

### 本地编译（有 Mac 的话）

```bash
brew install xcodegen
xcodegen generate
open GeminiWeb.xcodeproj
```

---

## 目录结构

```
Gemini-IOS/
├── project.yml                  # XcodeGen 项目定义
├── Sources/
│   ├── App.swift                # 入口
│   ├── WebView.swift            # WKWebView 封装与导航逻辑
│   └── Tweaks.swift             # CSS/JS 注入（自定义美化区）
├── tools/
│   └── patch_ipa.py             # 路线一：MinimumOSVersion 补丁脚本
└── .github/workflows/build.yml  # 云端编译 .tipa
```
