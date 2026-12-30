# Folio 1.2 for macOS

[访问官网](https://foliopdfapp.com/) · [下载 Mac 版](https://foliopdfapp.com/downloads/Folio-macOS-arm64.zip) · [GitHub 发行包与校验值](https://github.com/kaimit/Folio/releases/tag/v1.2) · [网站开发文档](website/README.md)

Folio 1.2 可免费下载，无需登录。适用于 Apple 芯片 Mac 和 macOS 14 以上系统。发布包采用本地签名，未经 Apple 公证，首次打开请参考[安装指南](https://foliopdfapp.com/#install)。

[网页会员与摘录本](https://foliopdfapp.com/#pricing) 独立于本地阅读器。网站不自动收集文档、批注或模型密钥。

Swift 5.10，AppKit、SwiftUI、PDFKit、Quartz、系统 zlib、Vision 和 Security。应用没有第三方运行时依赖。交付版本在 Apple 芯片 Mac 上构建和运行。源代码与交付的 Folio.app 对应。

## 构建

使用带 Swift 5.10 的 Xcode Command Line Tools，在本目录执行以下命令。

```sh
./build.sh
open dist/Folio.app
```

默认按当前 CPU 架构编译。最低系统版本为 macOS 14。构建脚本从 Tools/Assets.swift 创建应用图标和四页样刊，生成本地 ad hoc 签名并验证。发布给其他设备前应自行使用开发者证书签名并公证。测试版截图工具使用 macOS 14 的 CGWindowListCreateImage，仅在 DEBUG 构建中编译，使用新 SDK 时可能需迁移该测试工具。

## 实现

| 模块 | 说明 |
| --- | --- |
| Sources/main.swift、Workspace.swift、Navigator.swift | 原生窗口、菜单、工具条、按需缩略图、目录与批注列表 |
| Sources/Reader.swift、Actions.swift | PDFView 事件、选文浮条、缩放、导航、打开和保存、引用范围 |
| Sources/Document.swift | 页面操作、可逆批注、矢量水印、导出校验及文件替换 |
| Sources/PageGeometry.swift、CropCanvas.swift、CropSheet.swift | 页面旋转及偏移换算、可见范围取文、拖动与数值裁剪、白边检测 |
| Sources/StreamPacking.swift、Compression.swift | 重新压缩内容流、Quartz 图片压缩、校验及原子写入 |
| Sources/CompressionSession.swift、CompressionSheet.swift | 预览缓存、切换档位、真实体积对比、另存与替换 |
| Sources/Assistant.swift、Copilot.swift | 模型请求、流式回复、历史范围、钥匙串、来源跳转和问答转笔记 |
| Sources/Sheets.swift、OCR.swift | 编辑面板和按需本机文字识别 |

PDFKit 在 macOS 14 上读取部分 CID 字体后，直接重写该文档可能导致 ToUnicode 映射丢失。应用会额外打开一个按需读取的文件实例用于写出。两个实例同步页面变更，写出前复制编辑过的批注。为防止 PDFKit 增量写入遗漏复制的批注，在导出专用实例末尾插入再移除空白页，触发完整序列化。⌘S 直接更新当前文档，⇧⌘S 另存后切换目标。写入时先生成同目录临时文件，检查能否重开、页数、最后一页及修改过的各页批注类型和内容。替换前再次比较目标文件的路径、文件编号、大小和修改时间，遇到冲突停止保存。应用面向普通 PDF 的页面和批注编辑，不支持编辑原始排版、保留签名有效性或作为交互表单编辑器。

### 裁剪和压缩

裁剪使用 PDF 的 CropBox，保留原始 MediaBox。通过旋转后的左上角坐标与页面宽高比例，把预览框映射回各页自身的 PDF 坐标。尺寸不同的页面共用比例。批量操作若会扩大其他页的已有可见区域，会弹窗提醒。自动去白边只检测当前预览页，需用户核对。PDFKit 可能缓存首次提取时的文字布局。搜索和选文会检查可见范围，跨界选文还会按字符区间求交。恢复整页可重新选取框外内容。裁剪不可用于永久涂销。

压缩仅在用户打开面板时运行，独立工作目录在会话结束后清理。文档有未保存的改动时先从写出实例生成快照。未编辑时直接复制并核对源文件版本。后台串行处理三档压缩任务，同一会话缓存已完成的结果。原画质模式优先用系统 zlib 无损重压普通内容流，只接受单段经典交叉引用表、长度可直接验证且没有复杂滤镜的对象。其他格式交由 PDFKit 处理。均衡和更小模式通过系统 Quartz 滤镜优化图片，不把文字页转换为整页位图。

输出大小必须小于输入。保存前重新读取候选文件，核对页数、目录首层数量、纸张及裁剪边界、旋转角度、可提取的文字、批注正文、链接和表单值等。文件含嵌入附件时限制整份重写。检测到签名字段时只允许另存压缩版。上述校验不能保证复杂表单、脚本、附件、可选图层或数字签名的完整性。默认另存并保留原文档状态。用户明确确认替换后更新阅读实例和后续编辑所用的底稿，撤销历史重置。

## 测试

```sh
Tests/test.sh
LOOPBACK=1 Tests/test.sh
```

第一条运行文件引擎、裁剪和压缩测试，以及请求构造、响应解析测试。第二条另需 Python 3，只使用标准库，临时在 127.0.0.1 运行模拟服务。覆盖 OpenAI 兼容 Chat Completions 和 Anthropic Messages，流式与非流式文本、重定向拒绝及错误处理。未使用商业 API Key，未验证特定账号、云模型可用性及真实扣费。钥匙串写入和系统授权弹窗未用个人密钥测试。

以下命令会启动应用的专用测试构建。使用内置样刊，截图只取测试应用自身窗口。测试结束后自动退出。

```sh
mkdir -p .build/test
DEBUG=1 ./build.sh .build/dev
FOLIO_QA="$PWD/.build/test" python3 Tests/loopback.py "$PWD/.build/dev/Folio.app/Contents/MacOS/Folio"
```

图形界面测试覆盖模拟鼠标拖选、点击讨论、发送、连续四轮切换引用范围、保存问答为笔记、OCR、搜索、页面操作和 PDF 重开。点击位置以开发机窗口大小为基准。

### 裁剪、压缩专项回归

运行后的截图和合成 PDF 会写入指定的测试目录。请使用独立目录，在测试过程中让窗口保持在前台。

~~~sh
FOLIO_QA="$PWD/.build/test" FOLIO_EDITING=1 "$PWD/.build/dev/Folio.app/Contents/MacOS/Folio"
~~~

测试覆盖鼠标框选、移动、角点缩放、白边检测、指定页及毫米边距输入、撤销与重做、压缩预览、压缩版另存、替换后再次批注，以及源文件冲突。文件引擎还验证四个方向的裁剪和恢复、穿过行中文字的裁剪、非法边距、中文检索、批注、水印、目录和链接。

设置 FOLIO_PREVIEW_TEST=1 可跳过鼠标操作，仅执行压缩面板、切换模式、导出和重开后编辑的自动检查。自动检查会核对系统面板预设的文件夹和名称，再将同一路径交给导出函数。若还需手动确认系统保存面板，在测试命令前增加 FOLIO_UI_EXPORT=1。测试仅接受程序指定的临时副本路径。

### 阅读与保存回归

在上面的 DEBUG 构建和 Tests/test.sh 完成后，生成长文档并执行以下测试。它使用内置样刊的临时副本进行写入，模拟拖动分隔条，检查松手前的缩放变化、手动缩放后的适配、⌘S 原件保存、撤销、重复打开、外部修改保护与读取取消。模拟服务会检查裁剪后可见文字、指定的 203 页、全部 1200 页和 56000 字以上选文是否完整送达。

```sh
swiftc -O Tests/LoadFixtures.swift -o .build/fixtures
.build/fixtures "$PWD/.build/test"
FOLIO_QA="$PWD/.build/test" FOLIO_REGRESSION=1 python3 Tests/loopback.py "$PWD/.build/dev/Folio.app/Contents/MacOS/Folio"
```

### 首屏测速

```sh
Tests/test.sh
swiftc -O Tests/LoadFixtures.swift -o .build/fixtures
.build/fixtures "$PWD/.build/test"
BENCH=1 ./build.sh .build/bench
FOLIO_BENCH="$PWD/.build/test" "$PWD/.build/bench/Folio.app/Contents/MacOS/Folio"
```

在 1.2 版本的本机优化测试构建中，从进程进入 Swift 主程序到样刊图像首次可见，两次测试分别为 1011 ms 和 490 ms。不包括 Finder 调用和系统装载可执行文件前的时间。测试工具定位第一张插图，请使用新建的测试目录以免记住的阅读进度让第一页离开窗口。以下为全新目录中应用内切换文件的四次结果，单位为毫秒。

| 合成 PDF | 4 次首屏显示时间 | 中位数 |
| --- | --- | --- |
| 1,200 页，约 1.66 MB，默认单页 | 75、95、94、101 | 94.5 |
| 240 页，约 56.51 MB，连续滚动 | 312、358、330、331 | 330.5 |
| 4 页样刊副本，连续滚动 | 348、366、357、330 | 352.5 |

计时脚本在每次测量前移除旧文档内容，从调用 open 到窗口检测出首页插图中的橙色太阳为止。通过自身窗口截图采样，采样间隔约 20 ms。两份合成文件的前两页相同，后续页面分别以文字或图文为主。测试没有清空操作系统磁盘缓存。结果无法代表每份真实 PDF，复杂首页、网络磁盘、加密文件和不同硬件都会影响速度。

### 压缩样例

UI 测试把样刊的局部插图重新嵌入为带少量模拟噪声的大图，同时保留文字和链接。四页测试稿的原始体积为 9,453,121 字节。均衡为 1,075,822 字节，更小为 500,042 字节。另一份 240 页图文测试稿从 56,510,497 字节降至均衡 23,208,461 字节。已优化的文档可能没有缩小空间。压缩结果与图片密度、原始编码方式和系统版本有关。
