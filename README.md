# ios-binary-dependencies — 远程二进制依赖说明

适用前提：一个独立的声明仓库（本仓库），仓库内只有 `Package.swift`、脚本与包装
target 的占位源码；xcframework 压缩成 zip 后作为 GitHub Release 附件分发，由包内
`.binaryTarget(name:url:checksum:)` 引用。主工程通过 SPM 远程依赖引入，
不再需要把二进制文件随主工程或声明仓库一起提交。

`url` 必须是 GitHub Release 附件的直链：
`https://github.com/<owner>/<repo>/releases/download/<tag>/<file>.zip`，
不能用网页预览链接。远程形式**必须提供 checksum**（`path` 形式不需要）。

## 为什么走 Release 附件

GitHub 对普通 Git 文件有 100 MB 硬上限，xcframework 压缩包很容易触线；
而 **Release 附件不受该限制**，是官方支持的二进制制品分发通道。把
「声明仓库」与「制品」分离后：

- 声明仓库保持轻量，只放 `Package.swift`、脚本与占位源码，克隆/更新极快；
- 制品走 Release，每个版本对应一个不可变 tag，可复现、可回滚；
- 主工程 `Package.resolved` 锁定声明仓库的 tag 即可间接锁定制品版本；
- 未在 `products` 里声明、主工程也未引用产品的 binaryTarget，SPM 不会下载，
  实现「按需引入其中之一或多个」。

## 仓库结构

    ios-binary-dependencies/
    ├── Package.swift
    ├── README.md
    ├── .gitignore               # 忽略 Binaries/ 与 Dist/
    ├── Scripts/
    │   ├── build-wcdb.sh        # 从 Tencent/wcdb 源码构建 WCDBSwift.xcframework
    │   └── package-binaries.sh  # 压缩 + 计算 checksum，产物入 Dist/<version>/
    ├── Sources/                 # 每个二进制目标一个包装 target，承载 linkerSettings
    │   ├── BuglyWrapper/
    │   │   └── BuglyWrapper.swift
    │   ├── WCDBSwiftWrapper/
    │   │   └── WCDBSwiftWrapper.swift
    │   └── WechatOpenSDKWrapper/
    │       └── WechatOpenSDKWrapper.swift
    ├── Binaries/                # 本地存放，不提交
    └── Dist/                    # 脚本输出，不提交
        └── 1.0.0/
            ├── Bugly.xcframework.zip
            ├── WCDBSwift.xcframework.zip
            └── WechatOpenSDK.xcframework.zip

> `Sources/<库名>Wrapper/<库名>Wrapper.swift` 可以只有一行 `import Foundation`，
> 仅用于满足 SwiftPM「常规 target 至少一个源文件」的要求（文件名与所在目录同名，
> 便于一眼对应）；真正的系统库链接参数通过该 target 的 `linkerSettings` 传递给最终 App。
> 仓库内**不提交** `Binaries/` 与 `Dist/`。`.gitignore` 需包含这两项，
> 发布时把 `Dist/<version>/*.zip` 作为 Release 附件上传。

## 当前清单

| 文件 | 版本 / tag | 来源 | 引入方式 |
| --- | --- | --- | --- |
| Bugly.xcframework.zip | v2.7.1.1 | Bugly 官方下载 | binaryTarget(url:checksum:) + BuglyWrapper |
| WechatOpenSDK.xcframework.zip | v2.1.0 | 微信开放平台资源下载页 | binaryTarget(url:checksum:) + WechatOpenSDKWrapper |
| WCDBSwift.xcframework.zip | v2.1.17 | 由 `Scripts/build-wcdb.sh` 从 `Tencent/wcdb` 该 tag 自行构建 | binaryTarget(url:checksum:) + WCDBSwiftWrapper |

各产品对应的 Release tag 与 checksum 见 `Package.swift` 中的
`binaryTarget` 声明；版本升级时同步更新。各库的系统库链接设置由其
Wrapper target 声明，见「Package.swift 配置说明」。

### WCDBSwift 构建记录

- 上游仓库：https://github.com/Tencent/wcdb
- tag：v2.1.17（以目标工程升级前 `Package.resolved` 实际解析为准，改脚本 `WCDB_TAG` 即可）
- 构建脚本：

      tools/version/build_xcframework.sh \
        --scheme WCDBSwift \
        --configuration Release \
        --platforms ios ios-simulator \
        --output <DIR>

  `--platforms` 是**空格分隔的多值参数**（官方脚本连续收集非 `--` 开头的 token），
  不是逗号分隔；后面必须跟另一个 `--xxx` 或参数结束，否则会吞掉下一个选项。
