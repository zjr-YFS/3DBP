# 3DBP —— 把《第五人格》IVL 赛事的 Ban/Pick 搬进实时 3D 舞台

> 面向 **《第五人格》IVL（Identity V League）** 职业联赛风格的**实时 3D 舞台**（非官方社区项目）：
> 一个跑在 BP（Ban/Pick）选人流程里的 3D 舞台 —— Godot 4.8 实时渲染 + BP 插件同步选人 +
> 可独立运行的 WPF 桌面版（3DBP Studio）。在 BP 里选中 IVL 角色，他就走进舞台、打招呼、拉椅子入座、玩手机、戴耳麦。
>
> 当前主场景是「**草地中世纪小屋 · 实况舞台**」（`--profile cottage`，默认）：
> 草地中世纪小房子 + 随风摆动的植被 + 墙上"yfs赛事"实木小牌 + 播放 OBS 画面的电视机，
> 可直接当直播背景；旧版 **RFS 电竞馆**场景仍完整保留（`--profile arena` 一键切回）。

![草地中世纪小屋](docs/cottage_hero.jpg)
![BP 联动角色](docs/cottage_bp_characters.jpg)

## 它能做什么

- **实况舞台 · 中世纪小屋**（Godot 4.8 · Forward+/Vulkan，v21）
  - BP 里选人 → 舞台自动上人物：新选中的给特写，五个人齐了走「全员中景 ↔ 单人特写」；
  - 全部镜头统一做了「拉远 1.667 倍 + 下移 30% 高度」的画面调整（12-29 镜头调整版）；
  - 草、花、芦苇、常春藤、树冠实时随风摆（`shaders/wind_foliage.gdshader`），树皮土壤不摇；
  - 程序化远山脊线 + 云层（`shaders/cloud_layer.gdshader`）+ 空气透视；人物按地面高度图精确贴地；
  - 客屋白墙上挂着"yfs赛事"实木小牌（`scripts/yfs_sign.gd` autoload：70×23.3cm 实体木牌，随房屋透视与光照，不悬浮不发光）；
  - 画质全家桶：4×MSAA + FXAA、ACES 色调映射、SDFGI、SSR、SSIL、SSAO、体积雾、泛光；
  - **BC7 纹理深度减压（v21，画质不变）**：把舞台实际加载的 96 张 RGB/RGBA 贴图（两批 62 + 34）转为 GPU BC7（BPTC）压缩，分辨率、Mip、材质采样全部保留；全场景树（小屋 + 电竞馆 + 角色 + 观众 + 天空）纹理显存 566 MB → 326.6 MB（-42%）。天空 HDRI 与两张非 4 倍数尺寸贴图因运行时采样/引擎压缩器边界问题刻意保留原样；
  - 电视机（`shaders/tv_screen.gdshader`）：OBS 开着 WebSocket 时直接显示 OBS 节目画面，没开时回退为「实时监看本场景」（静态渲染一次，不烧性能）。
- **画质 / 性能模式**（`scripts/perf_tuner.gd` autoload，环境变量 `STAGE_OPT_QUALITY`）
  - `quality` / `high`（默认）：100% 原生分辨率 + 全部后处理 + 完整 4 级软阴影；SDFGI 远景级联 3→1 + BC7 纹理压缩的近无损显存优化；
  - `fsr2`：FSR 2.2 77% 超分，保留全部效果（GTX 1650 上约 23 fps）；
  - `60fps`：FSR1 45% + 仅角色阴影（实测 60 fps、显存约 1.13GB）。
- **实时 3D 电竞馆舞台**（`--profile arena`，v18 旧场景，完整保留）
  - 97 盏灯（20 盏可动）实时灯光秀 + 体积雾 + 自动曝光；27 个机位 + 自动导播：入场／招呼／拉椅／入座／特写／群像／全场大景，事件驱动、抢占、防穿透避让、弧线过渡。
- **BP 联动**（WPF 插件 `plugin/`，宿主 neo-bpsys-wpf v3.2.7）
  - 每 700 ms 读取 BP 当前已选监管者/求生者，按工位**增量同步**：选一个进场一个，已入座的角色与椅子保持不动；
  - 老宿主走插件 IPC（本机 TCP 127.0.0.1:45700，JSON 行协议，断线自动重连、重连后自动重推选人）；新宿主走 Web Renderer（WebSocket，`--neobp-port 19527`）。
