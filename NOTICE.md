# 第三方组件与素材声明

本项目（3DBP）的**源代码**以 MIT 许可证发布（见 `LICENSE`）。仓库中同时包含或依赖以下第三方内容，
其版权与许可不代表也在 MIT 范围内：

## 1. 运行依赖（不在本仓库内）
| 组件 | 说明 |
|---|---|
| **neo-bpsys-wpf**（BP 宿主, v3.2.7, 作者 PLFJY, GPL-3.0） | 3DBP 舞台插件（`plugin/`）运行的宿主程序，不随本仓库分发；请从作者渠道获取。 |
| **3DViewerIDV**（BP 的 3D 角色模型插件, 作者 jefcrb） | 提供角色模型目录与 `characters_catalog.json`，不随本仓库分发。 |
| **Godot Engine 4.8** | MIT License（© Godot Engine contributors），运行 `godot/` 需要自行安装。 |
| **.NET 10 SDK / Runtime** | MIT License（© .NET Foundation and Contributors）。 |

## 2. 仓库内第三方代码 / 库
| 位置 | 组件 | 许可 |
|---|---|---|
| `character_viewer/vendor/` | three.js（含 addons） | MIT License（© three.js authors，保留原文件头） |

## 3. 美术素材（重要）

### 3.1 可自由再分发的素材（已随仓库收录）
| 位置 | 内容 | 来源与许可 |
|---|---|---|
| `godot/assets/medieval_cottage_*.jpg`、`godot/assets/hq_cabin_*.jpg` | 木地板 / 木瓦 / 木板墙 / 混凝土 / 树根等 PBR 贴图 | [ambientCG](https://ambientcg.com)，**CC0 1.0** |
| `godot/assets/medieval_sky.hdr` | 天空 HDRI（industrial_sunset_puresky_4k，需自行下载放入，不随仓库分发） | [Poly Haven](https://polyhaven.com/a/industrial_sunset_puresky)，**CC0 1.0** |
| `godot/assets/coaches/` | 真人风格教练 / 观众人物模型 | **CC0**（公共领域）素材，经 Blender 减面与坐姿烘焙；来源见 `blender/` 注释与 `docs/` 记录 |
| `godot/assets/yfs_plaque.png` | "yfs赛事"实木小牌贴图 | 本项目自制 |
| `godot/assets/desk_*.png` | 选手桌碳纤维 / 金属贴图 | 本项目自制 |
| `godot/assets/*.json`、`assets/*.json` | 机位 / 灯光 / 场景标定数据 | 本项目自制 |

### 3.2 不随本仓库分发的素材（需自行获取，见 README「获取完整素材」）
| 内容 | 版权说明 |
|---|---|
| `medieval_cottage.glb`（草地中世纪小房子场景，放入 `godot/assets/`） | 场景模型来自网络免费分享素材（"草地中世纪小房子"，署名"猫猫实验室"），植被几何来自商业植被库 **botaniq**（Polygoniq）。本项目不再分发该模型；其植被外观已由 `stage_bridge.gd` 的程序化材质（22 种 PBR）重建，即便原贴图缺失也能正常渲染。**如需使用请自行向原作者获取并遵守其授权条款。** |
| `rfs_arena.glb`、`rfs_stage_shell.glb`、`hq_cabin.glb`（RFS 电竞馆场景，放入 `godot/assets/`、`app/assets/`、`assets/build/`）与 `rfs_arena_*.png/jpg` 贴图 | 来自对《第五人格》（Identity V）相关场景美术资源的整理与烘焙（场景几何、贴图、灯光与角色外观），版权归原权利人（NetEase / 网易）所有，**不在 MIT 许可证范围内**。收录仅限非商业的学习、研究与技术验证（例如个人直播画面的 3D 舞台展示）；请勿将其用于商业用途、公开再分发或其他侵权场景。如版权方提出要求，请删除相应文件。 |
| 《第五人格》87 个角色模型（经 3DViewerIDV 提供） | 角色模型版权归 NetEase / 网易所有。`tools/fetch_characters.py` 仅负责从 **3DViewerIDV 已配置的目录**拉取角色模型资源；本仓库不包含、也不再分发任何角色模型文件。 |

## 4. 免责声明
本项目为面向《第五人格》IVL（Identity V League）赛事的非官方社区项目，与网易 /《第五人格》官方、IVL 赛事官方、neo-bpsys-wpf 作者均无隶属或合作关系；
项目中提到的所有商标、角色名归其各自权利人所有。
