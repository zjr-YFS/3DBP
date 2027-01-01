using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Hosting;
using neo_bpsys_wpf.Core.Abstractions.Services;

namespace Bpsys.Plugin.Stage3D;

/// <summary>
/// 把宿主的 BP 选人状态同步给 Godot 舞台（IPC：{"cmd":"picks"}）：
/// 读 ISharedDataService.CurrentGame —— HunPlayer.Character.Name 与 SurPlayerList[].Character.Name，
/// 700ms 比对一次（CurrentGameChanged 事件会立刻唤醒），变了才推。
///
/// 新一局 BO / 新建或导入对局（Game 对象或 Game.Guid 变化）时推 {"cmd":"picks","reset":true}：
/// 舞台会先清空上一局全部旧角色/椅子/导播状态，再按本局选人重新入场；
/// 即使下一局选人与上一局完全相同，也会重新走一遍入场并重置场景，不会留下旧角色。
/// 对局被清空（当前无任何选人）时也会推一次空 picks，让舞台清场。
/// </summary>
internal sealed class BpBridge : IHostedService
{
    private readonly ISharedDataService _shared;
    private readonly StageClient _client;
    private readonly IHostApplicationLifetime _life;
    private readonly string _modelRoot;
    private readonly string _logPath;
    private readonly SemaphoreSlim _wake = new(0, 1);
    private string _last = "";
    private string _lastRound = "";
    private bool _roundKnown;
    private int _lastSession = -1;
    private int _loggedSession = -1;
    private CancellationTokenSource? _cts;

    public BpBridge(ISharedDataService shared, StageClient client, IHostApplicationLifetime life)
    {
        _shared = shared;
        _client = client;
        _life = life;
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        _modelRoot = Path.Combine(appData, "neo-bpsys-wpf", "Plugins", "3DViewerIDV", "wwwroot");
        _logPath = Path.Combine(appData, "neo-bpsys-wpf", "PluginConfigs", "top.plfjy.bpsys.Stage3D", "bp_bridge.log");
    }

    public Task StartAsync(CancellationToken cancellationToken)
    {
        _cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        Log("BpBridge StartAsync");
        try { _shared.CurrentGameChanged += OnCurrentGameChanged; } catch (Exception ex) { Log("subscribe CurrentGameChanged failed: " + ex.Message); }
        _life.ApplicationStarted.Register(() => _ = Task.Run(LoopAsync));
        return Task.CompletedTask;
    }

    public Task StopAsync(CancellationToken cancellationToken)
    {
        try { _shared.CurrentGameChanged -= OnCurrentGameChanged; } catch { }
        return Task.CompletedTask;
    }

    private void OnCurrentGameChanged(object? sender, EventArgs e) => Wake();

    private void Wake()
    {
        try { _wake.Release(); } catch { /* 已有一个待处理唤醒（SemaphoreFullException）或已释放 */ }
    }

    private async Task LoopAsync()
    {
        var token = _cts?.Token ?? CancellationToken.None;
        while (!token.IsCancellationRequested)
        {
            try
            {
                if (_client.Connected) SyncOnce();
            }
            catch (Exception ex)
            {
                Log("sync error: " + ex.Message);
            }
            try { await _wake.WaitAsync(700, token); }
            catch (OperationCanceledException) { break; }
            catch { break; }
        }
    }

    private static string RoundKey(neo_bpsys_wpf.Core.Models.Game? g)
        => g == null ? "" : g.Guid.ToString("N") + "#" + RuntimeHelpers.GetHashCode(g);

    private void SyncOnce()
    {
        // 重新连上舞台（舞台晚启动 / 中途重启过）：缓存作废，把当前选人重新推一遍
        var session = _client.Session;
        if (session != _lastSession)
        {
            _lastSession = session;
            _last = "";
            if (session != _loggedSession)
            {
                _loggedSession = session;
                Log("connected to stage (session " + session + ")");
            }
        }

        var hunter = "";
        var survivors = new List<string>();
        neo_bpsys_wpf.Core.Models.Game? g = null;
        try { g = _shared.CurrentGame; }
        catch { /* 读跨线程模型失败就当本轮没数据 */ }
        if (g != null)
        {
            try
            {
                hunter = g.HunPlayer?.Character?.Name ?? "";
                if (g.SurPlayerList != null)
                {
                    foreach (var p in g.SurPlayerList)
                    {
                        survivors.Add(p?.Character?.Name ?? "");
                    }
                }
            }
            catch
            {
                // 读到一半被 UI 线程改了就按本轮已读到的部分处理
            }
        }
        while (survivors.Count < 4) survivors.Add("");
        if (survivors.Count > 4) survivors.RemoveRange(4, survivors.Count - 4);

        var roundKey = RoundKey(g);
        var hasAny = hunter.Length > 0 || survivors.Exists(x => x.Length > 0);
        var json = JsonSerializer.Serialize(new { hunter, survivors });

        var needReset = false;
        if (!_roundKnown)
        {
            _roundKnown = true;
            _lastRound = roundKey;
        }
        else if (!string.Equals(roundKey, _lastRound, StringComparison.Ordinal))
        {
            _lastRound = roundKey;
            needReset = true;
        }

        if (needReset)
        {
            // 新一局 BO / 新建或导入对局：先让舞台清空上一局角色并重置场景；
            // 即使本局选人与上一局完全相同，也要重新入场。
            _last = hasAny ? json : "";
            _client.SetPicks(hunter, survivors, _modelRoot, reset: true);
            Log($"new round -> reset (hunter={hunter}, survivors={string.Join("/", survivors)})");
            return;
        }

        if (hasAny)
        {
            if (json != _last)
            {
                _last = json;
                _client.SetPicks(hunter, survivors, _modelRoot);
                Log($"picks -> hunter={hunter}, survivors={string.Join("/", survivors)}");
            }
        }
        else if (_last.Length > 0)
        {
            // 对局被清空/重置（没有任何选人）：推空 picks，让舞台清掉残留的旧角色模型
            _last = "";
            _client.SetPicks(hunter, survivors, _modelRoot);
            Log("picks cleared -> stage cleared");
        }
    }

    private void Log(string line)
    {
        try
        {
            File.AppendAllText(_logPath, $"[{DateTime.Now:HH:mm:ss}] {line}\n", System.Text.Encoding.UTF8);
        }
        catch
        {
            // 日志失败不影响同步
        }
    }
}
