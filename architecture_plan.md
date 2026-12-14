# Minecraft 多智能体协作系统（Litmus）技术架构与实施规划（v2.0）

> [!NOTE]
> 本文档为 **v2.0 定稿架构**，面向 **纯 Linux 平台**，采用 **MC Fabric 服务端（Carpet 原生假人 + 4 个独立可复用 Mod） + 去 Azalea 纯净 Rust 感知执行引擎 + Go (Gin + Eino) 多 Agent 大脑** 的三进程架构，全链路统一采用 **Binary UDS / TCP 双模 + Protobuf** 通信，彻底解耦 MC 版本与网络协议。

---

## 1. 核心目标与设计哲学

系统面向玩家日常生存与大型基地建设，支持动态调配 32+ Minecraft 角色协同工作，覆盖三大模式与自治基地闭环：
- **建筑模式**：按图纸（`.litematic` / `.schem`）或自然语言描述组队施工（建造+物资调度 / 采集 / 外围围栏与防怪安保）。
- **守护模式**：24 小时常驻自动化运转（专职种地、搬运整理、无线电中继维护、基地尸潮防御），发现物资紧缺自动上报中心 AI 调度补货。
- **陪伴模式**：跟随玩家长途探险（翻越大地形山脉、背包负重、潜行铺路搭桥、风筝打怪护航、协同搭乘列车/飞艇）。

架构遵循四条核心铁律：
1. **纯视觉 + 战争迷雾**：虽然区块快照通过共享通道同步到 Rust 内存镜像，但每个 Bot 只能通过 `120×60` 视锥射线与光照规则获取可见信息，寻路仅基于个人战争迷雾体素记忆，绝不透视作弊。
2. **快慢系统彻底解耦**：`<50ms` 的求生反射、20Hz 战斗/搭桥微操、局部寻路 100% 下沉到 Rust；Go 大脑只通过低频事件驱动处理策略、分工与长远规划。
3. **MC 版本与协议彻底解耦**：放弃 Azalea 原版协议模拟，改用 **Fabric Carpet 原生假人 + 统一 Binary UDS/TCP 协议**。Rust 引擎与 Go 大脑对 MC 版本和第三方 Mod 列表 **100% 无感**，可自由运行在 **1.20.1 黄金重型 Mod LTS** 或平滑切换至 **1.21.x**。
4. **进程隔离与热迭代**：MC 服务端、Rust 引擎、Go 大脑三进程独立部署、物理核隔离；Go 重启热更新完全不掉假人；自研 Mod 按功能拆分为独立可复用组件，互不强耦合。

---

## 2. 整体系统架构

