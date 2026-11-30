# 线河通航 | River Navigation

这里公开《文明 VI》「线性河流—海军通航」工坊的玩法、界面和数据源码。面向 Windows Steam DX12 版《风云变幻》。安装与版本说明见 [Steam 创意工坊](https://steamcommunity.com/sharedfiles/filedetails/?id=3848564331)。

舰船从河口绑定海格进入原版线河，在河流顶点之间移动。沿途河段逐段检查水深和有效航宽，每经过一段消耗 1 点移动力。

## 源码目录

| 目录或文件 | 用途 |
| --- | --- |
| `Gameplay/` | 河船状态、行动结算和普通地图河段数据 |
| `Shared/` | 河网、深宽判定、寻路及视野等共享规则 |
| `UI/` | 河船操作、移动路线、旗标和提示 |
| `Data/`、`Text/` | 舰船需求、行动数据和本地化文本 |
| `Config/`、`RiverNavigation.modinfo` | v64 游戏加载配置与模组清单 |

## 构建状态

这是 v64 的源码快照，单独下载后无法直接安装或重建完整模组。清单保留工坊版的原始引用。完整构建还需要与 v64 对应的原生桥接源码和构建依赖，以及路线资源和美术配置。该快照未随附桥接源码、DLL、从原版提取的路线贴图或与之配套的美术文件。

## 第三方许可

工坊版的原生桥接使用 MinHook，版权声明与条款见 [LICENSE-Minhook.txt](LICENSE-Minhook.txt)。这份许可证适用于 MinHook 及其所含组件。线河通航的原创代码采用 PolyForm Noncommercial 1.0.0，允许非商业使用、修改和分享。
