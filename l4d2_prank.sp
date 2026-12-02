#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <files>
#include <left4dhooks>

#define TEAM_SURVIVOR 2
#define TEAM_INFECTED 3

#define WATCH_INTERVAL   1.0
#define MAX_ATTEMPTS     8

public Plugin myinfo =
{
	name        = "L4D2 Prank SI",
	author      = "you",
	description = "战役模式下把自己切成特感（生成 AI 特感后接管控制权）",
	version     = "1.0",
	url         = ""
};

ConVar g_cvEnable;
ConVar g_cvAdminOnly;
ConVar g_cvHostOnly;
ConVar g_cvCooldown;
ConVar g_cvDebug;
ConVar g_cvBlock;
ConVar g_cvBlockName;
ConVar g_cvZFrust;
ConVar g_cvWorldDmg;
ConVar g_cvClearChar;
ConVar g_cvKillFeed;
ConVar g_cvIncapFeed;

char  g_sLogPath[PLATFORM_MAX_PATH];
char  g_sBlockName[64];
bool  g_bBlockOn;
bool  g_bHooked;
bool  g_bDmgHooked;
float g_fLastBlockLog;

int   g_iClass[MAXPLAYERS + 1];
int   g_iAttempt[MAXPLAYERS + 1];
float g_fNextTry[MAXPLAYERS + 1];
bool  g_bActive[MAXPLAYERS + 1];
bool  g_bBusy[MAXPLAYERS + 1];
bool  g_bAllowed[MAXPLAYERS + 1];
bool  g_bWasTank[MAXPLAYERS + 1];
StringMap g_smGranted;
int   g_iPendingBot[MAXPLAYERS + 1];

// 内部编号 1-6 是普通特感，7 是坦克
static const char g_sClassNames[][] =
{
	"",
	"smoker",
	"boomer",
	"hunter",
	"spitter",
	"jockey",
	"charger",
	"tank"
};

