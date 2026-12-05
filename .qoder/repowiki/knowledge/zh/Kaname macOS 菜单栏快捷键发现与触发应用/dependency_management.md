## 1. 使用的系统与方式

仓库采用 **Swift Package Manager (SPM)** 作为唯一的第三方依赖声明入口，`Package.swift`（swift-tools-version: 6.0）描述包元数据；同时通过 `Kaname.xcodeproj/project.pbxproj` 由 Xcode 直接编译主应用。纯 Swift 核心库位于 `Kaname/Core/Pure`，被 SPM 暴露为名为 `KanameCore` 的 library product，测试 target `KanameCoreTests` 通过 SPM dependency 引入它。

仓库中未发现任何其它语言/生态的依赖清单文件：无 `go.mod`、`package.json`、`Gemfile`、`requirements.txt`、`Cargo.toml`、`Podfile`、`Cartfile`、`.gitmodules`、`Pods/`、`vendor/` 等目录或文件。

## 2. 关键文件

- `Package.swift` — SPM 包定义，声明 platform `.macOS(.v14)`、product `KanameCore`（library，指向 target `KanameCore`）、target `KanameCore`（path: `Kaname/Core/Pure`）与 test target。
- `Kaname.xcodeproj/project.pbxproj` — Xcode 工程文件，负责构建 macOS App 目标（菜单栏应用），其依赖（如系统框架、AppKit、Foundation）由 Xcode 项目本身管理，未以 SPM 形式声明。
- `.github/workflows/ci.yml` — GitHub Actions CI，在 `macos-15`（Xcode 16.4 / Swift 6.1，即 oldest supported toolchain）与 `macos-26`（newest stable）两个 runner 上并行执行 Debug/Release 构建、`swift test` 以及 DMG 打包校验。
- `scripts/build_release.sh` / `scripts/setup_signing.sh` / `scripts/stamp_commit.sh` — 发布/签名脚本，未见对第三方依赖解析器的调用。
- `Distribution/kaname.rb` — Homebrew Cask 配方，用于分发已构建好的二进制应用，不声明源码依赖。

## 3. 架构与约定

- **单一纯 Swift 层**：所有可移植的领域逻辑集中在 `Kaname/Core/Pure`，并通过 SPM 暴露为独立 framework/library，使单元测试 (`Tests/KanameCoreTests`) 无需链接 AppKit/iOS 运行时即可运行。
- **无外部三方库**：SPM manifest 中 `targets` 数组下的每个 target 均没有 `dependencies:` 字段，说明该仓库在构建期不引入任何第三方 Swift 包。
- **Xcode 工程承担平台依赖**：主 App 通过 Xcode project 直接引用系统框架（AppKit、Foundation、Carbon 等），与 SPM 管理的 Core 库解耦。
- **版本约束**：SPM 仅要求 `swift-tools-version: 6.0` 和最低平台 `.macOS(.v14)`；纯层启用了 `.swiftLanguageMode(.v6)` 与 `.enableExperimentalFeature("StrictConcurrency")`，将 Swift 6 并发严格模式作为强制约束。
- **CI 工具链矩阵**：CI 故意跨 `macos-15`（oldest supported toolchain）与 `macos-26`（newest stable）两个 runner 并行构建，以便捕获仅影响某一 toolchain 版本的回归（例如 v2.2.0 的 event-mask type-check timeout 与 actor-isolation warnings）。

## 4. 约定与约束

- **规则（由实现强制）**：纯 Swift 代码必须放在 `Kaname/Core/Pure` 下才能被 `KanameCore` target 编译；若在其中引入非 Sendable 类型，会在 SPM 构建阶段因 `StrictConcurrency` 报错，早于 tap 回调路径——这是 SPM 构建系统层面的硬性约束。
- **规则（由工具链强制）**：开发环境需安装支持 swift-tools-version 6.0 的 Swift toolchain（即 Swift 6+）。
- **规则（由 CI 强制）**：`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` 在 Debug 与 Release 两条构建管线中启用；纯代码行覆盖率低于 70% 时 CI job 失败（`if ! python3 -c '... >= 70 else 1' "$TOTAL"`）。
- **约定（观察到的模式）**：仓库不使用任何第三方 Swift 包管理器扩展（如 Mint、Tuist、Bazel），也不存在私有源、`Package.resolved`、`GOPRIVATE`、`.npmrc` 等配置；所有依赖均为 Apple 平台 SDK 自带的系统框架。
- **分发约定**：最终产物通过 Homebrew Cask (`Distribution/kaname.rb`) 提供，Cask 只消费预编译的 `.app`，不在安装时拉取源码依赖。

## 结论

该仓库是一个零第三方依赖的 macOS 原生 Swift 应用，依赖管理仅体现为 SPM 的 `Package.swift` 与 Xcode project 两个元数据载体；不存在 vendoring、私有 registry、lockfile 或跨语言依赖管理场景。