```mermaid
flowchart TD
    subgraph MCServer["MC Fabric 服务端 (首推 1.20.1 LTS / JDK 21 分代 ZGC, 4 物理核)"]
        Carpet["Fabric Carpet<br/>原生假人 EntityPlayerMPFake + ActionPack"]
        Bridge["① litmus-server (独立可复用)<br/>Auth 鉴权 + 共享世界增量同步 + 20Hz 假人驱动 + UDS/TCP"]

        subgraph CustomMods["自研可复用玩法 Mod（互相解耦，零强依赖 Bridge）"]
            Vitality["② litmus-vitality<br/>精力条 / 职业倍率 / 白天睡觉 / 专属工具"]
            Radio["③ litmus-radio<br/>局部范围聊天 / 无线电台与信号塔"]
            Siege["④ litmus-siege<br/>可控尸潮导演 / 僵尸破块 AI"]
        end

        subgraph ThirdParty["第三方成熟 Mod 生态"]
            Perf["性能: Lithium / FerriteCore / Krypton / C2ME / VMP / ScalableLux / ServerCore / Spark / Chunky"]
            Content["内容: Terralith + Tectonic / Create(或Linkart) / Valkyrien Skies 2 + Eureka!"]
        end

        Vitality -.->|"可选 Event/SPI"| Bridge
        Radio -.->|"可选 Event/SPI"| Bridge
        Siege -.->|"可选 Event/SPI"| Bridge
        Bridge <--> Carpet
    end

    subgraph RustEngine["Rust 感知与微操引擎 (已去 Azalea，MC 版本无关)"]
        Mirror["共享世界内存镜像<br/>ChunkSection + 光照 + 1B语义掩码 + VS2船体矩阵"]
        Vision["纯视觉引擎 (Rayon)<br/>120×60 DDA射线 + 2D RLE 并查集聚类"]
        FogMap["个人战争迷雾体素图 (3D环形缓冲)<br/>+ 局部 Frontier A* 寻路"]
        Reflex["0ms 确定性反射层<br/>苦力怕 / 岩浆 / 跌落 / 进食 / 精力护栏"]
        Micro["20Hz 宏技能微操状态机<br/>战斗风筝 / 潜行搭桥 / 容器合成 / VS2甲板坐标"]
    end

    subgraph GoBrain["Go 后端与多 Agent 大脑 (MC 版本无关, Gin + Eino)"]
        Coord["L1 中心调度器 Coordinator<br/>Bot注册表 / 仓库账本 / 建筑DAG / 尸潮安保调度"]
        BotLoop["L2 单 Bot 协程池<br/>防抖合并 + 三大模式(含Resting) + Eino Graph"]
        LLMRouter["LLM 路由与并发限流<br/>快模型(跋涉/异常) + 强模型(拆解/调度)"]
        WebUI["Gin HTTP / WebSocket 控制台<br/>实时视觉监控 / 战争迷雾小地图 / 图纸上传"]
        PG[("PostgreSQL (+ pgvector)<br/>仓库账本 / 任务DAG / 长期记忆")]
        Redis[("Redis<br/>实时状态快照 / 500ms防抖 / 热缓存")]
    end

    Bridge <-->|"Binary UDS / TCP #1 (unix:// 或 tcp://:25575)<br/>下行: 共享区块增量/1B语义/实体/精力 | 上行: 20Hz动作帧"| Mirror
    Mirror --> Vision
    Vision -->|"写入已探索体素"| FogMap
    Vision -->|"结构化危险信号"| Reflex
    FogMap --> Micro
    Reflex -->|"抢占控制权"| Bridge
    Micro -->|"20Hz 动作控制"| Bridge

    RustEngine <-->|"Binary UDS / TCP #2 (unix:// 或 tcp://:25576)<br/>视觉摘要 / 精力与电台事件 / 高层任务"| GoBrain
    Coord <--> BotLoop
    BotLoop <--> LLMRouter
    Coord <--> PG
    BotLoop <--> Redis
    WebUI <--> Redis
    WebUI <--> Coord
```

---

## 3. 多仓库（Multi-Repo）架构与目录结构

系统拆分为 **3 个独立 Git 仓库**（`litmus-mods`、`litmus-rust`、`litmus-go`），彻底解耦构建工具链与发布周期；跨端共享的 Protobuf 协议定义通过独立 `litmus-proto` 仓库（Git Submodule / 版本化 Schema 同步）或各仓库内 `proto/` 同步维护：