- 产物路径：`<DIR>/xcframeworks/WCDBSwift.xcframework`
- 构建时 Xcode / SDK 版本：Xcode 27.3 (Build 27C47) / iPhoneos27.3
- 关键开关：`BUILD_LIBRARY_FOR_DISTRIBUTION=YES` 由官方脚本对 `WCDBSwift` scheme
  自动追加，产物必须带 `.swiftinterface`；本方案不额外设置。
- 子模块：`git submodule update --init --recursive --depth 1`
  （`openssl` / `sqlcipher` / `zstd` 三个，均由 tag 锁定 commit，漏了必炸）
- 切片：真机 arm64 + 模拟器切片；真机二进制的 `LC_BUILD_VERSION / minos`
  不高于目标工程的部署目标
- 构建前预处理：把临时检出里所有 `IPHONEOS_DEPLOYMENT_TARGET` 统一为 `DEPLOYMENT_TARGET`。
  新版 Xcode SDK 不再接受过低部署目标（如 iPhoneOS27.3.sdk 下限 15.0），
  而上游 xcconfig / pbxproj 仍写 8.0 / 11.0。补丁只作用于临时检出，不改上游与目标工程。
- `DEPLOYMENT_TARGET` 需不低于当前 Xcode SDK 支持的最低部署目标；
  撞线时构建日志会报 `range of supported deployment target versions`，调高该值再重跑。

### 调试符号（dSYM）

官方 `build_xcframework.sh` 以 `-archive` 输入调用 `xcodebuild -create-xcframework`，
Xcode 会把归档中的 dSYM 自动收进 xcframework 对应切片的 `dSYMs/` 目录，
不需要 `-debug-symbols`（那是裸 `-framework <path>` 输入时才用的参数）：

    WCDBSwift.xcframework/
    ├── Info.plist
    ├── ios-arm64/
    │   ├── WCDBSwift.framework
    │   └── dSYMs/WCDBSwift.framework.dSYM      ← 真机，线上 crash 用这份
    └── ios-arm64_x86_64-simulator/
        ├── WCDBSwift.framework
        └── dSYMs/WCDBSwift.framework.dSYM      ← 模拟器，本地复现 / CI 用

脚本遍历包内 `*/dSYMs/*.dSYM`，用 `dwarfdump --uuid` 断言真机二进制与其中一份
UUID 一致；缺 dSYM 或 UUID 不匹配即失败。崩溃日志按 UUID 匹配符号表，同 tag 重编
会产生不同 UUID，无法事后补造，所以 **不要为了减体积删掉切片内的 `dSYMs/` 目录**。

归档侧已实测（Xcode 27.3 + SPM binaryTarget）：Product > Archive 产出的
`.xcarchive/dSYMs/` 会自动出现 `WCDBSwift.framework.dSYM`，且 UUID 与
`.app/Frameworks/WCDBSwift.framework/WCDBSwift` 逐字符一致，无需 Post-action 脚本
或手动拷贝。分发时若 Xcode 16+ 报 `The archive did not include a dSYM ...` /
`Upload Symbols Failed`，说明该版本工具链没自动收录，从
`ios-arm64/dSYMs/` 拷一份进 `.xcarchive/dSYMs/` 再上传即可。
换接入方式或升级 Xcode 大版本后，用下面三条命令复核一次：

    xcrun dwarfdump --uuid <ARCHIVE>/Products/Applications/<App>.app/Frameworks/WCDBSwift.framework/WCDBSwift
    ls <ARCHIVE>/dSYMs | grep WCDBSwift
    xcrun dwarfdump --uuid <ARCHIVE>/dSYMs/WCDBSwift.framework.dSYM

上传崩溃监控后台（Bugly / Crashlytics）时从 `ios-arm64/dSYMs/` 取真机那份，
与 App 归档互不干扰；模拟器那份留给本地复现与 CI 校验，不用上传。
App 自身的 dSYM 仍按原有发布流程处理，本节只解决 WCDBSwift 栈帧的符号化。

取符号有两种来源，内容一致：

