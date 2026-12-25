# Litmus Workspace

本目录是 **Litmus** 多智能体 Minecraft 协作系统的总工作区，包含各子仓库以及工作区管理脚本。

## 文档查阅

项目的设计文档、技术架构文档与参考资料统一维护在 **Outline**（<https://docs.tryst.online>）中，可前往以下集合查阅：

- **litmus设计文档**：世界观、基地设定、职业与交互设计（<https://docs.tryst.online/collection/litmus-she-ji-wen-dang-sbRZbn22NE>）
- **litmus技术文档**：总体技术架构、感知与寻路引擎设计、需求文档、模组选型与版本参考（<https://docs.tryst.online/collection/litmus-ji-shu-wen-dang-PbNXlUkeQf>）

如果当前环境已配置 `outline` MCP 服务，也可以直接通过 Outline 查询对应集合与文档内容。各子仓库内部的开发说明与阶段性记录则保留在对应仓库的 `README.md` 或 `docs/` 下。

## 仓库结构

- `litmus-mods`：Minecraft 服务端 Fabric 模组仓库，包含 `litmus-server`（嵌入式 IPC、鉴权、世界同步与 Carpet 假人控制）及规划中的独立玩法模组。
- `litmus-engine`：Rust 感知、导航与执行引擎，通过二进制 IPC 与 `litmus-server` 通信。
- `litmus-controller`：Go（Gin）控制层，面向 `litmus-engine` 提供调度与控制接口。
- `litmus-proto`：各服务共享的 Protobuf 协议定义仓库。
