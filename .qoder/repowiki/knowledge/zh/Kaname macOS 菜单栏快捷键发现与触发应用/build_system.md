## 1. 使用的系统与方法

- **构建工具**: `xcodebuild`，通过 `Kaname.xcodeproj`（Xcode 项目）和 `Kaname.xcscheme` 构建；Swift 单元测试由 `Package.swift`（`swift test`）驱动。
- **回退路径**: 当 `xcodebuild` 因 Swift 6.4+ 的 `sandbox-exec` 子进程限制失败时，自动转调 `scripts/build_swiftc.sh`（仅 arm64），用 swiftc 直接编译并显式加载 SwiftUI、Swift 和 Observation 宏。
- **打包**: `hdiutil create -format UDZO` 生成 DMG，卷名 `Kaname`。
- **签名**: `codesign`，优先级为 Developer ID Application → keychain 中的稳定本地身份 `Kaname Local` → ad-hoc；Developer ID 走 Apple timestamp (`--timestamp`)，本地自签跳过 time service 以支持离线构建。
- **公证**: `xcrun notarytool submit --wait --keychain-profile "$KANAME_NOTARY_PROFILE"` + `stapler`，仅在设置 `KANAME_NOTARY_PROFILE` 时启用。
- **CI**: GitHub Actions (`.github/workflows/ci.yml`)，在 `macos-15`（最老工具链，Xcode 16.4/Swift 6.1）与 `macos-26`（最新稳定）双矩阵上执行 Debug/Release 构建、`swift test`、DMG 打包校验以及纯 Swift 覆盖率门限。
- **版本来源**: 单一权威来源是 `Kaname.xcodeproj/project.pbxproj` 中的 `MARKETING_VERSION`；脚本先解析 project 再读取已构建 bundle 的 `CFBundleShortVersionString` 做交叉校验。

## 2. 关键文件

- `scripts/build_release.sh` — Release .app 构建、签名、公证、DMG 打包、SHA256 侧车、`.release-stamp` 写入。
- `scripts/publish_release.sh` — 基于 MARKETING_VERSION 创建 GitHub Release，渲染 Homebrew cask 模板并推送 tap。
- `scripts/stamp_commit.sh` — 将短提交哈希注入 Info.plist 的 `KanameCommit`（必须在签名前运行）。
- `scripts/setup_signing.sh` — 创建独立 keychain `kaname-signing.keychain-db` 中稳定的本地签名身份 `Kaname Local`。
- `scripts/build_swiftc.sh` — `xcodebuild` 失败时的 swiftc 回退构建路径。
- `.github/workflows/ci.yml` — CI 工作流：Debug/Release 双构建 + `swift test` + DMG 校验 + 覆盖率 ≥70% 门限。
- `Distribution/kaname.rb` — Homebrew Cask 模板（含 `__VERSION__` / `__SHA256__` 占位符及 `TEMPLATE-ONLY-BEGIN/END` 注释块）。
- `Package.swift` — Swift Package Manager manifest，定义 `KanameCore` 库与 `KanameCoreTests` 测试目标，平台 macOS 14，启用 Swift 6 语言模式与 StrictConcurrency。

## 3. 架构与约定

### 构建阶段（build_release.sh）
1. 校验 `xcodebuild` 存在；若 `xcode-select` 指向 Command Line Tools，则依次尝试 `/Applications/Xcode.app` 与 `Xcode-beta.app`。
2. 以 `scheme=Kaname, configuration=Release, CODE_SIGNING_ALLOWED=NO` 调用 xcodebuild。
3. 检测 `sandbox-exec` 可用性；不可用时注入 `-disable-sandbox` 绕过 Swift 6.4+ 宏插件沙箱导致的子进程失败。
4. 从已构建 bundle 读取 `CFBundleShortVersionString`，与 project.pbxproj 中解析出的 `MARKETING_VERSION` 比较，不一致即失败。
5. 清理多余 `.icns` 资源，避免旧图标混入签名（依据 plist 中的 `CFBundleIconFile`/`CFBundleIconName` 判断保留哪个）。此步骤必须在 `stamp_commit.sh` 与 `codesign` 之前执行。
6. 调用 `stamp_commit.sh` 注入 commit 标识。
7. 删除残留的 `.cstemp` 文件（中断的 `codesign` 会遗留它并导致后续 `--verify` 报错）。
8. 选择签名身份：优先 `KANAME_SIGN_IDENTITY`，其次全局 keychain 中的 `Developer ID Application:*`，再次独立 keychain 中的 `Kaname Local`（并同步该 keychain 作为参数），最后 fallback 到 ad-hoc。
9. 若设置 `KANAME_NOTARY_PROFILE`，对 app zip 执行 notarytool 提交并 `staple`。
10. 使用 `hdiutil create -format UDZO` 打包 DMG，并对 DMG 自身签名/公证（Gatekeeper 要求可下载镜像也必须签名）。
11. 输出 `Kaname-${VERSION}.dmg.sha256` 与 `build/.release-stamp`（内容为 `<version> <commit-or-commit-dirty>`）。