public void OnPluginStart()
{
	g_cvEnable    = CreateConVar("sm_prank_enable", "1", "0 = 关闭整个插件功能（命令不响应、保活停止）", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvAdminOnly = CreateConVar("sm_prank_adminonly", "0", "1 = 只有带 Generic 权限的管理员能用", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvHostOnly  = CreateConVar("sm_prank_hostonly", "1", "1 = 只有主机（client 1）能用", FCVAR_NONE, true, 0.0, true, 1.0);
	g_cvCooldown  = CreateConVar("sm_prank_cooldown", "4.0", "死亡或状态丢失后多少秒重新出怪", FCVAR_NONE, true, 1.0, true, 30.0);
	g_cvDebug     = CreateConVar("sm_prank_debug", "0", "1 = 输出详细诊断日志");
	g_cvBlock     = CreateConVar("sm_prank_block", "0", "1 = 开启 HUD 消息屏蔽");
	g_cvBlockName = CreateConVar("sm_prank_blockname", "TextMsg", "要屏蔽的消息名，或 all");

	g_smGranted = new StringMap();

	BuildPath(Path_SM, g_sLogPath, sizeof(g_sLogPath), "logs/prank.log");

	// 消息屏蔽是排查工具，插件每次加载都强制关掉，
	// 否则上一轮遗留的屏蔽会把插件自己的提示也吞掉
	g_cvBlock.SetInt(0);
	g_cvZFrust    = FindConVar("z_frustration");
	g_cvIncapFeed = CreateConVar("sm_prank_incapfeed", "1", "制服播报处理：0=不处理 1=改成世界 2=完全屏蔽");
	g_cvKillFeed  = CreateConVar("sm_prank_killfeed", "1", "击杀播报处理：0=不处理 1=改成世界伤害 2=完全屏蔽你死亡的那条");
	g_cvClearChar = CreateConVar("sm_prank_clearchar", "0", "1 = 变身后清除幸存者角色属性（会导致 bot 不认你是队友并攻击你，默认关）");
	g_cvWorldDmg  = CreateConVar("sm_prank_worlddamage", "0", "1 = 你造成的伤害改由世界结算，抑制原生友伤提示");
	RefreshBlockCache();
	g_cvWorldDmg.AddChangeHook(OnWorldDmgChanged);
	g_cvEnable.AddChangeHook(OnEnableChanged);
	g_cvBlock.AddChangeHook(OnBlockCvarChanged);
	g_cvBlockName.AddChangeHook(OnBlockCvarChanged);

	RegConsoleCmd("sm_s",       Cmd_Si,      "变成特感：!s [s/b/h/p/j/c/t]");
	RegConsoleCmd("sm_si",      Cmd_Si,      "同 !s");
	RegConsoleCmd("sm_b",       Cmd_Back,    "切回幸存者");
	RegConsoleCmd("sm_back",    Cmd_Back,    "同 !b");
	RegConsoleCmd("sm_off",     Cmd_Back,    "同 !b");
	RegConsoleCmd("sm_c",       Cmd_Cleanup, "清掉场上的 AI 特感");
	RegConsoleCmd("sm_cleanup", Cmd_Cleanup, "同 !c");
	RegConsoleCmd("sm_st",      Cmd_State,   "查看自己的状态");
	RegConsoleCmd("sm_state",   Cmd_State,   "同 !st");
	RegConsoleCmd("sm_w",       Cmd_WhoAmI,  "打印 SteamID");
	RegConsoleCmd("sm_whoami",  Cmd_WhoAmI,  "同 !w");
	RegConsoleCmd("sm_blk",     Cmd_Blk,     "屏蔽 HUD 消息：!blk TextMsg|all|off");
	RegConsoleCmd("sm_g",       Cmd_Grant,   "放权：!g 名字 / !g all / !g off");
	RegConsoleCmd("sm_grant",   Cmd_Grant,   "同 !g");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Pre);
	HookEvent("player_incapacitated", Event_Incapacitated, EventHookMode_Pre);
	CreateTimer(WATCH_INTERVAL, Timer_Watchdog, _, TIMER_REPEAT);

	if (g_bBlockOn)
	{
		SetMsgHooks(true);
	}

	// cvar 可能是上一局遗留的 1，加载时要把伤害钩子补上，否则功能静默失效
	if (g_cvWorldDmg.BoolValue)
	{
		SetDamageHooks(true);
	}

	AutoExecConfig(true, "l4d2_prank");

	PrintToServer("[prank] l4d2_prank 1.0 已加载：!s !b !c !st !w");
}

/* ---------------- 基础设施 ---------------- */

void LogMsg(const char[] fmt, any ...)
{
	char buf[512];
	VFormat(buf, sizeof(buf), fmt, 2);
	LogToFile(g_sLogPath, "%s", buf);
}

void DebugMsg(const char[] fmt, any ...)
{
	if (!g_cvDebug.BoolValue)
	{
		return;
	}

	char buf[512];
	VFormat(buf, sizeof(buf), fmt, 2);
	LogToFile(g_sLogPath, "%s", buf);
}

void Notify(int client, const char[] fmt, any ...)
{
	if (client <= 0 || !IsClientInGame(client))
	{
		return;
	}

	char buf[256];
	VFormat(buf, sizeof(buf), fmt, 3);
	PrintToChat(client, "%s", buf);
}

void DumpState(int client, const char[] tag)
{
	if (!g_cvDebug.BoolValue || client <= 0 || !IsClientInGame(client))
	{
		return;
	}

	DebugMsg("[chk] %-10s | team=%d alive=%d ghost=%d class=%d retry=%d active=%d busy=%d",
		tag,
		GetClientTeam(client),
		IsPlayerAlive(client),
		L4D_IsPlayerGhost(client),
		view_as<int>(L4D2_GetPlayerZombieClass(client)),
		g_iAttempt[client],
		g_bActive[client],
		g_bBusy[client]);
}

bool CanUse(int client)
{
	if (!g_cvEnable.BoolValue)
	{
		if (client > 0 && IsClientInGame(client))
		{
			Notify(client, "[prank] 插件当前已关闭（sm_prank_enable 0）");
		}
		return false;
	}

	if (client <= 0)
	{
		PrintToServer("[prank] 请在游戏内用聊天框触发，不要在控制台敲");
		return false;
	}

	if (!IsClientInGame(client) || IsFakeClient(client))
	{
		return false;
	}

	// 完全放开
	if (!g_cvHostOnly.BoolValue)
	{
		return true;
	}

	// 主机永远可用
	if (client == 1)
	{
		return true;
	}

	// 被主机放权的玩家
	if (g_bAllowed[client])
	{
		return true;
	}

	// 管理员（仅当开启 adminonly）
	if (g_cvAdminOnly.BoolValue)
	{
		AdminId aid = GetUserAdmin(client);
		if (aid != INVALID_ADMIN_ID && GetAdminFlag(aid, Admin_Generic))
		{
			return true;
		}
	}

	DebugMsg("[deny] client=%d 未获授权", client);
	return false;
}

public bool TraceFilterPlayers(int entity, int mask, any data)
{
	if (entity <= 0 || entity > MaxClients)
	{
		return false;
	}

	return entity != data;
}

int FindAimTarget(int client)
{
	float eye[3], ang[3];
	GetClientEyePosition(client, eye);
	GetClientEyeAngles(client, ang);

	Handle tr = TR_TraceRayFilterEx(eye, ang, MASK_PLAYERSOLID, RayType_Infinite, TraceFilterPlayers, client);
	int hit = 0;

	if (TR_DidHit(tr))
	{
		hit = TR_GetEntityIndex(tr);
	}

	delete tr;

	if (hit > 0 && hit <= MaxClients && hit != client && IsClientInGame(hit) && !IsFakeClient(hit))
	{
		return hit;
	}

	return 0;
}

int FindPlayerByName(const char[] arg)
{
	if (arg[0] >= '0' && arg[0] <= '9')
	{
		int idx = StringToInt(arg);
		if (idx >= 1 && idx <= MaxClients && IsClientInGame(idx) && !IsFakeClient(idx))
		{
			return idx;
		}
	}

	char name[MAX_NAME_LENGTH];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
		{
			continue;
		}

		GetClientName(i, name, sizeof(name));
		if (StrContains(name, arg, false) != -1)
		{
			return i;
		}
	}

	return 0;
}

int ParseClass(int client, int args)
{
	if (args < 1)
	{
		return 3;
	}

	char buf[16];
	GetCmdArg(1, buf, sizeof(buf));

	if (buf[0] >= '0' && buf[0] <= '9')
	{
		int cls = StringToInt(buf);
		return (cls >= 1 && cls <= 7) ? cls : 3;
	}

	if (!strcmp(buf, "s", false) || !strcmp(buf, "smoker", false))
	{
		return 1;
	}
	if (!strcmp(buf, "b", false) || !strcmp(buf, "boomer", false))
	{
		return 2;
	}
	if (!strcmp(buf, "h", false) || !strcmp(buf, "hunter", false))
	{
		return 3;
	}
	if (!strcmp(buf, "p", false) || !strcmp(buf, "sp", false) || !strcmp(buf, "spitter", false))
	{
		return 4;
	}
	if (!strcmp(buf, "j", false) || !strcmp(buf, "jockey", false))
	{
		return 5;
	}
	if (!strcmp(buf, "c", false) || !strcmp(buf, "charger", false))
	{
		return 6;
	}
	if (!strcmp(buf, "t", false) || !strcmp(buf, "tank", false))
	{
		return 7;
	}

	Notify(client, "[prank] 不认识 '%s'。可用：s b h p j c t", buf);
	return 3;
}

