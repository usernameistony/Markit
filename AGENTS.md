# Repository Agent Instructions

本文件是仓库级常驻规则，适用于 Codex 与支持 `AGENTS.md` 的编码 Agent。保持简短；详细工作方法见 ai-dev-workflow skill。

## Always follow

1. 开始前检查适用规则、项目入口文档、当前 Git 状态和相关实现；不得覆盖用户已有未提交修改。
2. 先定位再深入读取，只查看与当前任务相关的代码/测试/文档；避免重复输出完整文件、日志或历史总结。
3. 小任务直接执行；多文件/高风险任务先只读调查和规划。规划应包含目标、范围、依赖、文件边界、验收条件和验证命令。
4. 只有在任务独立、可并行、可隔离上下文或需要独立审查时才使用 Subagent。每个子任务必须有明确目标、读写范围、交付格式和验收条件；避免多个 Agent 同时修改同一文件。
5. 优先选择满足需求的最小充分改动；避免无关重构、重复抽象和无必要依赖。
6. 每阶段运行相称的验证；根据改动风险选择定向测试、Lint、类型检查、构建或集成测试。不得声称运行过未实际执行的检查。
7. 检查最终 diff，说明完成内容、主要文件、实际验证结果和未解决风险。
8. 未经授权，不执行破坏性操作，不覆盖用户文件，不提交、推送或部署。
9. 只有真正阻塞实施的歧义才提问；低风险缺省按合理假设继续，并注明假设。
10. 动手前读 `DECISIONS.md` 中与本任务相关的有效决策。新要求与有效决策冲突时，先停下说明冲突的编号和内容，等用户确认后再做，不要直接执行。
11. 用户在对话中做出新决定（范围、选型、数据格式、命名、发布等）时，在同一任务里追加到 `DECISIONS.md`；推翻旧决策时，旧行的“决定”加删除线，状态改为“被 D-xxx 取代”。只记用户确认过的，不把自己的建议记成决策。
12. 计划和最终汇报里写一行“相关决策”：查过哪些编号，新增或修改了哪些；没有就写“无”。

## Project docs

- `README.md`：是什么、怎么跑。
- `SPEC.md`：现在是什么样（只写当前有效的事实）。
- `PROJECT_PLAN.md`：接下来做什么、待定事项。
- `DECISIONS.md`：为什么这样做（编号决策，只追加）。

同一件事只在一个文件里写全，其他地方放链接。格式见 ai-dev-workflow skill 第 2 节。

## When to read the skill

- 新项目启动时：按 ai-dev-workflow skill 完成初始化和启动调查。
- 复杂任务、跨模块变更、高风险改动或需要多 Agent 协作时：阅读相关章节（规划、Subagent、验证、上下文管理）。
- 简单、低风险任务：无需每轮重新读取 skill。

## Project facts

- 100% 原生 macOS App（SwiftUI + AppKit + `apple/swift-markdown`），不嵌 WebView、不跑 JS 引擎。设计和现状见 `SPEC.md`。
- `MDPreview.xcodeproj` 由 `project.yml` 用 XcodeGen 生成。
- 内部资料放在被 git 忽略的 `internal/`，不写进公开文件；不适合公开的决定也写在那里。仓库是公开的（见 D-003、D-004）。
- 签名、归档和上传要在用户自己的终端里跑。

## Project-specific commands

```bash
swift test                     # 核心单测；仓库在 iCloud 目录时加 --scratch-path 指到别处
xcodegen generate              # 生成 MDPreview.xcodeproj（改了 project.yml 后必须重跑）
./package_app.sh               # 打本地 DMG
./archive_app_store.sh         # 归档并导出 App Store 包；--upload 直接上传
```

完整说明见 `SPEC.md` 第 7 节。
