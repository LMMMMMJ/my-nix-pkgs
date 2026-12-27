# 将 Herdr TUI 的窗口带到 Herdr Core

Linux 上直接以原用户 SSH 登录。保留运行中的 TUI、配置和会话日志备份。确保 PATH 中能找到原来的 Codex 或 Claude CLI，Codex 要支持 `--no-daemon`。本仓库同时提供 `herdr`、`hc` 和 `herdr-migrate`。

```bash
hc server start
herdr-migrate --dry-run
herdr-migrate --pane w2:p1 --apply
herdr-migrate --pane w2:p1 --verify
hc ls
```

用实际的 pane ID 替换例子。用 Herdr App 或 `hc attach t1` 核对对应的终端、目录和对话，再批量运行。若客户端要求审核 hook，请在确认来源后自行批准。

```bash
herdr-migrate --apply
herdr-migrate --verify
```

- 默认源和目标 session 均为 `default`，可分别指定 `--tui-session` 和 `--hc-session`。迁移前先启动对应的 Core。默认仅预览。
- 工具复用 [AWS Labs 的迁移脚本](https://github.com/awslabs/cli-agent-orchestrator/blob/119b3f5981cc8b723a4ccb795153c88dd2b3d3da/scripts/herdr_tui_to_app.py) 读取快照、分配标签并通过本地 RPC 创建终端。按原工作区和标签页写入 Herdr App 文档。多窗格采用横排，保留用户改过的名称。
- 普通终端在原目录重建 shell，不重放命令、内存、滚屏或未提交输入。仅对空闲且有确定 ID 的 Claude 或 Codex 执行 resume。Codex 还要核对前台进程打开的主会话日志，无法唯一确认时跳过。不要同时在新旧终端向同一会话发消息。
- `deferred` 表示需要等任务结束或确认身份，`missing` 表示目标缺失，`check` 表示目标仍在启动或需要检查。上述情况退出码为 1。重复执行按来源标签去重，遇到旧标签指向已结束的终端时先人工检查。`--verify` 会检查运行状态和会话身份。旧 TUI 保持运行，确认接管后再自行关闭旧窗口。