- **3D 人物**
  - 4 求生者 + 1 监管者：从入口走入 → 打招呼 → 拉椅子 → 入座（坐姿按真实椅面高度反算髋/膝角度）；
  - 入座后戴耳麦、玩手机（横屏双手持机、前倾靠桌、拇指点按）；手持手机时自动收起武器/道具；
  - 2 名 3D 真人教练在场内走动指导（BFS 寻路 + 靠近选手时绕开椅子）；观众席 50% 真人拟真观众（338 人）；
  - 骨骼姿态按「绝对朝向 + 未写旋转的骨骼继承父骨」解算，手指/裙摆/发束不穿模，游离配件/武器挂到最近主骨。
  - 87 个角色模型经 **3DViewerIDV** 插件提供（本仓库不含模型文件，见 NOTICE.md）。
- **实时发光屏 / LED 地板**（`shaders/screen_show.gdshader`，arena 场景）
  - 全场大屏、选手席外屏、40 个像素点阵、地板 LED、观众席灯带：6 种程序化动画（流光/波浪/频谱/渐变脉冲/科技扫描/跑马灯）。
- **3DBP Studio**（`app/`）：独立的 WPF 桌面端，使用 WPF Media3D 渲染烘焙版场馆，不依赖 Godot；27 机位 / BP 阶段切换 / 图层开关。

## 仓库结构

```
godot/                  Godot 4.8 实时舞台工程（主程序）
  scripts/              stage_bridge(场景装配/IPC/画质)、char_actor、coach_actor、audience_crowd、
                        camera_director、venue_lights、screen_show、model_fit、desk_props、show_tour、
                        cabin_manager、phone_ui、perf_tuner(画质模式)、yfs_sign(墙上木牌)
  shaders/              screen_show / wind_foliage / cloud_layer / tv_screen / beam_cone /
                        baked_shell / phone_screen（7 个）
  scenes/Stage.tscn     主场景（scene_profile=cottage）
  project.godot         export_presets.cfg、_dev/ 调试脚本
  assets/               标定 JSON、CC0 贴图(ambientCG)、CC0 HDRI(Poly Haven)、教练/观众 CC0 模型、
                        yfs_plaque.png；场景 GLB 不入库（见下「获取完整素材」）
plugin/                 BP（neo-bpsys-wpf）插件 C# 源码：StageHost(窗口嵌入)/StageClient(IPC)/
                        BpBridge(BP选人→舞台)/Stage3DWindow/CharViewerWindow/StageAutoShow
app/                    3DBP Studio —— 独立 WPF 桌面版（Media3D，C#）
character_viewer/       three.js 人物查看器页面（可选，配合插件的角色窗口）
blender/                场馆 GLB 导出 / 灯光烘焙脚本（Blender Python，含 export_medieval.py 小屋导出）
assets/                 标定数据：cameras.json(27机位)、lights.json(97灯)、stage_scene.json、materials.json
docs/                   截图、showcase 分镜、开发记录（早上看这里.md、场景迁移-中世纪小房子.md）
tools/                  打包/验证/桥接脚本：fetch_characters.py、build_release_v20.py、verify_release.py、
                        dedup_glb.py、neobp_bridge.py、mock_obs_ws.py 等
verify/StageEmbedTest/  最小 WPF 窗口嵌入验证工程（与插件共用 StageHost.cs）
```

## 获取完整素材

以下大体积 / 受版权限制的文件**不在本仓库**，需要自行放置到对应路径（也可以直接使用作者发布的
**v21 完整整合包**，解压即用，包含全部素材与 Godot 导出产物）：

