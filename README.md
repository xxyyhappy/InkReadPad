# InkRead for iPad（SwiftUI + PDFKit + PencilKit）

Windows Demo 的 iPad 对端，功能对齐：PDF 阅读、书页手写批注、自由手写笔记（空白 / 横线 / 方格）、文件夹、导入 PDF、重命名删除。
所有数据落在 App 沙盒 `Documents/InkRead`，目录结构和 JSON 字段与 Windows 端**完全一致**，后续接局域网同步时不需要改数据结构。

## 一、装到 iPad 的三条路

目标设备是 iPad（iOS 16+），但 iOS 应用必须经过 Xcode 编译 + 签名，**Windows 上编译不了**。可选：

| 路线 | 条件 | 说明 |
| --- | --- | --- |
| 借一台 Mac | Xcode 15+ | 最快，见下一节 |
| 云 Mac | MacinCloud 之类 | 远程跑 Xcode，按小时计费 |
| **GitHub Actions + Sideloadly** | GitHub 账号 + 免费 Apple ID | Windows 上全程可做，见第八节 |

免费 Apple ID 自签的限制（三条路都一样）：**签名 7 天过期**、单设备最多 3 个自签 App、过期后要重新装一次。想长期用请用 99 美元/年的开发者账号走 TestFlight。

## 一之二、在 Mac 上生成工程

需要 Xcode 15（iOS 16+）。仓库里只有源码 + `project.yml`，用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成 `.xcodeproj` 最省事：

```bash
brew install xcodegen
cd InkReadPad
xcodegen generate
open InkReadPad.xcodeproj
```

打开后只需要做一件事：在 target 的 **Signing & Capabilities** 里选自己的 Team（Bundle ID 已设为 `com.inkread.pad`，可改成任意唯一值），然后选 iPad 模拟器或真机运行。

### 不想装 XcodeGen 的话（手动建工程）

1. Xcode → New Project → iOS App，Interface 选 SwiftUI，语言 Swift，命名 `InkReadPad`
2. 删掉模板自带的 `ContentView.swift` 和 `xxxApp.swift`
3. 把本目录 `InkReadPad/` 下的 `Models`、`Services`、`Views` 三个文件夹拖进工程（勾选 Copy items if needed、Create groups）
4. 在 target 的 Info 里加两项：`UIFileSharingEnabled = YES`、`LSSupportsOpeningDocumentsInPlace = YES`（这样「文件」App 能看到沙盒数据，方便和 Windows 互传）
5. 选 Team，运行

## 二、工程结构

```
InkReadPad/
├─ project.yml                        # XcodeGen 配置（含 Info.plist 属性）
├─ .github/workflows/build-ipa.yml    # GitHub Actions：编出未签名 ipa
├─ scripts/build-ipa.sh               # 本地（Mac）跑同一套打包流程
└─ InkReadPad/
   ├─ Models/InkModels.swift          # 数据模型 + 兼容 .NET 的 JSON 时间解析
   ├─ Services/LibraryStore.swift     # 本地资料库（books / annotations / notes / folders.json）
   ├─ Services/PdfRender.swift        # PDF 页渲染成 UIImage
   ├─ Services/SyncService.swift      # 局域网同步客户端（清单比对 + 上传下载 + 墓碑）
   ├─ Views/InkReadPadApp.swift       # 入口
   ├─ Views/RootView.swift            # NavigationSplitView 骨架
   ├─ Views/SidebarView.swift         # 资料库：新建文件夹/笔记、导入 PDF、重命名、删除
   ├─ Views/ReaderView.swift          # 阅读器：翻页 + 批注层
   ├─ Views/NoteEditorView.swift      # 自由笔记：模板 + 手写
   └─ Views/SyncView.swift            # 同步面板（地址 + 配对码 + 日志）
   └─ Views/PencilCanvas.swift        # PencilKit 封装 + 笔迹互转 + 纸张模板 + 工具条
```

## 三、跨端对齐的三个关键点

**1. 笔迹坐标归一化。** PencilKit 的 `PKStrokePath` 是像素坐标，直接存会导致 Windows 打开时位置偏移。所以 `DrawingCodec` 在读写时一律除以画布宽高，存成 0~1 的相对坐标；`Width` 同样以「画布高度 1000」为基准。

**2. 模型是唯一数据源。** `PencilCanvas` 只是输入/显示层：用户画完（或擦除）后，`canvasViewDrawingDidChange` 把整张 PKDrawing 转回模型并写盘；切页、撤销、清空时再把模型转回 PKDrawing 灌进去。中间用 `isSyncing` 标志防止互相触发死循环。

**3. 画布必须和图片同尺寸。** PDF 页先按显示宽度渲染成 `UIImage`，`Image` 和 `PKCanvasView` 用完全相同的 `frame` 叠在 `ZStack` 里，这样相对坐标才能落到正确位置。

另外补了两个 Windows 端没有、iOS 上必须处理的细节：

- 画布可能在 SwiftUI 布局完成前被创建（bounds 为 0），这时灌数据会丢笔迹。用 `InkPadCanvasView.layoutSubviews` 回调在布局后补一次同步。
- PDF 页面渲染成图片再叠加，避免 `PDFView` 自身的缩放/滚动和手写层坐标系打架。

## 四、数据格式示例

`Documents/InkRead/folders.json`：

```json
[
  {
    "Id": "a5e214a01d4a4706a39af4b10ff8730b",
    "Name": "新笔记 12-13 1311",
    "ParentId": null,
    "Type": "Note",
    "ModifiedAt": "2026-12-13T13:11:31.8714385+08:00"
  }
]
```