```text
# 仓库 1: litmus-mods（Java + Gradle KTS 多模块项目）
litmus-mods/
├── AGENTS.md
├── gradle/libs.versions.toml           # 集中管理 MC/Loom/Protobuf 版本（开发期 1.19.x，设计上不锁版本）
├── litmus-server/                      # ① 通用外部引擎 UDS/TCP 桥 + Auth 鉴权 + Carpet 假人驱动 + VS2 矩阵同步
│   ├── core/                           # [纯Java, 版本无关] Auth 校验 / Protobuf 编解码 / UDS·TCP 帧协议 / SPI
│   └── fabric/                         # [薄适配层] Fabric 1.19.x+ 适配（Carpet 假人 / 区块镜像 / 1B 语义 / 容器点击）
├── litmus-vitality/                    # ② 精力条 + 职业消耗倍率 + 白天睡觉 + 专属工具（core/ + fabric/）
├── litmus-radio/                       # ③ 局部范围聊天 + 无线电台/信号中继塔方块（core/ + fabric/）
└── litmus-siege/                       # ④ 轻量可控尸潮导演 + 僵尸破块 AI（core/ + fabric/）

# 仓库 2: litmus-rust（Rust 感知、寻路与微操引擎，无 Azalea，MC 版本无关）
litmus-rust/
├── Cargo.toml                          # tokio, rayon, prost, bytes, lz4_flex, dashmap
├── proto/                              # 同步自 litmus-proto（wire_spec.md, mc_rust.proto, rust_go.proto）
└── src/
    ├── main.rs                         # 启动双模传输客户端（UDS/TCP）与重连循环
    ├── ipc/
    │   ├── transport.rs                # 统一 AsyncRead/AsyncWrite 封装（unix:// 与 tcp:// + Token 鉴权）
    │   ├── mc_client.rs                # 对接 litmus-server（接收世界增量、发送 20Hz 控制帧）
    │   └── go_client.rs                # 对接 litmus-go（上报视觉摘要、接收高层目标）
    ├── world/
    │   ├── mirror.rs                   # 共享世界内存镜像（ChunkSection + 光照 + 1B BlockSemantics 表）
    │   └── ship_frame.rs               # [进阶] VS2 船体 4x4 变换矩阵与甲板局部坐标系
    ├── vision/
    │   ├── raycast.rs                  # 3D Amanatides-Woo DDA 稀疏射线投射
    │   ├── cluster.rs                  # 2D 视网膜 RLE 扫描线并查集聚类 + 几何打标
    │   ├── sector.rs                   # 5 方位扇区通行轮廓压缩
    │   └── fog_of_war.rs               # 单 Bot 私有 3D 环形缓冲战争迷雾
    ├── reflex/
    │   └── survival.rs                 # 0ms 反射层（苦力怕/岩浆/悬崖/溺水/进食/精力过低保护）
    └── skills/
        ├── nav.rs                      # 基于战争迷雾的局部 Frontier A* 寻路
        ├── combat.rs                   # 20Hz 战斗微操（冷却跳劈/风筝/举盾）
        ├── builder.rs                  # 潜行搭桥 / 方块放置 / 挖掘
        └── container.rs                # 箱子存取 / 工作台合成（直发服务端槽位点击指令）

# 仓库 3: litmus-go（Go 业务后端与多 Agent 编排大脑，MC 版本无关）
litmus-go/
├── go.mod                              # gin, cloudwego/eino, pgx/v5, go-redis/v9, protobuf
├── proto/                              # 同步自 litmus-proto（wire_spec.md, rust_go.proto）
└── internal/
    ├── ipc/                            # UDS/TCP 双模 Server + 二进制帧编解码 + 断线状态恢复
    ├── coordinator/                    # L1 中心调度器（工种分配、缺货补给、建筑DAG、尸潮防御）
    ├── bot/                            # L2 单 Bot 协程、Redis防抖、三大模式 + Resting 休整状态
    ├── graph/                          # Eino compose.Graph（长途跋涉/异常恢复/拆解图）
    ├── llm/                            # 大小模型路由 + 优先级并发限流队列
    ├── schematic/                      # .litematic / .schem 图纸解析与切片
    ├── store/                          # PostgreSQL (+pgvector) 持久化 & Redis 热状态缓存
    └── web/                            # Gin REST API + WS 实时视觉/小地图推送
```

---

## 4. 各部分职责与技术选型详解

