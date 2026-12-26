# Litmus Workspace

本仓库用于集成 **Litmus** 的三个独立项目，不是它们的构建依赖。只想编写 Minecraft 客户端、使用 Rust 寻路库或连接现有引擎时，单独下载相应项目即可。每个项目均有自己的 README、测试、协议文件及发布流程，无需 Git 子模块。

## 文档查阅

项目的设计文档、技术架构文档与参考资料统一维护在 **Outline**（<https://docs.tryst.online>）中，可前往以下集合查阅：

- **litmus设计文档**：世界观、基地设定、职业与交互设计（<https://docs.tryst.online/collection/litmus-she-ji-wen-dang-sbRZbn22NE>）
- **litmus技术文档**：总体技术架构、感知与寻路引擎设计、需求文档、模组选型与版本参考（<https://docs.tryst.online/collection/litmus-ji-shu-wen-dang-PbNXlUkeQf>）

如果当前环境已配置 `outline` MCP 服务，也可以直接通过 Outline 查询对应集合与文档内容。各子仓库内部的开发说明与阶段性记录则保留在对应仓库的 `README.md` 或 `docs/` 下。

## 仓库结构

| 项目 | 独立用途 | 维护的接口 |
| --- | --- | --- |
| `litmus-server` | Minecraft 1.19.4 Fabric 服务端桥接；可直接使用 Python CLI | Server v1：`proto/litmus/server/v1/server.proto` 和 `docs/protocol.md` |
| `litmus-engine` | Rust 感知、导航与执行库；也可作为独立进程运行 | Engine v1：`proto/litmus/engine/v1/engine.proto` 和 `docs/protocol.md` |
| `litmus-controller` | Go 客户端和 HTTP/SSE 网关 | HTTP v1：`docs/openapi.yaml` |

`litmus-proto` 仅保留历史版本。修改协议时先在维护方仓库提交，使用方再按各自的 `proto/README.md` 手动更新副本、来源版本及绑定。协议版本与项目发布版本分开管理。不要复用已删除的字段编号；不兼容的修改须升级接口版本。

## 可选的全栈验证

仅在使用本仓库脚本时，才需把项目放在上述同名子目录。`./scripts/integration-test.sh` 比较两对协议副本，不会拉取或覆盖文件。副本不同不一定表示不兼容，需人工核对版本。

1. 在私有目录中为服务端和引擎分别选择不同的 Unix 套接字路径。准备三个不同的非空令牌，分别供服务端、引擎控制接口和 HTTP API 使用。不要将令牌写入仓库。
2. 从 `litmus-server` 启动已配置 Fabric API、Carpet 和共享内存的服务端，设置 `LITMUS_SOCKET_PATH` 和 `LITMUS_AUTH_TOKEN`。仅使用可丢弃的测试世界。
3. 在 `litmus-engine` 使用相同的服务端路径和令牌，另设 `LITMUS_ENGINE_SOCKET`、`LITMUS_CONTROLLER_TOKEN`。运行 `cargo run --locked --release --bin litmus-engine -- --socket "$LITMUS_SOCKET_PATH" --controller-socket "$LITMUS_ENGINE_SOCKET"`。等到显示已连接的机器人数量。每个套接字仅允许一个控制客户端。
4. 在 `litmus-controller` 只需引擎路径、控制令牌和 `LITMUS_API_TOKEN`，运行 `go run ./cmd/litmus-controller`。回到工作区根目录，用 HTTP 令牌运行 `./scripts/integration-test.sh --live`。该脚本通过 Python 3 对本机 8080 端口（可设置 `LITMUS_TEST_PORT`）检查健康状态、鉴权、引擎和机器人列表，不修改世界。

验证记录见 [独立化迁移说明](docs/standalone.md)。`./a.sh sync` 会对工作区及已检出的三个项目执行 Git 同步并**推送**到 `origin`，可能触发公开镜像；不是测试命令。