- **本地**：`Binaries/WCDBSwift.xcframework/ios-arm64/dSYMs/`（构建完保留的目录）；
- **Release 附件**：从对应版本的 `WCDBSwift.xcframework.zip` 解压后同名路径取。

推荐固定从其中一个来源取，避免混用造成 UUID 错配。

## Package.swift 配置说明

`binaryTarget` 构造器**不支持** `linkerSettings`，因此每个二进制依赖都采用
「binaryTarget + 包装 target」的组合：binaryTarget 只提供二进制，包装 target
（`.target`）承载系统库链接设置。`products` 暴露包装 target，主工程按产品名引入。

    // 本仓库 Package.swift（精简示意，真实文件见仓库根）
    products: [
        .library(name: "Bugly", targets: ["BuglyWrapper"]),
        .library(name: "WCDBSwift", targets: ["WCDBSwiftWrapper"]),
        .library(name: "WechatOpenSDK", targets: ["WechatOpenSDKWrapper"]),
    ],
    targets: [
        // Bugly
        .binaryTarget(
            name: "BuglyBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/Bugly.xcframework.zip",
            checksum: "8a7458f9bfe78502b117549fb56c164d1e72042b822e241866f181437a9958c0"
        ),
        .target(
            name: "BuglyWrapper",
            dependencies: ["BuglyBinary"],
            path: "Sources/BuglyWrapper",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedLibrary("z"),   // libz.tbd   → -lz
                .linkedLibrary("c++"), // libc++.tbd → -lc++
            ]
        ),

        // WCDBSwift
        .binaryTarget(
            name: "WCDBSwiftBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/WCDBSwift.xcframework.zip",
            checksum: "4347e9875d0947aabb39b40bfc7ad14ed6cf06b92f711ea6702cd794783f91a6"
        ),
        .target(
            name: "WCDBSwiftWrapper",
            dependencies: ["WCDBSwiftBinary"],
            path: "Sources/WCDBSwiftWrapper"
            // 按 WCDB 官方文档补充所需系统库（如需要）
        ),

        // WechatOpenSDK
        .binaryTarget(
            name: "WechatOpenSDKBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/WechatOpenSDK.xcframework.zip",
            checksum: "8ae9bcf08216ba167be44953628e1b08a147e1316de5c76399cf461187b085e4"
        ),
        .target(
            name: "WechatOpenSDKWrapper",
            dependencies: ["WechatOpenSDKBinary"],
            path: "Sources/WechatOpenSDKWrapper",
            linkerSettings: [
                .linkedFramework("WebKit"),
                .linkedFramework("Network"),
                .linkedFramework("CoreGraphics"),
            ]
        )
    ]

命名约定：`<库名>Binary` 为 binaryTarget 名，`<库名>Wrapper` 为包装 target 名，
产品名直接用库名（`Bugly` / `WCDBSwift` / `WechatOpenSDK`），主工程 `.product(name:)`
填产品名即可。这样二进制 target 与产品名解耦，避免同名冲突。
`Sources/<库名>Wrapper/` 下的源文件与目录同名（`<库名>Wrapper.swift`），
内容可为一行 `import Foundation`。

主工程通过 SPM 引入时：

    // 主工程 Package.swift
    dependencies: [
        .package(url: "https://github.com/RyannLeee/ios-binary-dependencies.git", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "MyApp",
            dependencies: [
                // 只引入需要的那几个；未引用的 binaryTarget 不会被下载
                .product(name: "WCDBSwift", package: "ios-binary-dependencies"),
            ]
        ),
    ]

注意：
- 主工程必须把原来的 `.package(...)`（源码 SPM 版）删干净，否则同名模块会重复进入依赖图。
- `.product(name:package:)` 的 `package` 参数是 **package identity**，即仓库名
  （URL 末段 `ios-binary-dependencies`），不是 `Package.swift` 里的 `name`。
- **主工程不需要关心各库的系统库链接设置**：Bugly 需要 `Security` /
  `SystemConfiguration` / `z` / `c++`，微信需要 `WebKit` / `Network` /
  `CoreGraphics`，均已由对应 Wrapper 的 `linkerSettings` 声明，经依赖图传播到
  最终产物；主工程 Other Linker Flags 里不用额外追加这些 `-framework` / `-l`。
- `-ObjC` / `-all_load` 这类需要 `unsafeFlags` 的选项无法放进包装 target
  （被其他包依赖的 target 带 unsafeFlags 会被 SwiftPM 拒绝），仍留在主工程
  Build Settings → Other Linker Flags。
