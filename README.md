# L4D2 特感整蛊插件

在战役模式里把自己变成特感或坦克，用特感的身份跟队友"玩"——队友那边看起来只是地图刷了个普通特感。

**纯服务器端插件。装在你开房的那台电脑上，连进来的朋友什么都不用装。**

版本：1.0

---

## 一、能做什么

| 功能 | 说明 |
|---|---|
| 变成特感 | 6 种特感任选：烟鬼、呕吐者、猎人、酸液、骑师、冲锋者 |
| 变成坦克 | 关闭"不攻击就失去控制权"的挫败计时，坦克不会自己跑掉 |
| 自动重出 | 特感被打死后 4 秒自动重新出现（坦克除外） |
| 一键回队 | `!b` 接管一名队友的 bot，队伍始终 4 人，不新增玩家 |
| 播报伪装 | 击杀、制服播报里的"凶手"被改成环境伤害，队友看不出是你 |
| 授权他人 | 把使用权给朋友，准星对着他敲一下即可 |

---

## 二、快速安装（推荐）

包里带了两个脚本，按顺序双击即可：

| 脚本 | 作用 |
|---|---|
| `install_deps.bat` | 自动下载并安装 Metamod、SourceMod、left4dhooks |
| `install.bat` | 安装本插件 |

```
install_deps.bat  →  装好三层前置
install.bat       →  装本插件
```

两个脚本都会自动查找游戏目录。找不到时会把 `left4dead2` 文件夹拖进窗口即可。

`install_deps.bat` 需要联网，从 GitHub 下载最新版本。如果下载失败（网络/限流），按下面的手动步骤操作。

---

## 三、安装前提（手动安装参考）

这套东西是四层结构，**每一层都装好，下一层才能工作**：

```
Metamod:Source          ← 最底层，负责把第三方插件注入引擎
  └─ SourceMod          ← 提供脚本运行环境和命令系统
      ├─ left4dhooks    ← 提供"生成特感/接管"等游戏接口
      └─ l4d2_prank     ← 本插件
```

缺任何一层，本插件都加载不了。

| 组件 | 下载地址 |
|---|---|
| Metamod:Source | https://www.sourcemm.net/downloads.php?branch=stable |
| SourceMod | https://www.sourcemod.net/downloads.php?branch=stable |
| left4dhooks | https://forums.alliedmods.net/showthread.php?t=323656 |

下载时选 **Windows** 版本（游戏跑在 Windows 上）。

---

## 四、安装步骤

### 第 0 步：确认你有权限

只有**你自己开房**（本地服务器）才有效。加入别人房间时你没有加载插件的权限，装了也不会工作。

### 第 1 步：装 Metamod

1. 下载 zip，解压得到 `addons` 文件夹
2. 把 `addons` 拖进 `Steam/steamapps/common/Left 4 Dead 2/left4dead2/`
3. Windows 会问是否合并文件夹 → **是**
4. 检查这个文件存在：

```
left4dead2/addons/metamod.vdf
```

### 第 2 步：装 SourceMod

1. 下载 zip，解压得到 `addons` 和 `cfg` 两个文件夹
2. 同样拖进 `left4dead2/`，遇到重复选择合并
3. 检查这个文件存在：

```
left4dead2/addons/sourcemod/bin/sourcemod.2.l4d2.dll
```

### 第 3 步：装 left4dhooks

1. 下载 zip，解压后把里面的 `.smx` 放进：

```
left4dead2/addons/sourcemod/plugins/
```

2. 把 `gamedata` 文件夹里的内容合并进：

```
left4dead2/addons/sourcemod/gamedata/
```

> left4dhooks 是唯一需要单独放 gamedata 的组件，漏了会报"缺少偏移量"。

### 第 4 步：装本插件

把本压缩包里的两个文件夹拖进 `left4dead2/`，遇到重复选择合并：

```
addons/  →  合并到 left4dead2/addons/
cfg/     →  合并到 left4dead2/cfg/
```

最终应该是这四个文件：

```
left4dead2/addons/sourcemod/plugins/l4d2_prank.smx
left4dead2/addons/sourcemod/scripting/l4d2_prank.sp
left4dead2/cfg/sourcemod/l4d2_prank.cfg
left4dead2/addons/sourcemod/plugins/left4dhooks.smx
```

### 第 5 步：重启游戏

**必须完全退出游戏再启动**，不是退到主菜单。插件只在启动时扫描一次。

---

## 五、验证安装

### 打开控制台

