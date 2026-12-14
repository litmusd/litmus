# Rust 感知与局部寻路引擎（Vision & Nav）算法与体系结构设计

> 本文档为 [architecture_plan.md](./architecture_plan.md) 第 4.3 节的详细算法与微架构设计规范，覆盖 `litmus-rust/src/vision/` 与 `litmus-rust/src/skills/nav.rs` 的核心数据结构、数学推导与缓存友好实现。
>
> **核心设计原则**：消灭热路径上的 `HashMap`、锁竞争、浮点开销与动态内存分配，全面采用 **定长位寻址数组 + 寄存器位打包 + L1 Cache 友好布局**，将单 Bot 全套感知与局部寻路压到亚毫秒级。

---

## 1. 共享世界镜像数据边界与输入策略（对接 `litmus-server`）

Rust 引擎不再内置 Azalea 协议栈，而是通过 Binary UDS / TCP 从服务端 `litmus-server` 接收**共享世界增量快照**（32 个 Bot 共享一份内存镜像，MC 版本无关），数据分为三类：

| 类别 | 具体数据 | 获取方式 | 用途 |
| :--- | :--- | :--- | :--- |
| **共享世界镜像（Mirror）** | 已加载区块 `ChunkSection` 方块 ID 数组 + `1B BlockSemantics` 动态语义掩码（自动适配所有第三方 Mod 方块）；4-bit 天空光与方块光数组；活跃区实体列表（类型/坐标/速度/碰撞箱）；可选 VS2 船体 `4×4` 变换矩阵 | `litmus-server` 增量推送至 Rust 共享内存，零拷贝直读 | 视觉 DDA 查块、光照暗区判定、实体检测、VS2 甲板导航 |
| **Bot 私有状态与事件** | 坐标/朝向/速度/姿态/血量/饥饿/**精力（Stamina）**/1.9+ 攻击冷却；背包与已打开容器槽位；声音事件（类型与坐标）；受击方向与来源；无线电台消息与尸潮预警 | 每 Tick 私有状态帧（Protobuf） | 精力护栏、战斗微操、听觉/受击 0ms 反射、库存管理 |
| **拟人感知边界（不可作弊）** | 虽然共享镜像存有多 Bot 活跃区块，但单 Bot 严格禁止直接读全图坐标或未打开箱子库存；视觉与寻路仅能消费自身视锥射线结果与个人战争迷雾 | 架构级硬约束 | 保证纯视觉 + 战争迷雾，仓库库存靠 `BaseLedger` 维护 |

### 静态地形 vs 动态实体的混合视觉策略
- **静态地形（方块）**：采用 `120 × 60` 稀疏 3D DDA 射线投射（查 `1B BlockSemantics` 的 `is_opaque` 位，天然兼容任意 Mod 方块并解决 3D 遮挡剔除）。
- **动态实体（怪物/玩家/掉落物/VS2 船体 OBB）**：不依赖稀疏射线网格（避免远处漏掉细小实体），直接遍历共享镜像活跃实体列表 → 视锥与距离过滤 → 从 Bot 眼睛到实体中心发射 **1 条单射线** 验证视线遮挡（Line-of-Sight），耗时 `< 0.05 ms` 且绝不漏怪。

---

## 2. 针孔相机模型与射线方向生成

Minecraft 采用右手坐标系：`+Y` 向上，`yaw = 0°` 朝 `+Z`（南），`pitch = -90°` 朝正上、`+90°` 朝正下。

### 2.1 构造相机正交基 $(\mathbf{F}, \mathbf{R}, \mathbf{U})$
给定 Bot 的弧度视角 `yaw` ($\psi$) 与 `pitch` ($\theta$)：
- 前向量：$\mathbf{F} = (-\sin\psi \cos\theta,\; -\sin\theta,\; \cos\psi \cos\theta)$
- 右向量（解析形式，避免抬头/低头 90° 时叉乘退化）：$\mathbf{R} = (-\cos\psi,\; 0,\; -\sin\psi)$
- 上向量：$\mathbf{U} = \mathbf{R} \times \mathbf{F}$

### 2.2 像素到单位方向向量映射
对 $W \times H$（`120 × 60`）视网膜网格与视场角 $(\text{fov}_x, \text{fov}_y)$（`90° × 60°`），像素 $(i, j)$ 的归一化屏幕坐标为：
$$u = \frac{2(i + 0.5)}{W} - 1, \quad v = 1 - \frac{2(j + 0.5)}{H}$$
对应单位方向向量：
$$D_{i,j} = \text{normalize}\!\Big(\mathbf{F} + u \tan\frac{\text{fov}_x}{2}\,\mathbf{R} + v \tan\frac{\text{fov}_y}{2}\,\mathbf{U}\Big)$$