/* ---------------- 变成特感 ---------------- */

void StartAttempt(int client)
{
	if (g_bBusy[client])
	{
		return;
	}

	g_bBusy[client]    = true;
	g_fNextTry[client] = GetGameTime() + g_cvCooldown.FloatValue;

	if (g_iAttempt[client] > 0)
	{
		Notify(client, "[prank] 重出中…（第 %d/%d 次）", g_iAttempt[client] + 1, MAX_ATTEMPTS);
	}

	// 已在感染者队但已死亡时，队伍状态是"没有身体"，接管不会生效，
	// 先降到 0 再重新加入，让客户端回到可接管状态
	if (GetClientTeam(client) == TEAM_INFECTED && !IsPlayerAlive(client))
	{
		DebugMsg("[evt] 死亡状态重置队伍 client=%d", client);
		ChangeClientTeam(client, 0);
		CreateTimer(0.7, Timer_Spawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		return;
	}

	if (GetClientTeam(client) != TEAM_INFECTED)
	{
		ChangeClientTeam(client, TEAM_INFECTED);
	}

	CreateTimer(0.7, Timer_Spawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

int FindAnySurvivor(int exclude)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == exclude || !IsClientInGame(i))
		{
			continue;
		}

		if (GetClientTeam(i) == TEAM_SURVIVOR && IsPlayerAlive(i))
		{
			return i;
		}
	}

	return 0;
}

int CountAliveSI(int engClass)
{
	int n = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsFakeClient(i) || GetClientTeam(i) != TEAM_INFECTED || !IsPlayerAlive(i))
		{
			continue;
		}

		if (engClass <= 0 || view_as<int>(L4D2_GetPlayerZombieClass(i)) == engClass)
		{
			n++;
		}
	}
	return n;
}

int FindExistingSI(int exclude, int engClass)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == exclude || !IsClientInGame(i) || !IsFakeClient(i))
		{
			continue;
		}

		if (GetClientTeam(i) != TEAM_INFECTED || !IsPlayerAlive(i))
		{
			continue;
		}

		if (view_as<int>(L4D2_GetPlayerZombieClass(i)) == engClass)
		{
			return i;
		}
	}

	return 0;
}