### 4.1 Minecraft 服务端与模块化 Mod 生态
- **底座选型**：**Fabric 1.20.1（黄金重型 Mod LTS，未来可平滑迁 1.21.x）** + **JDK 21（分代 ZGC：`-XX:+UseZGC -XX:+ZGenerational -Xmx8G`）**，`online-mode=false`。
- **假人底座**：**`Fabric Carpet`**（MIT 开源，全版本持续维护）。通过 `EntityPlayerMPFake` 在服务端原生生成假人（零 TCP 端口占用、100% 物理与 Mod 兼容），通过 `EntityPlayerActionPack` 接收 20Hz 移动/视角/攻防指令，通过 `currentScreenHandler.onSlotClick()` 直接执行箱子存取与合成。
- **4 个独立可复用自研 Mod（零强耦合设计）**：
  1. **`litmus-server`**（原 `litmus-bridge`，依赖 `fabric-carpet`）：通用 MC ↔ 外部引擎高速桥接与鉴权服务端。将 32 个假人所在区域的区块/光照/实体合并为 **1 份共享增量流**推送给 Rust，校验连接 Token，并导出所有 Mod 方块的 **1 字节 `BlockSemantics` 语义掩码**（`is_opaque / is_solid / is_walkable / is_climbable / is_fluid / is_hazard`），让外部视觉和寻路自动适配任何 Mod 方块。
  2. **`litmus-vitality`**（零强依赖）：精力条（干活消耗、进食/睡觉恢复、不足仅拒绝工作不魔改物理）、职业饱食度/工具耐久消耗倍率、专属职业工具、允许白天睡觉（仅回精力不跳过夜晚）。
  3. **`litmus-radio`**（零强依赖）：默认聊天距离限制（半径 $R$）+ 无线电台/信号中继塔方块，支持调频跨区通信。
  4. **`litmus-siege`**（零强依赖，可选用 `The Hordes + Enhanced AI` 替代）：可控尸潮波次导演（带并发上限防卡服）+ 带方块白名单的僵尸破块 AI。
  - **解耦机制**：`vitality / radio / siege` 均不依赖 `litmus-server`，其他服主可单独安装使用；`litmus-server` 启动时通过 `FabricLoader.isModLoaded(...)` 自动发现并挂接事件，将精力、无线电消息、尸潮预警透传给外部引擎。
  - **多版本策略**：每个 Mod 内部采用 `core`（纯 Java 逻辑，版本无关）+ `fabric`（薄适配层）分离，先在 `1.19.x` 验证并保持架构不锁版本，后续可平滑迁往 `1.20.1` / `1.21.x` 或按需接入 Stonecutter 多版本构建。
- **第三方成熟 Mod 套件**：
  - **性能优化（纯服务端）**：`Lithium` + `FerriteCore` + `Krypton` + `C2ME` + `VMP`（高并发玩家追踪优化）+ `ScalableLux` + `ServerCore` + `Spark`（Profiler）+ `Chunky`（开服区块预生成）。
  - **内容扩展**：`Terralith + Tectonic`（宏大复杂地形）、`Create (Fabric)` 或 `Linkart`（动力列车/铁路）、`Valkyrien Skies 2 + Eureka!`（大型物理船舶/飞艇）。

---

### 4.2 统一二进制通信协议（UDS / TCP 双模 + Protobuf）
全链路（`MC ↔ Rust` 与 `Rust ↔ Go`）共用同一套轻量帧协议，**通过 URI 自由切换传输层**：
- **同机生产**：`unix:///run/litmus/mc-rust.sock`（零端口占用、零拷贝级延迟 `< 0.03ms`，关闭压缩）。
- **跨机部署 / 开发联调**：`tcp://<host>:25575`（强制开启 `TCP_NODELAY = true`、首包 `Hello` 校验共享 `auth_token`、对大体积 `ChunkSection` 区块帧可选开启 **LZ4** 压缩）。
- **统一帧格式（9 字节定长头 + Protobuf 载荷，无 gRPC 依赖）**：
  ```text
  +------------+------------+-----------------------+-----------+---------------+------------------------+
  | magic (2B) | version(1B)| flags (1B, bit0=LZ4)  | type (1B) | length (4B LE)| payload (Protobuf/Raw) |
  +------------+------------+-----------------------+-----------+---------------+------------------------+
  ```
- **核心收益**：32 个 Bot 共享 1 条链路，消除原版 MC 协议的 32 倍重复序列化开销，同时让 `cachy-dev` 开发机可直接跨网桥联调 `rocky-prod` 生产测试服。

---

### 4.3 Rust 感知与执行引擎（小脑 + 视觉皮层，MC 版本无关）
- **极简依赖**：彻底移除 `azalea` 与庞大协议栈，仅保留 `tokio`、`rayon`、`prost`、`bytes`、`lz4_flex`、`dashmap`。
- **共享世界镜像**：直接消费 `litmus-server` 推送的区块 Section、光照数组、`1B BlockSemantics` 掩码、动态实体与 VS2 船体矩阵；新装任何 Mod 均无需修改 Rust 代码。
- **纯视觉引擎流水线（单 Bot `< 0.5ms`，详见 [rust_vision_nav_design.md](./rust_vision_nav_design.md)）**：
  1. **稀疏 DDA 射线投射与动态实体分离（~0.2–0.3ms）**：`120×60` 射线 + `9×9` `LocalChunkGrid[81]` 零锁快照 + 空子区块 2-Level 跳跃 + 动态实体视锥过滤与遮挡验证 + 光照 `DARK_VOID` 暗区判定。
  2. **RLE 扫描线并查集聚类（~0.02ms）**：7200 像素压缩为 ~400 条 `Run`（~25 KB 完整落入 L1 Cache），双指针合并 3D AABB 与质心。
  3. **几何打标与扇区压缩（~0.05ms）**：识别地形特征（树/矿脉/岩浆/断崖/建筑/船体 OBB）并压缩 5 方位可通行扇区为 `< 200 tokens` 的 `VisionSummary`。