### 2.3 预计算与 SoA 自动向量化
局部空间下的归一化方向常量在启动时预计算并按 **SoA（Structure of Arrays）** 存储为 `lx[7200], ly[7200], lz[7200]`。每帧只需将常量表左乘 $3 \times 3$ 相机基矩阵 $[\mathbf{R}, \mathbf{U}, \mathbf{F}]$，免去所有 `tan` 与 `sqrt`，在 `-C target-cpu=native` 下由 LLVM 自动向量化为 AVX2 FMA 指令（耗时 `~0.02 ms`）。

---

## 3. 3D Amanatides-Woo DDA 与体系结构优化

### 3.1 算法本质：三条有序等差数列的三路归并
射线 $P(t) = O + t \cdot D$（$\|D\| = 1$）从当前体素进入相邻体素，当且仅当穿过整数网格面 $x = k$、$y = m$ 或 $z = n$。每条轴的交点参数 $t$ 构成严格递增等差数列：
- **步进方向**：`step_x = if dx > 0 { 1 } else { -1 }`
- **公差**（跨 1 格增量）：$t_{\Delta, x} = \frac{1}{|d_x|}$（若 $d_x = 0$ 则为 $+\infty$）
- **首项**（到首个网格面距离）：
  - $d_x > 0$：$t_{\max, x} = \frac{(\lfloor o_x \rfloor + 1) - o_x}{d_x}$
  - $d_x < 0$：$t_{\max, x} = \frac{o_x - \lfloor o_x \rfloor}{-d_x}$

主循环每次取 `min(t_max_x, t_max_y, t_max_z)`，将对应轴坐标 `+ step`、指针 `+ t_delta`，直到命中不透明方块或 `t > max_dist`。时间复杂度严格 $O(L)$（$L$ 为视距），不重不漏访问每个穿过的体素。

---

### 3.2 优化一：`LocalChunkGrid` + 射线内 Section 指针缓存

Minecraft 1.18+ 主世界（`y ∈ [-64, 319]`，1.20.1 / 1.21.x 一致）中，每个 `16 × 384 × 16` 的 Chunk 垂直切分为 **24 个 `16 × 16 × 16` 的 Section**（`min_section_y = -4`）。直接调用 `world.get_block_state` 会在每帧产生 ~14.4 万次全局 `HashMap` 查找与锁竞争。

#### 第 1 级：帧级 `9 × 9` 本地区块快照
最大视距 64 格对应半径 $R = \lceil 64 / 16 \rceil = 4$ 个区块，可达范围严格落在 Bot 所在区块 `(cx0, cz0) = (bot_x >> 4, bot_z >> 4)` 周围的 `9 × 9 = 81` 个区块内：
- 扫描前**仅获取一次世界读锁**，将 81 个区块引用拷贝至栈上数组 `chunks: [Option<&Chunk>; 81]`，起点为 `cx_min = (bot_x >> 4) - 4`、`cz_min = (bot_z >> 4) - 4`。
- 任意 Section `(sx, sy, sz)` 寻址退化为纯算术下标（零锁、零哈希）：
  ```rust
  let lx = (sx - cx_min) as u32;
  let lz = (sz - cz_min) as u32;
  let sec_idx = (sy - min_section_y) as u32; // 主世界 min_section_y = -4
  if lx >= 9 || lz >= 9 || sec_idx >= 24 { return None; }
  let sec = &chunks[(lz * 9 + lx) as usize]?.sections[sec_idx as usize];
  ```

#### 第 2 级：射线内 Section 指针缓存 + `PalettedContainer` 位解包
在单条射线循环内缓存 `(cur_sx, cur_sy, cur_sz)` 与 `cur_sec: Option<&Section>`：
- **Fast Path（概率 15/16 ≈ 93.75%）**：步进后 `(x >> 4) == cur_sx`（未跨 Section 边界），直接用位掩码算 Section 内局部下标：
  ```rust
  let local_idx = ((y & 15) << 8) | ((z & 15) << 4) | (x & 15); // 负数补码同样成立
  ```
  随后直接对 `cur_sec` 的 `PalettedContainer` 解包（MC 1.16+ 条目不跨 `u64` 边界，`per_u64 = 64 / b`）：
  - `SingleValue` 模式：直接返回 `palette[0]`；
  - 位压缩模式：`pal_idx = (data[local_idx / per_u64] >> ((local_idx % per_u64) * b)) & ((1 << b) - 1)`，查 `palette[pal_idx]`。