### 发布阶段（publish_release.sh）
1. 校验 `gh auth login`。
2. 校验 `build/Kaname-${VERSION}.dmg` 是否存在且 `.release-stamp` 匹配当前 HEAD；否则重新构建。
3. 若 `docs/en/releases/vX.Y.Z.md` 不存在，自动生成变更日志（以前一个 tag 为起点，若无 tag 则取最近 20 条提交）。
4. 创建并推送带注解标签 `v${VERSION}`（同 tag 已存在且指向不同 commit 时报错退出）。
5. 创建 GitHub Release，上传 DMG 与 `.sha256`。
6. 用 `sed` 渲染 `Distribution/kaname.rb` 为 `build/kaname.rb`，剔除 `TEMPLATE-ONLY-BEGIN/END` 注释块，校验占位符已被替换。
7. 如果设置了 `KANAME_TAP_DIR`（git checkout），将其作为 git checkout 更新并提交 Homebrew tap。

### CI 阶段
- 矩阵: `macos-15` + `macos-26`，`fail-fast: false` 保证两条腿独立报告回归。
- 每个 matrix 分别执行 Debug 构建 + Release 构建 + `swift test`。
- 仅在 `macos-15` 上运行 `./scripts/build_release.sh` 并 `shasum -a 256 -c *.sha256`，验证完整打包路径。
- 覆盖率计算仅针对 `Core/Pure`（排除 `Tests/`），使用 `llvm-cov` JSON 模式提取行覆盖率百分比，**低于 70% 直接失败**。
- 构建参数统一启用 `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`，禁止警告逃逸。
- 覆盖率 job 还会校验 coverage artefact 是否真实存在（profdata、.xctest 二进制），缺失即报错。

## 4. 约定与约束

- **版本唯一来源**: `project.pbxproj` 中的 `MARKETING_VERSION`。脚本会同时读取 project 与已构建 bundle 的 `CFBundleShortVersionString` 做交叉校验（`build_release.sh` 中显式断言）。
- **签名策略优先级**: Developer ID > 稳定本地身份 `Kaname Local`（来自独立 keychain）> ad-hoc；ad-hoc 每次构建签名不同，macOS 会再次请求辅助功能授权。
- **稳定性要求**: 自签身份必须位于独立 keychain (`kaname-signing.keychain-db`)，并通过 passphrase 文件非交互式解锁，避免 codesign 阻塞等待授权；passphrase 文件权限设为 600，不在仓库中存储。
- **时间戳**: Developer ID 构建强制 `--timestamp`；本地自签构建跳过 Apple timestamp 服务，以便离线构建通过。
- **DMG 与 App 双重签名**: DMG 本身也要签名和 notarize，因为 Gatekeeper 会检查可下载镜像的签名。
- **完整性标记**: 构建产物附带 `*.sha256` 侧车文件，CI 和 README 均依赖其校验。
- **可追溯性**: Info.plist 注入 `KanameCommit`（短 SHA，dirty 工作树加 `-dirty` 后缀），About 页面据此显示“vX.Y.Z (<commit>)”。
- **可重复发布保护**: `publish_release.sh` 要求 `build/.release-stamp` 精确匹配 `<version> <commit>`，否则拒绝发布可能过时的 DMG；若已存在 tag 但指向不同 commit 也报错。
- **Homebrew cask 模板隔离**: `Distribution/kaname.rb` 是模板，渲染后的 `build/kaname.rb` 才进入 tap；模板内注释块 (`TEMPLATE-ONLY-BEGIN/END`) 在渲染时被剥离，渲染后仍含占位符或模板注释即报错。
- **CI 覆盖门限**: Core/Pure 行覆盖率必须 ≥70%，低于阈值 job 失败（硬门限，非告警）。
- **工具链兼容性**: CI 明确覆盖 oldest/newest 两端，以捕获 Swift 6.1 与更新工具链各自的回归。
- **xcodebuild 限制**: 不支持 Command Line Tools 单独运行，必须安装完整 Xcode；CI 中通过 `set +e` 捕获错误并打印摘要。
- **Swift 6 严格模式**: Package.swift 对 KanameCore 目标显式启用 `.swiftLanguageMode(.v6)` 与 `StrictConcurrency` 实验特性，确保核心库在 Swift 6 模式下编译。
- **xcodebuild 失败自动降级**: 当 `xcodebuild` 因 macOS 27.3 下 `sandbox-exec` 报 "Operation not permitted" 失败时，脚本自动切换至 `scripts/build_swiftc.sh`（arm64-only，不走 plugin server），并将结果复制回 `$DERIVED/Build/Products/Release/Kaname.app`，使下游签名与打包步骤逻辑不变。