- **0ms 反射层与 20Hz 微操状态机**：
  - **0ms 反射层**：遇近身苦力怕、脚下岩浆/塌陷、溺水、血量骤降时立即抢占动作并上报 `ReflexAlert`；同步接入 `stamina` 护栏，精力不足时拒绝继续高消耗作业并主动撤出危险区。
  - **战争迷雾局部 A\* 寻路（~0.02–0.05ms）**：每格 4-bit 导航语义按 Y 轴列优先位打包 `[u64; 256]` + `8×8×8`（1 MB）3D 环形缓冲区 + 代际版本号（Generation Counter）+ Weighted A\*（$w=1.25$）+ 4-ary Min-Heap，零堆分配。
  - **20Hz 宏技能微操**：1.9+ 冷却跳劈与风筝、潜行背身搭桥、直发服务端槽位点击完成箱子存取/合成；登船（VS2）后切换至**船体局部坐标系**，复用同一套 A\* 在甲板整数网格内导航。

---

### 4.4 Go 后端与多 Agent 编排大脑（Gin + Eino + PostgreSQL + Redis）
- **核心选型**：Go + **Gin** + **CloudWeGo Eino** + **PostgreSQL (`pgx/v5` + `pgvector`)** + **Redis (`go-redis/v9`)**。
- **存储分工**：
  | 组件 | 存放内容与用途 | 选型理由 |
  | :--- | :--- | :--- |
  | **PostgreSQL** (`+ pgvector`) | 仓库账本、建筑项目 DAG 与施工进度、Bot 职业配置、长期情景/地点记忆（向量检索）、审计日志 | 强事务一致性防多 Bot 并发领料冲突，原生支持语义记忆检索 |
  | **Redis** | 各 Bot 实时状态快照（坐标/血量/饱食度/**精力**/最新视觉摘要）、500ms 防抖锁（`SET NX PX`）、缺货与尸潮实时告警、WebUI Pub/Sub | 内存级高频读写，扛住 32+ Bot 状态刷新不打爆 Postgres |
- **双层编排与新机制联动**：
  1. **L1 中心调度器（Coordinator）**：维护 `BotRegistry`、`BaseLedger`、`ProjectBoard`；派发高体力任务前检查 Redis 精力与工具库存；职业切换时下发指令同步至 `litmus-vitality`；收到 `litmus-siege` 尸潮预警时自动抽调护卫 Bot 集结防线。
  2. **L2 单 Bot 协程与模式状态机**：守护模式纯 Go 确定性状态机（平时 0 LLM 调用），新增 `Resting`（进食/找床白天回精力）状态；长距离跋涉与异地协同通过 `litmus-radio` 无线电频段收发指令，遇复杂地形阻断或异常时唤醒 Eino `compose.Graph`。
  3. **LLM 并发护栏**：全局优先级并发限流队列（玩家对话/遇险/尸潮最高优，盘点/规划低优）。

---

## 5. 分阶段实施规划（Roadmap）