- **Slow Path（概率 1/16 ≈ 6.25%）**：跨界时才查一次 `LocalChunkGrid` 更新 `cur_sec`。

---

### 3.3 优化二：空子区块跳过（2-Level / Hierarchical DDA）

每个 `Section` 维护 `block_count: u16`（非空气方块数）。当射线进入 `block_count == 0` 的全空 Section `(sx, sy, sz)` 时，$O(1)$ 算出射线穿出该 `16 × 16 × 16` 盒子的精确参数：
1. 三轴出口面参数（以 X 为例）：
   - $d_x > 0$：出口面 `ex = (sx + 1) * 16`，$t_{\text{exit}, x} = \frac{\text{ex} - o_x}{d_x}$
   - $d_x < 0$：出口面 `ex = sx * 16`，$t_{\text{exit}, x} = \frac{o_x - \text{ex}}{-d_x}$
2. 取 $t_{\text{exit}} = \min(t_{\text{exit}, x},\; t_{\text{exit}, y},\; t_{\text{exit}, z})$。若 $t_{\text{exit}} > \text{max\_dist}$，直接返回 `None`。
3. **无浮点漂移落点更新**（假设 X 面先穿出）：
   - 穿出轴给精确整数：`x = if step_x > 0 { (sx + 1) * 16 } else { sx * 16 - 1 }`
   - 另两轴用射线方程算并 **clamp 到当前 Section 范围内**（防止盒子棱角处因浮点误差多跳 1 格）：
     ```rust
     y = ((oy + t_exit * dy).floor() as i32).clamp(sy * 16, sy * 16 + 15);
     z = ((oz + t_exit * dz).floor() as i32).clamp(sz * 16, sz * 16 + 15);
     ```
   - 从新 `(x, y, z)` 重算 `t_max_x, t_max_y, t_max_z` 继续循环。1 步替代原 16~27 步，数学轨迹与逐格 DDA 完全等价。

---

## 4. 2D 视网膜聚类：RLE 扫描线并查集（`cluster.rs`）

DDA 产出 `HitGrid[60][120]`（7200 像素，每像素含 `class, dist, pos`）。直接对 7200 像素做并查集已足够快，但通过 **扫描线游程编码（RLE）** 可将并查集节点数再压缩 **15~20 倍**。

### 4.1 合并条件
相邻像素 `a`、`b` 可合并当且仅当：
1. 语义大类相同：`a.class == b.class`（跳过 `SKY`）
2. 深度连续：`|a.dist - b.dist| < max(2.5, 0.1 * min(a.dist, b.dist))`（防止 3 格近墙与 30 格远山在 2D 画面上粘连）

### 4.2 三阶段执行流程
```rust
struct Run {
    x0: u16, x1: u16,     // 本行闭区间 [x0, x1]，pixel_count = x1 - x0 + 1
    class: u8,
    min_dist: f32,
    aabb_min: [i32; 3],
    aabb_max: [i32; 3],
    sum_pos: [i64; 3],    // 坐标累加器，最终除以 pixel_count 得 3D 质心
}
```
1. **阶段 1：逐行 RLE 压缩（$O(W \cdot H)$ 顺序扫描）**
   - 扫描每行 `i = 0..120`，将连续满足合并条件的水平像素压缩为一条 `Run`，顺手累加 `min_dist / aabb / sum_pos`。
   - 记录每行在 `runs` 中的下标区间 `row_range[j] = (start, end)`。7200 像素通常压缩为 **~300–500 条 `Run`**。
2. **阶段 2：相邻行双指针重叠归并（$O(R)$）**
   - 同行 `Run` 按 `[x0, x1]` 严格有序且互不相交。对第 `j-1` 行（指针 `p`）和第 `j` 行（指针 `q`）做双指针扫描：
     - 若区间重叠（`p.x0 <= q.x1 && q.x0 <= p.x1`）且 `p.class == q.class`，取重叠中点列 `mid_x = (max(p.x0, q.x0) + min(p.x1, q.x1)) / 2`，校验 `|dist[j-1][mid_x] - dist[j][mid_x]| < thresh`，满足则执行 `uf.union(p, q)`。
     - 移动右端点更小的指针：`if p.x1 < q.x1 { p += 1 } else { q += 1 }`。
