# YouTubeZHSub — iPad 官方 YouTube App 实时中文字幕侧载插件

专为**未越狱 iPad** 设计的独立侧载插件（`.dylib`），绕过 YouTube 内置经常报错的“自动翻译”，直接把视频的英文字幕实时翻译成**中英双语**或**纯中文**并原生叠加在播放器底部。

- **零越狱依赖**：纯 Objective-C Runtime 动态 Hook，不依赖 CydiaSubstrate / ElleKit，Windows 上用 **Sideloadly** 直接注入即可运行。
- **完美兼容现有 VPN**：通过系统 `NSURLSession` 请求翻译接口，直接走你 iPad 当前的 `New fastup` VPN，不需要换代理软件。
- **预翻译 + 本地缓存**：自动读取 YouTube Format3 字幕时间轴（`MLFormat3Captions` / `MLCaptionSegment`），提前批量翻译后续字幕并缓存，拖动进度条零延迟。
- **开箱即用 + 可选 AI 大模型精翻**：默认免费 Google 翻译，也支持随时在 App 内切换 ZenMux / 硅基流动 / DeepSeek 等 OpenAI 兼容大模型。

---

## 一、云端一键编译 `.dylib`（无需 Mac）

1. 在 GitHub 新建一个仓库（公开或私有均可），把本压缩包里的所有文件上传进去（注意保留 `.github/workflows/build.yml` 路径）。
2. 打开仓库顶部的 **Actions** → 左侧点击 **Build YouTubeZHSub (.dylib / Optional .ipa)** → 点右上角 **Run workflow**。
   - **只编插件**：`ipa_url` 留空，直接点运行，约 1 分钟后在底部的 **Artifacts** 下载 `YouTubeZHSub-dylib`，解压得到 `YouTubeZHSub.dylib`。
   - **顺便自动打好 IPA（可选）**：如果你有已砸壳（decrypted）的 YouTube `.ipa` 直链，填进 `ipa_url`，云端会自动用 `cyan` 注入插件并产出 `YouTube-ZHSub.ipa`。

---

## 二、Windows 电脑用 Sideloadly 安装到 iPad

### 准备工具
1. 在 Windows 上安装 **iTunes**（微软商店版或苹果官网版）和 **iCloud**（苹果官网版，登录你的 Apple ID）。
2. 下载安装免费侧载工具 **[Sideloadly](https://sideloadly.io/)**（Windows 版）。
3. 准备一份**已砸壳的 YouTube iOS `.ipa`**（如从 Decrypt.day 获取官方砸壳版，或使用开源的 YTLitePlus / YouTube Plus 砸壳 IPA，还能顺带去广告和后台播放）。

### 注入并签名安装
1. 用数据线把 iPad 连到 Windows 电脑，在 iPad 上点“信任此电脑”。
2. 打开 **Sideloadly**：
   - 把 YouTube `.ipa` 拖进左侧 IPA 框；
   - 点开下方 **Advanced Options（高级选项）** → 勾选 **Inject dylibs/frameworks** → 点击 **+dylib/deb/bundle**，选中刚才下载的 `YouTubeZHSub.dylib`（如果你在云端已经打好了 `YouTube-ZHSub.ipa`，就不用重复选 dylib）；
   - 输入你的 Apple ID，点击 **Start**，按提示输入密码和双重验证码。
3. 等待进度条显示 **Done** 后，在 iPad 上打开 **设置 → 通用 → VPN 与设备管理**，信任你的 Apple ID 开发者证书（iPadOS 16+ 首次侧载需在 **设置 → 隐私与安全性 → 开发者模式** 中开启开发者模式并重启）。

> **关于 7 天续签**：普通免费 Apple ID 签名的 App 每 7 天需要续签一次。Sideloadly 支持开启 **Wi-Fi 自动续签**（电脑和 iPad 在同一 Wi-Fi 下自动完成），或者改用 **SideStore** 直接在 iPad 上点一下续签。

---

## 三、使用与 App 内设置

1. 打开装好的 YouTube App，正常播放带英文字幕的视频，点播放器里的 **CC** 打开**英文字幕**（不要点官方的“自动翻译”）。
2. 画面底部会自动出现原生风格的**中英双语字幕**。
3. **双指长按屏幕约 0.55 秒**，即可呼出「YouTube 中文字幕设置」面板。点右上角 **关闭** 或下滑即可退出。点字幕条也可打开查词，并进入设置 / 生词本：
   - 开启 / 暂停实时翻译
   - 切换 **中英双语** / **纯中文**
   - 切换 **Google 免费翻译** / **自定义 AI 大模型**（直接填 API 地址、API Key 和模型名）
   - 切换字幕字号（16 / 19 / 23 / 27pt，适配 iPad 横竖屏）
   - 清空本地翻译缓存
