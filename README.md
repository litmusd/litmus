# Litmus Workspace

本目录是 **Litmus** 多智能体 Minecraft 协作系统的总工作区，包含各子仓库以及本地参考文档。

## 文档查阅

项目的设计与技术文档主要维护在 **Outline**（<https://docs.tryst.online>）中，建议优先前往以下集合查阅最新内容：

- **litmus设计文档**：系统设计、架构决策与功能规划（<https://docs.tryst.online/collection/litmus-she-ji-wen-dang-sbRZbn22NE>）
- **litmus技术文档**：实现细节、接口约定与技术参考（<https://docs.tryst.online/collection/litmus-ji-shu-wen-dang-PbNXlUkeQf>）

如果当前环境已配置 `outline` MCP 服务，也可以直接通过 Outline 查询对应集合与文档内容。

工作区根目录同时也保留了部分本地架构与设计稿（如 `architecture_plan.md`、`rust_vision_nav_design.md`、`base_structure.md`）。若本地文档与 Outline 文档存在差异，请以双方核对后的最新结论为准。

## 仓库结构

- `litmus-mods`：Minecraft 服务端 Fabric 模组仓库，包含 `litmus-server`（嵌入式 IPC、鉴权、世界同步与 Carpet 假人控制）及规划中的独立玩法模组。
- `litmus-engine`：Rust 感知、导航与执行引擎，通过二进制 IPC 与 `litmus-server` 通信。
- `litmus-controller`：Go（Gin）控制层，面向 `litmus-engine` 提供调度与控制接口。
- `litmus-proto`：各服务共享的 Protobuf 协议定义仓库。