- 新增二进制库时，同时新建对应 Wrapper target 与
  `Sources/<库名>Wrapper/<库名>Wrapper.swift`，并把该库文档声明的系统库写入其
  `linkerSettings`；不要试图往 binaryTarget 里塞。

## 脚本

### package-binaries.sh — 压缩并计算 checksum

    ./Scripts/package-binaries.sh <version>

遍历 `Binaries/*.xcframework`，各自打包为 `Dist/<version>/<name>.xcframework.zip`，
并调用 `swift package compute-checksum` 打印 checksum。zip 根目录是
`.xcframework` 本身（不是它的内容物），这是 `binaryTarget` 的要求。

输出示例：

    ==> Packaging Bugly ...
    Bugly.xcframework.zip  ->  a1b2c3d4...
    ==> Packaging WCDBSwift ...
    WCDBSwift.xcframework.zip  ->  f6e5d4c3...
    ==> Packaging WechatOpenSDK ...
    WechatOpenSDK.xcframework.zip  ->  12345678...

把三个 checksum 填入 `Package.swift` 对应 `binaryTarget` 的 `checksum` 字段。

### build-wcdb.sh — 从源码构建 WCDBSwift.xcframework

    bash Scripts/build-wcdb.sh                     # 只构建 + 验包 + 打印指纹
    bash Scripts/build-wcdb.sh --install           # 上面全部 + 覆盖拷贝到 Binaries/
    bash Scripts/build-wcdb.sh --install --verbose # 实时输出构建步日志

脚本通过自身位置反推包根目录，放在任意工程的 `Scripts/` 下都能跑。
升级时只改脚本配置区的 `WCDB_TAG`；换部署目标改 `DEPLOYMENT_TARGET`。

有无 `--install` 只差最后一步：验包与内嵌 dSYM UUID 校验全部通过后才允许写盘，
因此失败时 `Binaries/` 不会被改动；不带参数那档产物留在临时目录，
适合试跑新 tag、排查打包失败、取指纹。`--verbose` 只改 `[2/5]` 的日志显示，不影响任何流程。

仅 `[2/5]` 构建步默认安静：xcodebuild 全量输出写入 `<WORK_DIR>/build.log`，
成功只报进度，失败自动回吐日志尾部 80 行；`--verbose` 用 tee 实时输出并同时留档。
git clone 与子模块 checkout 的日志保留原样，便于确认三个子模块都由 tag 锁定。
压日志不等于跳过编译，OpenSSL / SQLCipher / zstd 仍从源码参与构建。

`build-wcdb.sh` 只负责把 `WCDBSwift.xcframework` 放进本地 `Binaries/`；
**打包成 zip 与发布 Release 由 `package-binaries.sh` 与发布 SOP 负责**。

## 发布新版本 SOP

### 首次发布

1. 本地准备三个 xcframework 到 `Binaries/`（Bugly / WechatOpenSDK 直接下载，
   WCDBSwift 用 `build-wcdb.sh --install` 构建）；
2. 运行 `./Scripts/package-binaries.sh 1.0.0`，记录三个 checksum；
3. 按上面「Package.swift 配置说明」写好 `Package.swift`（URL 中的 tag 为 `1.0.0`，
   checksum 填上一步打印的值），并建好 `Sources/<库名>Wrapper/<库名>Wrapper.swift`；
4. 提交并打 tag：

       git add Package.swift README.md .gitignore Scripts/ Sources/
       git commit -m "Release 1.0.0: Bugly, WCDBSwift, WechatOpenSDK"
       git tag 1.0.0
       git push origin main --tags