主菜单 → 选项 → 键盘/鼠标 → 启用开发者控制台 → 按 `~` 键呼出。

### 逐层检查

依次输入，每一层都正常才说明装对了：

```
meta list
```
> 应该看到 `[1] SourceMod (1.11.x)` 且在 running

```
sm version
```
> 显示 SourceMod 版本号

```
sm exts list
```
> 列表里应该有 `Left 4 DHooks Direct`

```
sm plugins list
```
> 列表里应该有 `l4d2_prank.smx`

启动时控制台还会打印：

```
[prank] l4d2_prank 1.0 已加载：!s !b !c !st !w
```

---

## 六、命令说明

### 怎么输入

在**游戏内聊天框**里输入（默认 `Y` 键），命令必须满足：

- 以 `!` 开头，前面**不能有空格**
- 后面可以带参数，用空格分隔
- 用 `/` 开头效果相同

```
!s h        ✓ 正确
 !s h       ✗ 前面有空格，会当成普通聊天发出去
s h         ✗ 没有前缀，无效
```

命令会被插件拦截，**其他玩家看不到你输入的这行**。

### 变身命令 `!s`

格式：`!s 类别`

**用字母：**

| 输入 | 变成 |
|---|---|
| `!s s` | 烟鬼（Smoker） |
| `!s b` | 呕吐者（Boomer） |
| `!s h` | 猎人（Hunter） |
| `!s p` | 酸液（Spitter） |
| `!s j` | 骑师（Jockey，就是"猴子"） |
| `!s c` | 冲锋者（Charger） |
| `!s t` | 坦克（Tank） |

**用数字（效果完全一样）：**

| 输入 | 变成 | 特点 |
|---|---|---|
| `!s 1` | 烟鬼 | 舌头拖人 |
| `!s 2` | 呕吐者 | 吐胆汁招尸潮 |
| `!s 3` | 猎人 | 扑人，不带参数时的默认值 |
| `!s 4` | 酸液 | 吐酸液封路 |
| `!s 5` | 骑师 | 骑到人头上（猴子） |
| `!s 6` | 冲锋者 | 冲撞抓人 |
| `!s 7` | 坦克 | ⚠️ 7 是坦克，不是第 7 种特感 |

不带参数直接 `!s` = 变猎人。

数字和字母对应的是**同一个类别**，`!s 3` 和 `!s h` 结果完全相同。数字是给不想切输入法的人用的。

### 其他命令

| 命令 | 作用 |
|---|---|
| `!b` | 回队。接管一名队友的 bot，人数和位置不变 |
| `!c` | 清掉场上所有 AI 特感（真人控制的不受影响） |
| `!st` | 查看自己当前状态（队伍、是否在扮演、失败次数） |
| `!w` | 查看自己的 SteamID |
| `!g` | 放权：准星对着谁就授权谁（再敲一次取消） |
| `!g 名字` | 按名字授权，支持只打一部分 |
| `!g 2` | 按客户端编号授权（编号用控制台 `status` 查） |
| `!g all` | 授权给所有人 |
| `!g off` | 收回全部授权 |

---

## 七、参数

改法二选一：

- 控制台：`sm_prank_xxx 值`
- 编辑文件：`left4dead2/cfg/sourcemod/l4d2_prank.cfg`

| 参数 | 默认 | 说明 |
|---|---|---|
| `sm_prank_enable` | 1 | 总开关。0 = 所有命令失效、保活停止 |
| `sm_prank_hostonly` | 1 | 1 = 只有主机能用；0 = 所有人都能用 |
| `sm_prank_adminonly` | 0 | 1 = 需要管理员权限 |
| `sm_prank_cooldown` | 4.0 | 死亡后多久重出（秒），范围 1~30 |
| `sm_prank_killfeed` | 1 | 击杀播报：0 不处理 / 1 改世界 / 2 完全屏蔽 |
| `sm_prank_incapfeed` | 1 | 制服播报，同上 |
| `sm_prank_clearchar` | 0 | ⚠️ 别开。会让 bot 队友把你当敌人攻击 |
| `sm_prank_worlddamage` | 0 | ⚠️ 别开。会让吐酸等技能失效 |
| `sm_prank_debug` | 0 | 1 = 写详细日志到 `logs/prank.log` |

两个标了 ⚠️ 的是排查问题用的实验性开关，正常玩保持 0。

---

## 八、工作原理

### 变身流程