3. **阶段 3：`union` 时原地合并属性（全部塞进 L1 Cache）**
   - 因为 `runs` 仅约 400 条（`400 × 64B ≈ 25 KB`，完整落入 CPU L1 Cache），可直接在 `uf.union(a, b)` 将 `rb` 挂到 `ra` 时，$O(1)$ 原地合并 `count / min_dist / aabb / sum_pos`（均满足结合律与交换律），省去二遍扫描和 `root_to_cid` 映射表。
   - 扫描结束直接收集 `parent[k] == k` 的根节点，过滤噪点（普通地形 `< 4` 像素丢弃，`LAVA`/`ORE` 免过滤），按规则几何打标输出 `VisionSummary`。

---

## 5. 个人战争迷雾（`fog_of_war.rs`）

每个 Bot 维护独立的私有体素记忆，只写入自己 DDA 射线亲眼看到的区域（沿途空气写 `Passable`，命中方块按属性写入，摸黑区域保持 `Unknown`）。

### 5.1 4-bit 导航语义编码
```rust
#[repr(u8)]
enum NavCell {
    Unknown  = 0, // 未探索，A* 禁止踏入
    Passable = 1, // 空气/草/花/火把等可穿过
    Solid    = 2, // 实心可站立
    Water    = 3, // 水（可游泳，高代价）
    Hazard   = 4, // 岩浆/仙人掌/营火/甜浆果（禁止踩踏）
    Fence    = 5, // 栅栏/石墙（1.5 格高，不可跳过）
    Door     = 6, // 门/栅栏门
}
```

### 5.2 优化一：`FogSection` Y 轴列优先位打包（`[u64; 256]`）
一个 `16 × 16 × 16` 的 Section 垂直高度正好为 16 格，每格 4 bit：
$$16 \times 4\text{ bit} = 64\text{ bit} = 1\text{ 个 } \texttt{u64}\text{ 寄存器}$$
按水平柱子存储 `cols: [u64; 256]`（下标 `(lz << 4) | lx`，总计 2 KB）。同一 `(x, z)` 柱子的 16 层高度全部位于同一个 `u64` 内，彻底消除垂直查询跨 3 条 Cache Line 的问题。

当 `ly ∈ [1, 14]`（概率 87.5%）时，判定站立合法性（`y-1 == Solid(2)`、`y == Passable(1)`、`y+1 == Passable(1)`）只需 **1 次载入 + 3 条位指令**：
```rust
let col: u64 = sec.cols[(lz << 4) | lx];
let standable = ((col >> ((ly - 1) * 4)) & 0xFFF) == 0x112;
// 附带判跳上 1 格头顶 y+2 是否无遮挡：((col >> ((ly - 1) * 4)) & 0xFFFF) == 0x1112
```

### 5.3 优化二：3D 环形缓冲区（替代 `LruCache<HashMap>`）
保留 Bot 周围 `128 × 128 × 128` 格（`8 × 8 × 8 = 512` 个 Section，共 **1 MB**），使用直接映射的 3D 环形数组：
```rust
struct FogSlot {
    tag: [i32; 3],   // 当前槽位实际存放的 Section 坐标 (sx, sy, sz)
    sec: FogSection, // [u64; 256]
}
// 零哈希寻址 + Tag 校验（类似 CPU 直接映射 Cache）
let slot_idx = (((sy & 7) << 6) | ((sz & 7) << 3) | (sx & 7)) as usize;
if slots[slot_idx].tag != [sx, sy, sz] { return NavCell::Unknown; }
```
Bot 走远超过 128 格时，新 Section 写入自动覆写旧 `tag` 并清零旧 `cols`，实现零链表维护的 $O(1)$ 自动空间淘汰。

---

## 6. 战争迷雾局部 A* 寻路（`nav.rs`）

### 6.1 MC 物理移动规则与 Frontier Partial A*
- **站立判定**：脚下 `y-1 == Solid`，脚 `y == Passable`，头 `y+1 == Passable`。
- **8 方向 × 垂直转移**：
  - 斜走 `(x+dx, z+dz)` 必须检查两侧 `(x+dx, y, z)` 与 `(x, y, z+dz)`（含 `y+1`）无实心阻挡（防碰撞箱卡角）；
  - 垂直动作：平走（代价 10 / 斜走 14）、跳上 1 格（要求 `y+2 == Passable`，代价 15）、下落 1~3 格（竖井全 `Passable`，代价 `10 + 2*k`）；
  - 紧邻 `Hazard` 或深坑的节点加高安全惩罚（如 `+50`）。