5. 创建 Release 并上传附件：

       gh release create 1.0.0 Dist/1.0.0/*.zip \
         --title "1.0.0" \
         --notes "Initial binary dependencies: Bugly, WCDBSwift, WechatOpenSDK"

   或手动在网页：Releases → Draft a new release → Tag `1.0.0` →
   拖入 `Dist/1.0.0/*.zip` → Publish。发布后附件直链即为 `Package.swift` 中 URL。

### 升级单个库

1. 改 `Scripts/build-wcdb.sh` 的 `WCDB_TAG`（若升级的是 WCDBSwift）；
2. `bash Scripts/build-wcdb.sh --install`（或替换 `Binaries/` 下对应 `.xcframework`）；
3. `./Scripts/package-binaries.sh 1.1.0`，记录新 checksum；
4. 更新 `Package.swift` 里对应 `binaryTarget` 的 URL（tag 改为 `1.1.0`）
   与 checksum；
5. 提交、打 tag `1.1.0`、推送；
6. `gh release create 1.1.0 Dist/1.1.0/*.zip`（只上传本次有变化的 zip 即可，
   未变化的二进制可以继续指向旧 Release tag 的附件，二者 URL 独立）；
7. 把构建时 Xcode 版本回填到本文件；
8. 主工程把依赖版本改成 `from: "1.1.0"` 即可。

> 建议**每个版本 Release 都把当前三个 zip 一并上传**，避免跨 Release 引用
> 造成版本关系难以追踪；未变化的二进制体积增量可接受，换来的是每个 tag
> 自包含、可独立回滚。

## 验包合格线

    plutil -p Binaries/WCDBSwift.xcframework/Info.plist
    find Binaries/WCDBSwift.xcframework -name "*.swiftinterface"
    otool -arch arm64 -l Binaries/WCDBSwift.xcframework/ios-arm64/WCDBSwift.framework/WCDBSwift

1. `AvailableLibraries` 里同时有真机与模拟器切片的 `LibraryIdentifier`；
2. 真机切片二进制的 `LC_BUILD_VERSION / minos` 不高于 `DEPLOYMENT_TARGET`；
3. 有 `.swiftinterface`（说明开了库演化，跨 Xcode 版本更稳）。

注意 XCFramework 根目录的 `Info.plist` **不含** `MinimumOSVersion`，部署目标要读切片内
二进制的加载命令；`.framework/Info.plist` 的 `MinimumOSVersion` 仅作兜底。

以上三项已由 `Scripts/build-wcdb.sh` 自动检查，任一失败即退出。脚本另会校验
包内 dSYM 与真机二进制的 UUID 一致；缺 dSYM 或 UUID 不匹配同样视为失败。

## 替换后必做的 Xcode 侧动作

远程 `url` 形式 SPM 会缓存 zip，升级后需要清缓存，旧拷贝会骗人：

1. 退出 Xcode，清理本次工程对应的 DerivedData（可用 Xcode → File → Packages →
   Clean Build Folder，或直接删 `~/Library/Developer/Xcode/DerivedData/` 下对应目录）；
2. File → Packages → Reset Package Caches（远程依赖必须执行，否则可能命中旧 zip）；
3. App target → General → Frameworks, Libraries, and Embedded Content 里
   只会显示一个 `IOSBinaryDependencies`，这是聚合包模式的正常表现：二进制依赖由
   SwiftPM 依赖图自动管理，不单独列出，也不需要手动设 Embed & Sign；
   Xcode 会自动把动态框架拷入 PackageFrameworks、嵌入并重签名。
4. Clean Build Folder → Build；真机能启动且不报 `dyld: Library not loaded`
   即证明嵌入成功（动态库缺 embed 会启动即崩），无需在 General 里找对应条目；
5. 归档后按「调试符号」小节的三条命令复核 `.xcarchive/dSYMs/`；
   上传崩溃监控后台时从 `ios-arm64/dSYMs/` 取真机那份 dSYM。

## 验收清单

    cd <包根目录>        # Package.swift 所在层
    swift package dump-package | grep -A2 binaryTarget
    swift package describe --type json | jq '.targets[] | select(.type=="binary")'
    # 按所用版本控制检查二进制确实未入仓：
    git status --short Binaries/   # 应为空（.gitignore 已忽略）

- 依赖图里出现 `<App> → IOSBinaryDependencies-product → <库名>Wrapper → <库名>Binary`，
  与 `Package.swift` 的 Wrapper 结构对应；
- `swift package resolve` 能成功解析，日志里只下载被引用产品对应的 zip
  （未在 products 里引用、主工程也未 .product 引用的 binaryTarget 不应出现在
  解析输出中）；
- Ld 命令里出现 `-framework <库名>`、`-F.../PackageFrameworks`、
  `-Xlinker -rpath -Xlinker .../PackageFrameworks`，以及各 Wrapper 声明的系统库
  （如 `-framework Security`、`-framework WebKit`、`-lz`、`-lc++`）；
  主工程 Other Linker Flags 里**不应**重复出现这些系统库；
- 不再出现该库源码 target 的 CompileC / CompileSwift 步骤（如 `sqlcipher.build`）；
- `import <模块名>` 编译通过（最先暴露 Swift 模块兼容问题）；
- 真机启动一次（验动态库加载）、模拟器编译运行一次（验 simulator 切片）；
- 实际跑一次该库的核心能力，确认构建宏与原源码版行为等价。

## 维护约定

- **`Binaries/` 与 `Dist/` 不入仓**，确认 `.gitignore` 已忽略；
  发布时把 `Dist/<version>/*.zip` 作为 Release 附件上传。
- **`Sources/*Wrapper/` 必须入仓**：每个包装 target 至少一个源文件
  （`<库名>Wrapper.swift`，内容一行 `import Foundation` 即可），
  否则 SwiftPM 报 “target has no sources”。新增库时三件套齐备：
  `<库名>Binary`（binaryTarget）、`<库名>Wrapper`（`.target` + `linkerSettings`）、
  `Sources/<库名>Wrapper/<库名>Wrapper.swift`，并在 `products` 暴露 `<库名>` 产品。
- **不要剔除 xcframework 切片内的 `dSYMs/` 子目录**：符号表与二进制同包同构建，
  是最不容易错配的存放位置，也不再需要单独维护一份符号目录；zip 中包含
  `dSYMs/`，Release 附件也自带，可从任一处取符号表。
- 首次构建会从源码编译 OpenSSL / SQLCipher / zstd，并浅克隆主仓与三个子模块，
  耗时明显长于后续 Xcode 日常编译，属一次性成本，不是异常。
- xcframework 内部含符号链接，跨机器检出后若报无效二进制目标，先检查目录结构完整性。
- **升级 Xcode 大版本时重打**：Swift 二进制模块跨工具链可能报
  `module compiled with Swift X cannot be imported by Swift Y`；
  重打后按「调试符号」小节复核归档是否仍自动收录 dSYM。
- 若源码 SPM 版本是静态库、自行构建的 `.framework` 是动态库，链接方式会从
  「符号编进 App」变成「启动时加载」，真机启动验证不能省。
- **Release 附件 URL 一旦发布不要改动**：`Package.resolved` 按 tag 锁定，
  tag 对应的 Release 附件若被替换会导致所有下游工程解析失败或拉错制品；
  变更应发新版本（新 tag + 新 Release）。

## 故障对照

| 症状 | 原因 | 处理 |
| --- | --- | --- |
| Invalid platform: xxx | `--platforms` 写成逗号分隔 | 改成空格分隔多值：`--platforms ios ios-simulator` |
| 错误: Info.plist 里没有 MinimumOSVersion | XCFramework 的 Info.plist 只有 AvailableLibraries，不含该键 | 脚本改读切片二进制的 `LC_BUILD_VERSION / minos`，无需处理 |
| zstd.h file not found / openssl、sqlcipher 符号缺失 | 子模块没拉 | submodule update --init --recursive 后重打 |
| module compiled with Swift ... cannot be imported | 没开库演化 / 工具链不一致 | 确认官方脚本对 WCDBSwift 自动追加了 BUILD_LIBRARY_FOR_DISTRIBUTION=YES，统一 Xcode |
| 模拟器 Could not find module | 缺 simulator 切片 | plutil -p Info.plist 核对，构建加 `--platforms ios ios-simulator` |
| 真机启动崩 image not found | 动态框架没被嵌入 | 聚合包模式由 Xcode 自动处理；检查依赖图与 PackageFrameworks 的 -F / -rpath |
| 编译过了但还在编源码核心 | PackageFrameworks 旧拷贝 / 命中旧 zip 缓存 | 清 DerivedData + Reset Package Caches |
| 重复符号 / 模块冲突 | 旧 .package(...) 没删净 | 检查两处都删了 |
| IPHONEOS_DEPLOYMENT_TARGET is set to 8.0 / 11.0 ... | Xcode SDK 下限高于上游工程配置 | 脚本已自动预处理；若仍报，调高 DEPLOYMENT_TARGET |
| 分发时报 The archive did not include a dSYM ... | 归档未收录该框架符号表 | 从 `ios-arm64/dSYMs/` 拷入 `.xcarchive/dSYMs/`，核对 UUID 再上传 |
| 线上 crash 里 WCDBSwift 栈帧只有地址 | 未保存 / 未上传本次构建的 dSYM | 从 xcframework 取对应版本上传后台，核对 UUID |
| archive 里没有生成 dSYM | DEBUG_INFORMATION_FORMAT 不是 dwarf-with-dsym | 检查上游 xcconfig，必要时追加该参数重打 |
| zip I/O error: No such file or directory | `package-binaries.sh` 用 `$(pwd)/../../` 拼输出路径，子 shell 里 cwd 变化后路径算错 | 脚本已在进入子 shell 前把输出算成绝对路径，重跑即可 |
| binaryTarget 报 404 / badResponseStatusCode | URL 用了网页预览链接，或 Release 附件尚未上传/已删除 | URL 必须是 `/releases/download/<tag>/<file>.zip` 直链；在 Releases 页确认附件存在且文件名大小写一致 |
| binaryTarget 报 invalid URL scheme | URL 用了 `ssh://` 或 `git@github.com:` | 改成 `https://`；SPM 的 `binaryTarget(url:)` 只接受 `https` 与 `file` |
| checksum mismatch | 上传的 zip 与 `Package.swift` 里的 checksum 不一致 | 用 `swift package compute-checksum <zip>` 重新计算并回填，重新发布（不要原地改已发布 tag 的附件） |
| 只下载了部分 zip | 主工程 `dependencies` 只引用了部分 product | 属预期行为；SPM 只下载被引用 product 对应的 binaryTarget |
| 依赖解析到旧版本 | `Package.resolved` 锁定了旧 tag | `swift package update` 或 Reset Package Caches，确认 `Package.resolved` 已更新到目标 tag |
| 解析报 product requires target ... | `products` 里指向的 Wrapper target 未在 `targets` 声明（如 WCDBSwift 曾直接用 binaryTarget） | 按 `<库名>Binary` + `<库名>Wrapper` 补齐；确保产品 target 名与 Wrapper 一致 |
| 解析报 target has no sources | `Sources/<库名>Wrapper/` 缺 `<库名>Wrapper.swift` | 每个 Wrapper 目录放一个与目录同名的 `.swift`，内容 `import Foundation` |
| 链接报 Undefined symbols / framework not found | Wrapper 的 `linkerSettings` 漏了系统库 | 按该库官方文档把所需 `.linkedFramework` / `.linkedLibrary` 补到对应 Wrapper |
| 报 binaryTarget 不接受 linkerSettings | 把 `linkerSettings` 写进了 `.binaryTarget` | 改为 `.target` Wrapper，binaryTarget 只保留 url/checksum |

## 免责声明与第三方权利

本仓库仅作为 Swift Package Manager 的**二进制分发包装**，不包含、修改或重新编译
Bugly、WCDBSwift、WechatOpenSDK 的源码。

- **Bugly**：版权归腾讯所有，属专有产品。本仓库原样分发官方提供的二进制文件，
  不对 SDK 本身做任何修改。如腾讯或其授权方认为本分发方式不妥，请联系仓库维护者，
  我们将立即移除相关附件。
- **WCDBSwift**：本仓库的 `WCDBSwift.xcframework` 由 `Scripts/build-wcdb.sh`
  从 [Tencent/wcdb](https://github.com/Tencent/wcdb) 的 BSD-3-Clause 源码
  在本地自行构建，**不是腾讯官方预编译二进制**。构建时仅对临时检出中的
  `IPHONEOS_DEPLOYMENT_TARGET` 做了统一调整，未修改源码逻辑。BSD-3-Clause
  允许此类构建与再分发，但要求二进制分发时附带版权声明、许可文本与免责声明；
  相关文本见仓库根目录的 `THIRD_PARTY_NOTICES.md`。构建产物内还包含
  OpenSSL、SQLCipher、zstd 等第三方组件，其许可见同一文件。
- **WechatOpenSDK**：版权归腾讯所有，使用须遵守
  [微信开放平台服务协议](https://open.weixin.qq.com/)。本仓库仅提供 SPM
  `binaryTarget` 包装，不对 SDK 的再分发权利作出任何额外授权。**若你将本仓库
  用于商业分发，请自行确认微信开放平台条款是否允许，必要时联系腾讯或法务。**

本仓库与腾讯及其关联公司**无任何隶属、合作或背书关系**。仓库维护者不对
上述第三方 SDK 的可用性、合规性或适用于特定用途作出任何明示或默示的担保。
因使用本仓库分发之二进制文件产生的任何合规责任，由使用者自行承担。