public Action Timer_Spawn(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	if (!g_bActive[client])
	{
		g_bBusy[client] = false;
		return Plugin_Stop;
	}

	DumpState(client, "出怪前");

	if (GetClientTeam(client) != TEAM_INFECTED)
	{
		// 重置流程后需要重新入队。这里必须计数，否则切队一直失败会无限重排，
		// busy 永远为 true，watchdog 再也无法介入
		g_iAttempt[client]++;

		if (g_iAttempt[client] >= MAX_ATTEMPTS)
		{
			g_bBusy[client]   = false;
			g_bActive[client] = false;
			Notify(client, "[prank] 无法加入感染者队伍，已停止");
			LogMsg("[evt] 切队反复失败，停止");
			return Plugin_Stop;
		}

		ChangeClientTeam(client, TEAM_INFECTED);
		CreateTimer(0.7, Timer_Spawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	float pos[3];
	float ang[3];
	GetClientAbsOrigin(client, pos);
	GetClientEyeAngles(client, ang);

	// 自杀换类别后客户端没有身体，坐标会变成 (0,0,0)，
	// 直接拿去生成会把特感丢到地图原点（地图外），改用幸存者位置做参考
	if (pos[0] == 0.0 && pos[1] == 0.0 && pos[2] == 0.0)
	{
		int ref = FindAnySurvivor(client);
		if (ref > 0)
		{
			GetClientAbsOrigin(ref, pos);
			DebugMsg("[evt] 自身无坐标，改用幸存者 %d 的位置", ref);
		}
	}

	// 引擎侧编号：坦克是 8，普通特感与内部编号一致
	int engClass = (g_iClass[client] == 7) ? 8 : g_iClass[client];

	if (L4D_GetRandomPZSpawnPosition(client, engClass, 20, pos))
	{
		pos[2] += 10.0;
	}

	// 仍然没有有效坐标就放弃这一轮，不要硬生成
	if (pos[0] == 0.0 && pos[1] == 0.0 && pos[2] == 0.0)
	{
		g_bBusy[client] = false;
		g_iAttempt[client]++;
		Notify(client, "[prank] 拿不到有效生成点，稍后重试");
		DebugMsg("[evt] 坐标无效，跳过本轮");
		return Plugin_Stop;
	}

	// 场上已经有同类 AI 特感时直接接管，避免撞上特感数量上限而生成失败
	int existing = FindExistingSI(client, engClass);
	if (existing > 0)
	{
		DebugMsg("[evt] 场上已有同类特感 %d，直接接管", existing);
		L4D_SetHumanSpec(existing, client);
		L4D_TakeOverZombieBot(client, existing);
		CreateTimer(0.8, Timer_Verify, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	int bot = 0;
	char fn[16];

	if (g_iClass[client] == 7)
	{
		bot = L4D2_SpawnTank(pos, ang);
		strcopy(fn, sizeof(fn), "Tank");
	}
	else
	{
		bot = L4D2_SpawnSpecial(g_iClass[client], pos, ang);
		strcopy(fn, sizeof(fn), "Special");
	}

	DebugMsg("[evt] Spawn%s(client=%d, class=%d) -> %d", fn, client, g_iClass[client], bot);

	if (bot > 0 && bot <= MaxClients)
	{
		// 新生成的特感需要一点时间完成初始化，同一帧接管会失败
		g_iPendingBot[client] = bot;
		CreateTimer(0.4, Timer_TakeOverSpawned, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	g_bBusy[client] = false;

	// 生成的是地图实体而非玩家实体，接管永远不可能成功
	if (bot > MaxClients)
	{
		Notify(client, "[prank] 生成结果是地图实体（%d），不是可控制的特感，已停止", bot);
		Notify(client, "  这类实体无法接管，换个位置或换个特感类型再试");
		LogMsg("[evt] 非玩家实体 %d，停止保活", bot);
		g_bActive[client] = false;
		return Plugin_Stop;
	}

	g_iAttempt[client]++;

	Notify(client, "[prank] 生成失败（返回 %d）", bot);
	Notify(client, "  场上现有 AI 特感 %d 只（同类 %d 只）",
		CountAliveSI(0), CountAliveSI(engClass));
	Notify(client, "  最常见原因：特感数量已达本局上限");
	Notify(client, "  %d 秒后自动重试（第 %d/%d 次）",
		RoundToNearest(g_cvCooldown.FloatValue), g_iAttempt[client], MAX_ATTEMPTS);

	return Plugin_Stop;
}

public Action Timer_TakeOverSpawned(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !g_bActive[client])
	{
		return Plugin_Stop;
	}

	int bot = g_iPendingBot[client];
	g_iPendingBot[client] = 0;

	if (bot <= 0 || !IsClientInGame(bot))
	{
		g_bBusy[client] = false;
		g_iAttempt[client]++;
		DebugMsg("[evt] 待接管的特感已消失 bot=%d", bot);
		return Plugin_Stop;
	}

	L4D_SetHumanSpec(bot, client);
	L4D_TakeOverZombieBot(client, bot);

	CreateTimer(0.8, Timer_Verify, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Stop;
}

public Action Timer_Verify(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	g_bBusy[client] = false;

	if (!g_bActive[client])
	{
		return Plugin_Stop;
	}

	DumpState(client, "接管后");

	if (GetClientTeam(client) == TEAM_INFECTED && IsPlayerAlive(client))
	{
		g_iAttempt[client] = 0;
		g_bWasTank[client] = (g_iClass[client] == 7);

		// 只要真的成了坦克就关挫败计时，不管是从哪条路径变过来的
		if (g_bWasTank[client] && g_cvZFrust != null)
		{
			g_cvZFrust.SetInt(0);
			DebugMsg("[evt] 坦克接管成功，已关闭挫败计时");
		}

		// 清掉残留的幸存者角色属性。不清的话客户端仍把自己当幸存者，
		// 击杀播报会变成"队友杀死了我"、还能触发"制服队友"提示
		if (g_cvClearChar.BoolValue)
		{
			SetEntProp(client, Prop_Send, "m_survivorCharacter", -1);
		}

		// 对比服务端队伍与实体上随网络同步的队伍属性
		DebugMsg("[id] client=%d GetClientTeam=%d m_iTeamNum=%d survivorChar=%d",
			client,
			GetClientTeam(client),
			GetEntProp(client, Prop_Send, "m_iTeamNum"),
			GetEntProp(client, Prop_Send, "m_survivorCharacter"));

		LogMsg("[evt] 变身成功 client=%d class=%s", client, g_sClassNames[g_iClass[client]]);
		Notify(client, "[prank] 变身成功：%s", g_sClassNames[g_iClass[client]]);
		return Plugin_Stop;
	}

	g_iAttempt[client]++;

	if (g_iAttempt[client] >= MAX_ATTEMPTS)
	{
		Notify(client, "[prank] 连续 %d 次失败，已停止保活", MAX_ATTEMPTS);
		Notify(client, "  可能原因：特感数量达上限 / 队伍切换被拒 / 生成的实体不可接管");
		Notify(client, "  稍后可重新敲 !s 再试，或先用 !c 清理场上 AI 特感");
		LogMsg("[evt] 达到失败上限，停止");
		g_bActive[client] = false;
		return Plugin_Stop;
	}

	if (g_iAttempt[client] == 3)
	{
		Notify(client, "[prank] 接管连续失败，重试中（%d/%d）", g_iAttempt[client], MAX_ATTEMPTS);
	}

	DebugMsg("[evt] 接管失败（%d/%d）", g_iAttempt[client], MAX_ATTEMPTS);
	return Plugin_Stop;
}

public Action Timer_Watchdog(Handle timer)
{
	if (!g_cvEnable.BoolValue)
	{
		return Plugin_Continue;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_bActive[i] || g_bBusy[i] || !IsClientInGame(i) || IsFakeClient(i))
		{
			continue;
		}

		if (GetGameTime() < g_fNextTry[i])
		{
			continue;
		}

		if (GetClientTeam(i) == TEAM_INFECTED && IsPlayerAlive(i))
		{
			// 正常当坦克时，每秒确认挫败计时是关的（引擎可能自己重置）
			if (g_iClass[i] == 7 && g_cvZFrust != null && g_cvZFrust.IntValue != 0)
			{
				g_cvZFrust.SetInt(0);
				LogMsg("[evt] 挫败计时被重置，已重新关闭");
			}

			continue;
		}

		DebugMsg("[evt] watchdog 触发 client=%d team=%d", i, GetClientTeam(i));
		StartAttempt(i);
	}

	return Plugin_Continue;
}

public Action Cmd_Si(int client, int args)
{
	if (!CanUse(client))
	{
		return Plugin_Handled;
	}

	// 切换流程进行中（0.7 + 0.7 + 0.8 秒）时不要改类别，
	// 否则已经在飞的定时器会拿着新类别去生成
	if (g_bBusy[client])
	{
		Notify(client, "[prank] 正在切换中，等这条流程走完再操作");
		return Plugin_Handled;
	}

	int wantClass = ParseClass(client, args);

	// 已经以某个特感形态活着：先结束这具身体，交给保活流程按新类别重出
	if (g_bActive[client] && GetClientTeam(client) == TEAM_INFECTED && IsPlayerAlive(client))
	{
		g_iClass[client]   = wantClass;
		g_iAttempt[client] = 0;
		g_bWasTank[client] = false;

		Notify(client, "[prank] 换成 %s：先结束当前身体，%d 秒后重出",
			g_sClassNames[wantClass], RoundToNearest(g_cvCooldown.FloatValue));

		ForcePlayerSuicide(client);
		return Plugin_Handled;
	}

	g_iClass[client]   = wantClass;
	g_bWasTank[client] = false;
	g_bActive[client]  = true;
	g_bBusy[client]    = false;
	g_fNextTry[client] = 0.0;
	g_iAttempt[client] = 0;

	Notify(client, "[prank] 开始，目标 %s", g_sClassNames[g_iClass[client]]);

	// 坦克：关掉挫败计时，不然不攻击就会被引擎收回控制权
	if (g_iClass[client] == 7 && g_cvZFrust != null)
	{
		g_cvZFrust.SetInt(0);
		Notify(client, "[prank] 已关闭坦克挫败计时（不会因不攻击丢控制权）");
	}

	Notify(client, "  想换位置：离幸存者远一点按 E 可回到待部署");

	DumpState(client, "起始");
	StartAttempt(client);

	return Plugin_Handled;
}

/* ---------------- 回到幸存者 ---------------- */

int FindSurvivorBot(int exclude)
{
	int best   = 0;
	int bestHp = -1;

	// 优先存活且血量最高的 bot
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == exclude || !IsClientInGame(i) || !IsFakeClient(i))
		{
			continue;
		}

		if (GetClientTeam(i) != TEAM_SURVIVOR || !IsPlayerAlive(i))
		{
			continue;
		}

		int hp = GetClientHealth(i);
		if (hp > bestHp)
		{
			bestHp = hp;
			best   = i;
		}
	}

	if (best > 0)
	{
		return best;
	}

	// 退而求其次：倒地或已死的 bot 也可以接管
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == exclude || !IsClientInGame(i) || !IsFakeClient(i))
		{
			continue;
		}

		if (GetClientTeam(i) == TEAM_SURVIVOR)
		{
			return i;
		}
	}

	return 0;
}

int CountSurvivors()
{
	int n = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && GetClientTeam(i) == TEAM_SURVIVOR && IsPlayerAlive(i))
		{
			n++;
		}
	}
	return n;
}