- **启发函数**（3D 八方向 Octile 距离，定点 `×10` 整数）：
  $$h(n) = 10 \cdot \max(|\Delta x|, |\Delta z|) + 4 \cdot \min(|\Delta x|, |\Delta z|) + 10 \cdot |\Delta y|$$
- **目标在迷雾中（Frontier Partial A*）**：设置单次展开上限（如 `max_nodes = 2000`），搜索中持续记录已展开节点里 $h(n)$ 最小的 `best_node`。若目标不可达或达上限，直接返回到 `best_node` 的局部最优路径；Bot 走近后 DDA 自动揭开前方迷雾，触发滚动重算。

### 6.2 优化三：定长局部数组 + 代际版本号（Generation Counter）
为每个 Bot 预分配一块可复用的 `64 × 32 × 64`（131,072 格，约 1 MB）局部状态数组：
```rust
#[repr(C)]
struct AStarNode {
    gen: u16,        // 代际版本号：每次新寻路仅 cur_gen += 1，O(1) 零清零！
    g_score: u16,    // 定点整数代价（×10）
    parent_dir: u8,  // 来向编号 0..39（8水平 × 5垂直），省掉 8B 父坐标
    closed: u8,      // 0/1 标记
} // 仅 8 字节/节点，1 条 64B Cache Line 容纳 8 个节点
```
局部相对坐标位拼为 `((dy & 31) << 12) | ((dz & 63) << 6) | (dx & 63)`，彻底消灭 `HashMap` 与 `memset`。

### 6.3 优化四：Weighted A* + 64 位无分支 Tie-Breaking + 4-ary Min-Heap
1. **Weighted A***（$w = 1.25$）：
   - 估价函数用纯定点位移实现：`f_score = g_score + h_score + (h_score >> 2)`。
   - 理论保证路径代价 $\le 1.25 C^*$（MC 实测通常仅长 1%~5%），且不重开 `closed` 节点，节点展开数骤降 **3x~5x**（典型绕障仅展开 100~300 节点）。
2. **64 位无分支 Tie-Breaking**：
   - 将 OpenSet 元素打包为单个 `u64`：
     ```rust
     let key: u64 = ((f_score as u64) << 48) | ((h_score as u64) << 32) | (node_idx as u64);
     ```
   - 单条整数比较 `a < b` 自动实现“先比 `f`，`f` 相等时优先选 `h` 更小（离终点更近）”，消除平地菱形扩散。
3. **4-ary Min-Heap（四叉最小堆）**：
   - 节点下标：`parent = (i - 1) >> 2`，首子节点 `c0 = (i << 2) + 1`。
   - 相比二叉堆：树高减半（$N=2048$ 时仅 5.5 层），针对 A* “多 `push` 少 `pop`”的负载，上浮访存减半；下沉时 4 个连续 `u64` 子节点共 32B 落在同一条 64B Cache Line 内，配合挖坑法与 `Vec::clear()` 跨帧零分配复用。

---

## 7. 整体性能预算汇总

| 流水线阶段 | 核心技术 | 典型单 Bot 耗时 |
| :--- | :--- | :--- |
| 射线方向生成 | 预计算 SoA 常量表 + $3 \times 3$ 矩阵旋转（LLVM 自动 AVX2） | `~0.02 ms` |
| 3D DDA 地形扫描 | `LocalChunkGrid[81]` + Section 指针缓存 + 空 Section 跳跃 | `~0.15 – 0.30 ms` |
| 动态实体感知 | ECS 视锥过滤 + 单射线遮挡验证 | `< 0.05 ms` |
| 2D 视网膜聚类 | RLE 扫描线压缩（~400 Runs）+ 双指针 + `union` 原地归约 | `~0.01 – 0.02 ms` |
| 局部 A* 寻路 | `[u64; 256]` 战争迷雾 + 3D 环形缓存 + Weighted A* + 4-ary 堆 | `~0.02 – 0.05 ms` |
| **合计（单 Bot 全链路）** | **全程热路径零锁、零 HashMap、零动态内存分配** | **`< 0.5 ms`** |