```
切到感染者队
  → 等 0.7 秒（让引擎完成队伍切换）
  → 场上已有同类 AI 特感？有就直接接管，没有就生成一只
  → 等 0.4 秒（新特感需要初始化）
  → 接管控制权
  → 等 0.8 秒验证
```

优先接管场上已有的特感，是为了避免撞上"特感数量上限"导致生成失败。

### 保活机制

每秒轮询一次：只要你还在扮演状态、且当前不是"活着的感染者"，就重新走一遍变身流程。

- 死亡时设 4 秒冷却，避免一死就刷出来
- 连续失败 8 次会停止，并提示原因
- **坦克是例外**：死了就结束，不自动重出（连续刷坦克太显眼）

### 回队流程

```
降为未分配队伍 → 接管一名队友的 bot
```

关键是"接管已有的 bot"而不是新建玩家，所以场上人数始终是 4 人。

### 播报伪装

`player_death` 和 `player_incapacitated` 事件在广播给客户端之前，把 `attacker` 字段改成 0（世界）。

客户端收到的事件不再指向你，所以不会显示"某队友杀死了某人"。

---

## 九、已知限制

这些是引擎层面解决不了的问题：

| 限制 | 说明 |
|---|---|
| **角色被 AI 接管并换名** | 离开幸存者队的一瞬间，你的人物就变成了 bot：行为变呆（不跟队、乱走、原地打转、被围住不还手），名字也从你的 Steam 昵称变回角色默认名（Coach / Ellis / Nick / Rochelle）。队友看头顶名字或按 Tab 就知道这位置换人了 |
| **记分板显示人机** | 按 Tab 看，那个位置已经是 bot |
| **特感行为特征** | 人类控制的特感会预判、卡位、绕后，老玩家很容易察觉"这不是 AI" |
| **`!b` 瞬移感** | 特感原地消失、队友身边多个人，正好有人看着会觉得怪 |
| **坦克着火必死** | 被点着后 30 秒必死，引擎硬编码 |
| **换图不归队** | 换图后需要手动 `!b` |

**前两条无解。** 试过把 bot 改回你的名字，但引擎对 bot 一律用角色名渲染，`SetClientInfo` 改了也不显示。插件更没办法让 bot 表现得像人。

所以剩下的只能靠自己掩饰：

- **别在队友视线里变身**。挑大家都在打怪、注意力在准星上时切
- **变完立刻离开原地**。别站在你刚才的位置，否则队友回头会发现"你不见了，那边多了只特感"
- **回队挑混乱时机**。被尸潮冲散、有人倒地、需要救人的时候接管，没人有空盯你
- **别在安全屋、电梯、等待救援这类"队友闲着会按 Tab"的时候动手**
- **控制变身时长**。打完一波就 `!b`，暴露窗口越小越好

说到底，这插件能帮你的是"变成特感并且不留消息痕迹"，**剩下的破绽得靠你自己糊弄过去**。

---

## 十、故障排查

### 敲了命令没反应

按顺序排查：

1. 你是主机吗？（别人开的房不行）
2. `!` 前面有空格吗？
3. 控制台敲 `sm_prank_enable`，看是不是 0

### 控制台没有 `[prank] l4d2_prank 1.0 已加载`

插件没加载。检查：

```
sm plugins list
```

如果列表里没有，说明文件位置不对或编译失败。看 `addons/sourcemod/logs/errors_*.log`。

### 提示"无法加入感染者队伍"

连续 8 次切队失败。先执行 `!c` 清掉场上 AI 特感腾出槽位，再 `!s`。

### 提示"拿不到有效生成点"

当时没有可用刷怪点（常见于刚换图、幸存者位置异常）。等几秒会自动重试。

### 回队后 bot 队友攻击你

检查这个参数：

```
sm_prank_clearchar 0
```

### 想看详细日志

```
sm_prank_debug 1
```

日志位置：`left4dead2/addons/sourcemod/logs/prank.log`

---

## 十一、卸载

删除这两个文件：

```
left4dead2/addons/sourcemod/plugins/l4d2_prank.smx
left4dead2/cfg/sourcemod/l4d2_prank.cfg
```

SourceMod 和 left4dhooks 可以保留，不影响其他插件。

---

## 十二、修改源码

源码在 `addons/sourcemod/scripting/l4d2_prank.sp`。

编译：

```
cd "left4dead2/addons/sourcemod/scripting"
spcomp.exe -i include -o l4d2_prank.smx l4d2_prank.sp
```

产物替换 `plugins/` 里的 smx，然后控制台执行：

```
sm plugins reload l4d2_prank
```