void ReleaseVictims(int client)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR)
		{
			continue;
		}

		if (L4D2_GetSpecialInfectedDominatingMe(i) != client)
		{
			continue;
		}

		int cls = view_as<int>(L4D2_GetPlayerZombieClass(client));

		switch (cls)
		{
			case 1: L4D_Smoker_ReleaseVictim(i, client);
			case 3: L4D_Hunter_ReleaseVictim(i, client);
			case 5: L4D2_Jockey_EndRide(i, client);
			case 6:
			{
				L4D2_Charger_EndPummel(i, client);
				L4D2_Charger_EndCarry(i, client);
			}
		}

		LogMsg("[evt] back 前解除对 client=%d 的控制（class=%d）", i, cls);
	}
}

public Action Cmd_Back(int client, int args)
{
	if (!CanUse(client))
	{
		return Plugin_Handled;
	}

	g_bActive[client] = false;
	g_bBusy[client]   = false;
	g_bWasTank[client] = false;

	ReleaseVictims(client);

	// 退出时把挫败计时还原，避免影响正常的对抗玩法
	if (g_cvZFrust != null && g_cvZFrust.IntValue == 0)
	{
		g_cvZFrust.SetInt(1);
	}

	Notify(client, "[prank] 正在接管队友 bot");

	ChangeClientTeam(client, 0);
	CreateTimer(0.35, Timer_BackToSurvivor, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);

	return Plugin_Handled;
}