| 阶段 | 核心目标 | 关键开发任务 | 验收标准（DoD） |
| :--- | :--- | :--- | :--- |
| **Phase 1**<br/>假人桥与全链路打通 | 跑通 MC(Carpet) ↔ Rust ↔ Go 的 UDS/TCP 管道 | 1. 搭建 Fabric + Carpet 与性能 Mod 套件<br/>2. 实现 `litmus-server`（Auth 鉴权/Carpet 假人生成/20Hz 动作/区块增量/1B 语义掩码 + UDS/TCP 双模服务端）<br/>3. 跑通 Rust 双模客户端与 Go UDS/TCP Server 自动重连 | Go 发送 `SpawnBot` + `MoveTo`，0ms 生成假人并移动；`cachy-dev` 可用 TCP 跨机直连测试服；重启 Go 假人不掉线 |
| **Phase 2**<br/>纯视觉与 0ms 反射 | 实现拟人化视觉感知与毫秒级保命 | 1. Rust 实现共享世界内存镜像（动态读 1B `BlockSemantics` 掩码）<br/>2. 实现 `120×60` DDA 射线 + RLE 聚类 + 5 扇区压缩<br/>3. 实现 3D 环形缓冲战争迷雾 + 局部 Frontier A\*<br/>4. 实现苦力怕/岩浆/跌落 0ms 反射层 | 单 Bot 视觉 `< 0.5ms`；Gin 控制台实时渲染文字世界与小地图；推 Bot 靠近岩浆或苦力怕自动急停避险 |
| **Phase 3**<br/>微操与精力职业 Mod | 接入 Eino 大脑 + 落地 `litmus-vitality` | 1. 开发独立 Mod `litmus-vitality`（精力条、职业饱食度/耐久倍率、白天睡觉、专属工具）并挂接 Bridge<br/>2. Rust 补齐 20Hz 战斗风筝、潜行搭桥与服务端直连槽位合成<br/>3. 编写 Eino 长距离跋涉 `compose.Graph` + 500ms 防抖 | 单 Bot 仅靠纯视觉翻越 `Terralith+Tectonic` 复杂地形到达 500 格外目标，精力耗尽自动进食或找床休整 |
| **Phase 4**<br/>多 Bot、电台与尸潮 | 落地三大模式 + `litmus-radio` / `litmus-siege` | 1. 开发独立 Mod `litmus-radio`（局部聊天 + 无线电台）与 `litmus-siege`（可控尸潮 + 僵尸破块）<br/>2. Go 实现 L1 Coordinator（`BotRegistry` + `BaseLedger` + `.litematic` 建筑 DAG）<br/>3. 落地陪伴、守护、建筑模式与尸潮自动防御集结 | 建筑分工施工完工；仓库缺货自动补给；无电台超距通信失效、建塔后恢复；尸潮来袭护卫自动布防 |
| **Phase 5**<br/>重型载具与规模压测 | 适配列车/飞艇 + 32 Bot 压测打磨 | 1. 接入 `Create`/`Linkart` 铁路物流与 `Valkyrien Skies 2 + Eureka!` 船体矩阵同步（Rust 甲板局部坐标系）<br/>2. 完善 Gin 监控面板与 4 个 Mod 的 Stonecutter 多版本发布（1.20.1 / 1.21.x）<br/>3. 32 Bot（20 集中 + 12 分散）连续运行压测 | 32 Bot 并发运行 2 小时+，MC 服务端稳住 20 TPS，无卡死、无 Token 异常飙升 |

---

## 6. 关键风险与工程护栏

> [!WARNING]
> **必须提前防范的 4 个核心工程护栏**
> 1. **MC 主线程安全与 0ms 假人生成**：`litmus-server` 的 Netty/Socket UDS/TCP IO 线程严禁直接操作 MC 世界对象，所有动作帧必须入队并在 `START_SERVER_TICK` 由服务端主线程消费；同时通过 Mixin 跳过离线假人的外部 Mojang 皮肤查询，确保 32 假人 0ms 瞬时拉起。
> 2. **视觉事件风暴**：Bot 遇险或视角微晃时可能高频触发状态变化，Go 侧必须按 `bot_id` 做 **500ms 滑动窗口防抖合并**，防止连发重复 LLM 请求。
> 3. **战争迷雾内存膨胀**：长途跋涉数千格后，单 Bot 战争迷雾通过 `8×8×8` 3D 环形缓冲区自动 $O(1)$ 淘汰远处精细体素（仅保留当前周围 128 格精细记忆，远处留粗粒度路标）。
> 4. **UDS/TCP 背压与跨机安全**：Rust 向 Go 推送 `VisionSummary` 采用**最新覆盖（Latest-Value / Conflation）**策略；TCP 模式必须启用 `TCP_NODELAY`、首包 `auth_token` 鉴权，并对大体积区块帧启用 LZ4 压缩。