| 文件 | 放置路径 | 用途 |
|---|---|---|
| `medieval_cottage.glb` | `godot/assets/` | 中世纪小屋主场景（cottage profile） |
| `medieval_sky.hdr` | `godot/assets/` | 天空 HDRI：从 [Poly Haven · industrial_sunset_puresky_4k](https://polyhaven.com/a/industrial_sunset_puresky) 下载（CC0，约 15MB）；舞台启动脚本需逐像素读取天空做光照对齐，因此压缩后会失效 |
| `rfs_arena.glb` + `rfs_arena_*.png/jpg` | `godot/assets/` | RFS 电竞馆场景（arena profile） |
| `hq_cabin.glb` | `godot/assets/` | 电竞舱小木屋（arena 场景使用） |
| `rfs_stage_shell.glb` | `app/assets/`、`assets/build/` | 3DBP Studio 渲染的烘焙场馆 |
| 87 个角色模型 | `%APPDATA%\neo-bpsys-wpf\Plugins\3DViewerIDV\wwwroot\hunters\` | 由 3DViewerIDV 插件管理 |

素材版权与获取指引详见 [`NOTICE.md`](NOTICE.md)。

## 快速开始

### 环境要求

| 工具 | 版本 | 用途 |
|---|---|---|
| Windows | 10 1903+ / 11（64 位） | 运行环境 |
| [Godot](https://godotengine.org/) | **4.8 stable** | 跑 `godot/` 实时舞台（Vulkan 显卡） |
| [.NET SDK](https://dotnet.microsoft.com/download) | **10**（Windows Desktop） | 编译 `app/`、`plugin/`、`verify/` |
| neo-bpsys-wpf（BP 宿主） | v3.2.7 | 只有装 BP 插件时需要 |

图省事的顺序：**先跑 `app/`（3DBP Studio，纯 WPF，不需要 Godot）→ 再跑 `godot/` 实时舞台 → 最后装 BP 插件。**

### 1) 3DBP Studio（WPF 桌面版）

```bash
start.bat
# 等价于：
dotnet build app/ThreeDbpStudio.csproj -c Release && app\bin\Release\net10.0-windows\ThreeDbpStudio.exe
```
详见 [`app/README.md`](app/README.md)。

### 2) Godot 实时舞台

```bash
# 需要 Godot 4.8；start_godot.bat 会优先找 tools/godot/Godot_v4.8-stable_win64.exe 或 PATH
start_godot.bat
# 或
Godot_v4.8-stable_win64.exe --path godot
```
常用命令行参数（写在 `--` 之后）：

| 参数 | 说明 |
|---|---|
| `--profile cottage` / `--profile arena` | 场景切换（默认 cottage；arena 可切回电竞馆） |
| `--cu porch/three_quarter/door/group/s0..s3/hunter/showcase` | 锁定镜头 |
| `--tv-obs on/off` | 电视取 OBS 画面开关（默认开） |
| `--char-height 1.6` | 人物身高（默认 1.46） |
| `--tonemap linear` / `--exposure 0.75` | 色调映射 / 曝光倍率 |
| `--wind off` / `--hud off` | 关草地风 / 关状态条 |
| `--neobp-port 19527` / `--neobp off` | 新宿主 Web 推流端口 / 关闭自动选人 |
| `--auto-picks` / `--demo-picks` | 内置演示选人自动入场（arena） |
| `--cam CAM_FinalWide` / `--director off` | 指定机位 / 关闭自动导播 |
| `--shot out.png [帧数]` / `--quit-sim 秒` | 无人值守截图 / 模拟 N 秒退出（自检） |

环境变量 `STAGE_OPT_QUALITY=quality|fsr2|60fps`、`STAGE_OPT_MAX_FPS`、`STAGE_OPT_SDFGI_CASCADES` 控制画质模式（见上）。

舞台运行中会监听 `127.0.0.1:45700`（被占用则 45701）的 JSON 行协议，可用 `godot/ipc_send.py` 或任意 TCP 客户端发指令：
`{"cmd":"picks","hunter":"厂长","survivors":["医生","园丁","律师","慈善家"],"model_root":"..."}`、
`camera`、`shot`、`debug`、`screenshot`、`light_show`、`light_gain`、`bpm`、`exposure`、`fog` 等。

### 3) 装进 BP（宿主插件 `plugin/`）

1. 装好 **neo-bpsys-wpf v3.2.7**（BP 宿主）与 **3DViewerIDV** 插件（角色模型目录）。
2. 拉取角色模型（可选，3DViewerIDV 已自带目录则跳过）：
   ```bash
   python tools/fetch_characters.py
   ```
3. 编译插件（把 `NEO_BPSYS_HOME` 指向宿主安装目录，即 `neo-bpsys-wpf.Core.dll` 所在处）：
   ```bash
   set NEO_BPSYS_HOME=E:/neo-bpsys-wpf
   dotnet build plugin/neo-bpsys-wpf.Stage3D.csproj -c Release
   ```
4. 部署到宿主：
   ```
   %APPDATA%\neo-bpsys-wpf\Plugins\top.plfjy.bpsys.Stage3D\
       manifest.yml  icon.png  neo-bpsys-wpf.Stage3D.dll  WebView2*.dll  runtimes\
   %APPDATA%\neo-bpsys-wpf\PluginConfigs\top.plfjy.bpsys.Stage3D\
       chars\                        ← character_viewer/ 的页面 + 本地 vendor（角色查看窗口用）
       stage\3dbp-stage.exe          ← Godot 导出的 Windows 程序
       stage\3dbp-stage.pck          ← Godot 导出的场景包
       stage\autoshow.flag           ← 存在则宿主启动后自动弹出「3DBP 舞台」窗口
   ```
5. 重新导出场景包（改了 `godot/` 之后；导出预设名 `Windows Desktop`）：
   ```bash
   Godot_v4.8-stable_win64_console.exe --headless --path godot --export-pack "Windows Desktop" stage_out/3dbp-stage.pck
   ```
   把 `3dbp-stage.pck` 复制到 `PluginConfigs\...\stage\`，重启 BP 生效（旧包注意备份）。
6. 启动 BP，在「前台管理」或自动弹出里打开「3DBP 舞台」，然后在 BP 里选人即可看到角色入场。

**关键坑**：插件自有窗口 `Stage3DWindow` / `CharViewerWindow` 必须 `AllowsTransparency = false` 且重写
`OnContentChanged` 跳过 `FrontedWindowBase` 的 Viewbox 包裹，否则嵌入的子 HWND 不显示；WebView2 需 `--no-sandbox`。

### 4) 打包发行整合包

- `tools/build_release_v20.py` / `build_full_pkg.py`：把宿主程序 + 插件 + 舞台导出产物 + 角色模型打包成「解压即用」的绿色整合包（一键安装并启动.bat）。
- `tools/verify_release.py` / `verify_full_pkg.py` / `check_final_zip.py`：对成品包做结构 / 校验和 / 启动自检。
- `tools/mock_obs_ws.py` / `neobp_bridge.py`：本地模拟 OBS WebSocket / 新宿主桥，调试电视画面与选人联动。

## 文档

- [`docs/早上看这里.md`](docs/早上看这里.md) —— 按日期记录的开发日志（功能、修复、性能、踩坑），推荐先看它。
- [`docs/场景迁移-中世纪小房子.md`](docs/场景迁移-中世纪小房子.md) —— 电竞馆 → 中世纪小屋的整场迁移记录（Blender 导出管线、减面、材质重建、天空/雾对齐）。
- [`app/README.md`](app/README.md) —— 3DBP Studio 桌面版说明。
- `docs/showcase/` —— 电竞馆场景的分镜截图；`docs/cottage_*.jpg` —— 中世纪小屋实况舞台截图。

## 版本说明

- **v21（2027-01-01）**：显存/内存极致优化（画质不变）——把剩余 34 张彩色贴图转为 GPU BC7，全场景树纹理显存 566 MB → 326.6 MB。与 v20 相比，`3dbp-stage.pck` 内 298 个条目中**仅 34 个 `.ctex` 发生变化**，全部 GDScript / shader / 标定 JSON / `project.binary` 字节级一致，因此本仓库源码与 v20 完全同源，按本文重新导出即可得到 v21 等价行为（纹理压缩由发行包构建时处理）。
- **v20（2026-12-30）**：画质还原 + 近无损内存优化、BC7 首批 62 张贴图、墙面「yfs赛事」实木小牌、perf_tuner 画质模式、12-29 镜头整体调整（全镜头拉远 1.667× + 下移 30%）。

## 许可证与声明

- 本仓库**代码**以 **MIT License** 发布，见 [`LICENSE`](LICENSE)。
- **注意**：场景模型（中世纪小屋、电竞馆）与《第五人格》相关美术素材的版权归各自权利人，**不在 MIT 许可内**，
  不随本仓库分发；仓库内收录的 ambientCG / Poly Haven / 教练观众素材为 **CC0** 可自由使用。
  详见 [`NOTICE.md`](NOTICE.md)。BP 宿主（neo-bpsys-wpf，GPL-3.0）与 3DViewerIDV 不包含在本仓库中。
- 本项目为面向 **《第五人格》IVL（Identity V League）** 赛事的非官方社区项目，与网易 /《第五人格》官方、IVL 赛事官方及 BP 宿主作者均无隶属或合作关系，相关名称与标识归各自权利人所有。