`annotations/{bookId}.json`：

```json
{
  "Pages": {
    "1": {
      "Strokes": [
        {
          "Color": "#1F2937",
          "Width": 3,
          "Points": [{ "X": 0.186, "Y": 0.119, "P": 0.5 }]
        }
      ]
    }
  }
}
```

`.NET` 输出的 7 位小数时间戳，iOS 的 `ISO8601DateFormatter` 默认只认 3 位，`ISO8601.date(from:)` 里做了截断重试。

## 五、局域网同步（和 Windows 端互通）

Windows 端启动后会在 8790 端口开同步服务（`SyncServer.cs`），iPad 主动去连：

1. Windows 左侧点「同步」，看到 `http://192.168.x.x:8790` 和 4 位配对码
2. iPad 左侧点「同步」，填地址（可只填 `192.168.x.x:8790`）和配对码
3. 首次连接 iOS 弹「本地网络」权限 → 允许；Windows 防火墙弹窗 → 勾「专用网络」

一次同步做的事：

- 拉远端清单（`path / size / md5 / modifiedAt`）和 `folders.json`
- 索引按 `Id` 取并集，同 Id 取 `ModifiedAt` 新的，合并结果回写两端
- 墓碑取并集，墓碑晚于条目修改时间才删，删本地文件 + 远端文件
- 文件按 md5 比对，只传不一致的；都改过就看修改时间，新的覆盖旧的，2 秒内算冲突（保留本机）
- 全部走 `X-Pair-Code` 请求头鉴权，除 `/api/info` 外都校验

MD5 用 `Insecure.MD5` 分块算（1 MB 一块），不把几十 MB 的 PDF 整个读进内存；上传用 `upload(for:fromFile:)` 直接从磁盘流式发送。

## 六、当前限制

- 只支持 PDF，暂不支持 EPUB
- 没有文字高亮 / 文字备注 / OCR
- 笔迹外观由 PencilKit 渲染，和 Windows 端的自绘笔迹在粗细过渡上会略有差异（坐标和位置是一致的）
- 没有撤销栈（只有「撤销上一笔」和「清空」）
- 同步是手动点一次，没有后台自动同步；没有断点续传；公共 Wi-Fi 开了 AP 隔离就互相看不见
- 同一文件两端几乎同时修改时保留本机版本，日志里只计数，不做逐条人工选择

## 七、下一步

- 后台自动同步（`NWPathMonitor` 判断回到同一 Wi-Fi 就触发一次）
- 用 Bonjour 自动发现电脑，免手填 IP
- 同步进度条与逐文件状态（大 PDF 传输时给个百分比）

## 八、没有 Mac 怎么装上 iPad（GitHub Actions + Sideloadly）

原理：GitHub 免费提供 macOS 虚拟机，替我们跑 `xcodebuild` 编出**未签名**的 ipa；下载到 Windows 后，用 Sideloadly 拿你的免费 Apple ID 重新签名装进 iPad。

### 1. 把代码推到 GitHub

```powershell
cd D:\softmake\InkReadPad
git remote add origin https://github.com/<你的账号>/InkReadPad.git
git branch -M main
git push -u origin main
```

仓库可以设成 **Private**，Actions 照样能用（私有仓库每月 2000 分钟免费额度，macOS 按 10 倍折算，一次构建约 3~5 分钟，够用很多次）。

### 2. 等 GitHub 编译

推上去后打开仓库的 **Actions** 标签页，会自动跑 `build-ipa`：

- `brew install xcodegen` → `xcodegen generate`
- `xcodebuild archive`，带 `CODE_SIGNING_ALLOWED=NO`，所以不需要任何证书和 Team
- 打 `build/Payload` 成 `InkReadPad-unsigned.ipa`

绿勾后在这次运行页面底部 **Artifacts → InkReadPad-ipa** 下载，解压得到一个 `InkReadPad-unsigned.ipa`。想手动重跑就点 **Run workflow**（`workflow_dispatch` 已开）。

如果构建红了，先看报错落在哪一步：`xcodegen generate` 失败多半是 `project.yml` 缩进；`xcodebuild` 失败通常是某个 Swift 文件编译不过，日志里会带 `error:` 和行号。

### 3. 在 Windows 上签名安装

1. 装 [Sideloadly](https://sideloadly.io/)（Windows 版，免费）
2. iPad 用数据线连电脑，iPad 上点「信任此电脑」
3. Sideloadly 里：**IPA** 选刚下载的 `InkReadPad-unsigned.ipa`，**Apple account** 填你的 Apple ID，点 **Start**
4. 首次会要求输入 Apple ID 密码和双重验证码（走苹果官方接口换签名证书，不会上传你的密码到第三方）
5. 装完在 iPad 上开 **设置 → 通用 → VPN 与设备管理**，信任你的 Apple ID 证书
6. iOS 16 及以上还要开 **设置 → 隐私与安全性 → 开发者模式**，开完重启一次 iPad，否则 App 点了闪退

以后每次 7 天到期，重复第 3 步重装即可（不用重新等 CI，ipa 留着就行）。

### 4. 常见失败

| 现象 | 原因 |
| --- | --- |
| Sideloadly 报 `Provision.cpp:150` | Apple ID 双重验证没走完，重开一次并输入 6 位验证码 |
| iPad 上图标是灰的/点开闪退 | 没开开发者模式，或证书没信任 |
| 装到一半提示 App 数量超限 | 免费账号单设备最多 3 个自签 App，先删一个 |
| 7 天后打不开 | 签名过期，重装一次 |