public Action Timer_BackToSurvivor(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	int bot = FindSurvivorBot(client);
	DebugMsg("[evt] back: 找到 bot=%d", bot);

	if (bot > 0)
	{
		// 记下目标 bot 的角色编号，接管后写回客户端，
		// 避免残留的 -1 让 bot 队友不认人
		int botChar = GetEntProp(bot, Prop_Send, "m_survivorCharacter");

		L4D_SetHumanSpec(bot, client);
		L4D_TakeOverBot(client);

		if (botChar >= 0)
		{
			SetEntProp(client, Prop_Send, "m_survivorCharacter", botChar);
			DebugMsg("[evt] back 还原角色属性=%d", botChar);
		}
		CreateTimer(0.5, Timer_VerifyBack, userid, TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	// 没有任何 bot 可接管时不做 ChangeClientTeam，避免凭空多出第 5 人
	if (CountSurvivors() < 4)
	{
		Notify(client, "[prank] 没有 bot 可接管，队伍未满，正常加入");
		ChangeClientTeam(client, TEAM_SURVIVOR);
		CreateTimer(0.4, Timer_Respawn, userid, TIMER_FLAG_NO_MAPCHANGE);
	}
	else
	{
		Notify(client, "[prank] 没有 bot 可接管，已取消回队（避免多出第 5 人）");
		LogMsg("[evt] back 取消：无 bot 且队伍已满");
	}

	return Plugin_Stop;
}

public Action Timer_VerifyBack(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	if (GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client))
	{
		LogMsg("[evt] back 成功，场上幸存者=%d", CountSurvivors());
		Notify(client, "[prank] 已回到队伍，人数和位置未变");
		return Plugin_Stop;
	}

	Notify(client, "[prank] 接管失败，重试一次");
	CreateTimer(0.3, Timer_RetryBack, userid, TIMER_FLAG_NO_MAPCHANGE);

	return Plugin_Stop;
}

public Action Timer_RetryBack(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	int bot = FindSurvivorBot(client);
	if (bot <= 0)
	{
		Notify(client, "[prank] 仍然没有 bot，放弃回队");
		return Plugin_Stop;
	}

	L4D_SetHumanSpec(bot, client);
	L4D_TakeOverBot(client);

	// 接管是异步的，必须等一帧之后再判断，不能当场检查
	CreateTimer(0.5, Timer_VerifyBack2, userid, TIMER_FLAG_NO_MAPCHANGE);

	return Plugin_Stop;
}

public Action Timer_VerifyBack2(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	if (GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client))
	{
		Notify(client, "[prank] 重试成功");
		LogMsg("[evt] back 重试成功");
	}
	else
	{
		Notify(client, "[prank] 重试也失败，可用 retry 重连");
		LogMsg("[evt] back 重试失败");
	}

	return Plugin_Stop;
}

public Action Timer_Respawn(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	if (GetClientTeam(client) == TEAM_SURVIVOR)
	{
		L4D_RespawnPlayer(client, true);
	}

	return Plugin_Stop;
}

/* ---------------- 杂项命令 ---------------- */

public Action Cmd_Cleanup(int client, int args)
{
	if (!CanUse(client))
	{
		return Plugin_Handled;
	}

	int removed = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsFakeClient(i) && GetClientTeam(i) == TEAM_INFECTED && IsPlayerAlive(i))
		{
			ForcePlayerSuicide(i);
			removed++;
		}
	}

	Notify(client, "[prank] 清理了 %d 个 AI 特感", removed);
	return Plugin_Handled;
}

public Action Cmd_Grant(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	// 只有主机能放权
	if (client != 1)
	{
		return Plugin_Handled;
	}

	if (args < 1)
	{
		// 优先：准星对准的玩家
		int aim = FindAimTarget(client);
		if (aim > 0)
		{
			GrantToggle(client, aim);
			return Plugin_Handled;
		}

		Notify(client, "[prank] 已授权的玩家：");

		int n = 0;
		char name[MAX_NAME_LENGTH];
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && g_bAllowed[i])
			{
				GetClientName(i, name, sizeof(name));
				Notify(client, "  %d. %s", i, name);
				n++;
			}
		}

		if (n == 0)
		{
			Notify(client, "  （无，只有你自己能用）");
		}

		Notify(client, "[prank] 用法：对准他敲 !g / !g 名字或编号 / !g all / !g off");
		return Plugin_Handled;
	}

	char arg[64];
	GetCmdArg(1, arg, sizeof(arg));

	if (StrEqual(arg, "all", false))
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i))
			{
				g_bAllowed[i] = true;

				char sid[64];
				if (GetClientAuthId(i, AuthId_Steam3, sid, sizeof(sid)))
				{
					g_smGranted.SetValue(sid, 1);
				}

				Notify(i, "[prank] 主机已授权你使用这些命令");
			}
		}

		Notify(client, "[prank] 已对所有人放权");
		LogMsg("[grant] 主机放权给所有人");
		return Plugin_Handled;
	}

	if (StrEqual(arg, "off", false) || StrEqual(arg, "none", false))
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			g_bAllowed[i] = false;
		}

		g_smGranted.Clear();

		Notify(client, "[prank] 已收回所有授权");
		LogMsg("[grant] 主机收回所有授权");
		return Plugin_Handled;
	}

	int target = FindPlayerByName(arg);
	if (target <= 0)
	{
		Notify(client, "[prank] 找不到玩家 '%s'（可以只打名字的一部分，或直接对准他敲 !g）", arg);
		return Plugin_Handled;
	}

	GrantToggle(client, target);
	return Plugin_Handled;
}

void GrantToggle(int client, int target)
{
	if (target == client)
	{
		Notify(client, "[prank] 你自己本来就能用");
		return;
	}

	g_bAllowed[target] = !g_bAllowed[target];

	char sid[64];
	if (GetClientAuthId(target, AuthId_Steam3, sid, sizeof(sid)))
	{
		if (g_bAllowed[target])
		{
			g_smGranted.SetValue(sid, 1);
		}
		else
		{
			g_smGranted.Remove(sid);
		}
	}

	char tname[MAX_NAME_LENGTH];
	GetClientName(target, tname, sizeof(tname));

	if (g_bAllowed[target])
	{
		Notify(client, "[prank] 已授权 %s", tname);
		Notify(target, "[prank] 主机已授权你使用：!s / !b / !c / !st");
		LogMsg("[grant] 授权给 %s", tname);
	}
	else
	{
		Notify(client, "[prank] 已收回 %s 的授权", tname);
		LogMsg("[grant] 收回 %s 的授权", tname);
	}
}

public Action Cmd_State(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	Notify(client, "[prank] team=%d alive=%s active=%s retry=%d",
		GetClientTeam(client),
		IsPlayerAlive(client) ? "yes" : "no",
		g_bActive[client] ? "yes" : "no",
		g_iAttempt[client]);

	DumpState(client, "查询");
	return Plugin_Handled;
}

public Action Cmd_WhoAmI(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	char sid2[32], sid3[64];
	GetClientAuthId(client, AuthId_Steam2, sid2, sizeof(sid2));
	GetClientAuthId(client, AuthId_Steam3, sid3, sizeof(sid3));

	Notify(client, "[prank] Steam2: %s", sid2);
	Notify(client, "[prank] Steam3: %s", sid3);

	return Plugin_Handled;
}

/* ---------------- 消息屏蔽 ---------------- */

void RefreshBlockCache()
{
	g_bBlockOn = g_cvBlock.BoolValue;
	g_cvBlockName.GetString(g_sBlockName, sizeof(g_sBlockName));
}

public void OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	bool enabled = g_cvEnable.BoolValue;

	if (enabled)
	{
		PrintToServer("[prank] 插件已启用");
		return;
	}

	// 关闭时清空所有保活状态，避免后台还在偷偷刷特感
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bActive[i] && IsClientInGame(i))
		{
			Notify(i, "[prank] 插件已关闭，保活停止");
			LogMsg("[evt] 插件关闭，停止 client=%d", i);
		}

		g_bActive[i]  = false;
		g_bBusy[i]    = false;
		g_iAttempt[i] = 0;
	}

	PrintToServer("[prank] 插件已关闭（命令不再响应）");
}

public void OnWorldDmgChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	SetDamageHooks(g_cvWorldDmg.BoolValue);
}

public void OnBlockCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RefreshBlockCache();
	SetMsgHooks(g_bBlockOn);
}

void SetMsgHooks(bool attach)
{
	if (attach == g_bHooked)
	{
		return;
	}

	static const char names[][] =
	{
		"SayText2",
		"SayText",
		"ChatText",
		"TextMsg",
		"HintText",
		"KeyHintText",
		"RadioText",
		"HudMsg"
	};

	for (int i = 0; i < sizeof(names); i++)
	{
		UserMsg id = GetUserMessageId(names[i]);
		if (id == INVALID_MESSAGE_ID)
		{
			continue;
		}

		if (attach)
		{
			HookUserMessage(id, Hook_AnyMsg, true);
		}
		else
		{
			UnhookUserMessage(id, Hook_AnyMsg, true);
		}
	}

	g_bHooked = attach;
}

public Action Hook_AnyMsg(UserMsg msg_id, Protobuf msg, const int[] players, int playersNum, bool reliable, bool chat)
{
	if (!g_bBlockOn)
	{
		return Plugin_Continue;
	}

	char idName[64];
	if (!GetUserMessageName(msg_id, idName, sizeof(idName)))
	{
		return Plugin_Continue;
	}

	if (StrEqual(idName, g_sBlockName, false) || StrEqual(g_sBlockName, "all", false))
	{
		float now = GetGameTime();
		if (now - g_fLastBlockLog > 2.0)
		{
			g_fLastBlockLog = now;
			LogMsg("[msg] 已拦截 %s（同类省略）", idName);
		}
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

public Action Cmd_Blk(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	if (args < 1)
	{
		Notify(client, "[prank] 用法：!blk TextMsg / HintText / SayText2 / HudMsg / all / off");
		return Plugin_Handled;
	}

	char name[32];
	GetCmdArg(1, name, sizeof(name));

	if (StrEqual(name, "off", false))
	{
		g_cvBlock.SetInt(0);
		Notify(client, "[prank] 已关闭屏蔽");
		return Plugin_Handled;
	}

	g_cvBlock.SetInt(1);
	g_cvBlockName.SetString(name);
	Notify(client, "[prank] 正在屏蔽 %s", name);

	return Plugin_Handled;
}

/* ---------------- 事件 ---------------- */

public void OnClientPutInServer(int client)
{
	if (IsFakeClient(client))
	{
		return;
	}

	// 按 SteamID 恢复授权，避免换图或重连后权限丢失
	char sid[64];
	if (GetClientAuthId(client, AuthId_Steam3, sid, sizeof(sid)))
	{
		int dummy;
		if (g_smGranted.GetValue(sid, dummy))
		{
			g_bAllowed[client] = true;
			Notify(client, "[prank] 你之前的授权仍有效");
			LogMsg("[grant] 恢复授权 %s", sid);
		}
	}

	if (g_bDmgHooked)
	{
		SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamage);
	}
}

void SetDamageHooks(bool attach)
{
	if (attach == g_bDmgHooked)
	{
		return;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
		{
			continue;
		}

		if (attach)
		{
			SDKHook(i, SDKHook_OnTakeDamage, OnTakeDamage);
		}
		else
		{
			SDKUnhook(i, SDKHook_OnTakeDamage, OnTakeDamage);
		}
	}

	g_bDmgHooked = attach;
}

public Action OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage,
	int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (!g_cvWorldDmg.BoolValue)
	{
		return Plugin_Continue;
	}

	// 只处理：攻击者是正在扮演特感的人，受害者是幸存者
	if (attacker <= 0 || attacker > MaxClients || !g_bActive[attacker])
	{
		return Plugin_Continue;
	}

	if (victim <= 0 || victim > MaxClients || GetClientTeam(victim) != TEAM_SURVIVOR)
	{
		return Plugin_Continue;
	}

	if (damage <= 0.0)
	{
		return Plugin_Continue;
	}

	// 只处理普通爪击/坦克挥拳，技能伤害（吐酸、扑击附加、冲撞）必须走原路径，
	// 否则技能会失效——吐酸就是因为这个坏掉的
	bool claw = (damagetype & DMG_SLASH) != 0;
	bool punch = (g_iClass[attacker] == 7) && ((damagetype & DMG_CLUB) != 0);

	if (!claw && !punch)
	{
		return Plugin_Continue;
	}

	// 拦下这份"来自队友"的伤害，改用世界伤害结算。
	// 引擎的友伤提示产生在原伤害处理里，被跳过就不会出现。
	float dmg = damage;
	SDKHooks_TakeDamage(victim, 0, 0, dmg, damagetype, -1, damageForce, damagePosition);

	DebugMsg("[dmg] client=%d -> victim=%d 伤害 %.0f 转为世界伤害", attacker, victim, dmg);

	damage = 0.0;
	return Plugin_Handled;
}

public Action Event_Incapacitated(Event event, const char[] name, bool dontBroadcast)
{
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (attacker <= 0 || attacker > MaxClients || !g_bActive[attacker])
	{
		return Plugin_Continue;
	}

	int mode = g_cvIncapFeed.IntValue;

	if (mode == 2)
	{
		DebugMsg("[incap] 屏蔽 client=%d 的制服播报", attacker);
		return Plugin_Handled;
	}

	if (mode == 1)
	{
		event.SetInt("attacker", 0);
		DebugMsg("[incap] client=%d 的制服播报攻击者改为世界", attacker);
		return Plugin_Changed;
	}

	return Plugin_Continue;
}

public Action Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	bool victimIsUs = (victim > 0 && victim <= MaxClients && g_bActive[victim]);

	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	bool attackerIsUs = (attacker > 0 && attacker <= MaxClients && g_bActive[attacker]);

	if (victimIsUs)
	{
		// 坦克不自动重出：连续刷坦克太显眼，一局一次比较自然。
		// 注意判断的是"是否真的当过坦克"，否则从特感换成坦克途中自杀会被误判
		if (g_bWasTank[victim])
		{
			g_bActive[victim] = false;
			g_bWasTank[victim] = false;

			if (g_cvZFrust != null && g_cvZFrust.IntValue == 0)
			{
				g_cvZFrust.SetInt(1);
			}

			Notify(victim, "[prank] 坦克结束，不再自动重出（想再来一次请敲 !s t）");
			LogMsg("[evt] 坦克死亡，停止保活 client=%d", victim);
		}
		else
		{
			g_fNextTry[victim] = GetGameTime() + g_cvCooldown.FloatValue;
			Notify(victim, "[prank] 你被击倒，%d 秒后自动重出（!b 可停止）",
				RoundToNearest(g_cvCooldown.FloatValue));
		}
	}

	if (!victimIsUs && !attackerIsUs)
	{
		return Plugin_Continue;
	}

	int mode = g_cvKillFeed.IntValue;

	if (mode == 2)
	{
		DebugMsg("[kill] 屏蔽播报 victim=%d attacker=%d", victim, attacker);
		return Plugin_Handled;
	}

	if (mode == 1)
	{
		// 你被杀死 或 你杀死了人，都抹掉播报里的攻击者归属
		event.SetInt("attacker", 0);
		DebugMsg("[kill] 播报攻击者改为世界 victim=%d attacker=%d", victim, attacker);
		return Plugin_Changed;
	}

	return Plugin_Continue;
}

public void OnMapEnd()
{
	// 换图会重置队伍与地图实体，插件侧也要清空状态，
	// 否则新图开局会把上一关还挂着"扮演中"的玩家自动刷成特感
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bActive[i])
		{
			LogMsg("[evt] 换图清理 client=%d", i);
			Notify(i, "[prank] 换图，扮演状态已重置（需要时重新 !s）");
		}

		g_bActive[i]  = false;
		g_bBusy[i]    = false;
		g_iAttempt[i] = 0;
		g_fNextTry[i] = 0.0;
	}

	if (g_cvZFrust != null && g_cvZFrust.IntValue == 0)
	{
		g_cvZFrust.SetInt(1);
	}
}

public void OnClientDisconnect(int client)
{
	g_bActive[client]  = false;
	g_bBusy[client]    = false;
	g_fNextTry[client] = 0.0;
	g_iAttempt[client] = 0;
	g_bAllowed[client] = false;
	g_bWasTank[client] = false;
}

public void OnPluginEnd()
{
	StringMapSnapshot snap = g_smGranted.Snapshot();
	if (snap.Length > 0 && IsClientInGame(1))
	{
		PrintToChat(1, "[prank] 插件已卸载，之前的放权全部失效（重载后需重新 !g）");
	}
	delete snap;

	if (g_cvZFrust != null && g_cvZFrust.IntValue == 0)
	{
		g_cvZFrust.SetInt(1);
	}
}
