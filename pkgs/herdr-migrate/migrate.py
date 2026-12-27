"""Conservative Linux front end for the AWS Labs TUI placement and RPC helpers."""
import argparse
import fcntl
import json
import os
import re
import sys
from collections import Counter
from contextlib import closing
from pathlib import Path

import upstream as tui

UUID = re.compile(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")


def rollout_ids(pids, cwd):
    """Only the foreground Codex CLI's open main rollout, never its child tasks."""
    root = (Path(os.getenv("CODEX_HOME", Path.home() / ".codex")) / "sessions").resolve()
    found = set()
    for pid in pids:
        proc = Path("/proc") / str(pid)
        try:
            if (proc / "comm").read_text().strip() != "codex":
                continue
            files = list((proc / "fd").iterdir())
        except OSError:
            continue
        for fd in files:
            try:
                path = fd.readlink()
                if not path.match("rollout-*.jsonl") or not path.resolve().is_relative_to(root):
                    continue
                if not path.is_file():
                    continue
                with path.open("rb") as f:
                    record = json.loads(f.readline(1048576))
                meta = record["payload"]
                sid = meta["id"]
                if (record["type"] == "session_meta" and UUID.fullmatch(sid)
                        and path.stem.endswith("-" + sid)
                        and meta.get("source") in ("cli", "vscode")
                        and os.path.samefile(meta["cwd"], cwd)):
                    found.add(sid)
            except (OSError, KeyError, TypeError, ValueError):
                continue
    return found


def children(pid):
    """pnpm's foreground process is node, with the native Codex binary below it."""
    if not pid:
        return
    todo = [int(pid)]
    seen = set()
    while todo:
        pid = todo.pop()
        if pid in seen:
            continue
        seen.add(pid)
        yield pid
        try:
            for child_file in Path(f"/proc/{pid}/task").glob("*/children"):
                try:
                    todo.extend(map(int, child_file.read_text().split()))
                except OSError:
                    continue
        except OSError:
            continue


def identity(pane, info, cwd):
    session = pane.get("agent_session") or {}
    name = pane.get("agent") or session.get("agent")
    if not name:
        return "shell", None
    sid = session.get("value") if session.get("kind") == "id" else None
    if name == "codex":
        pids = [p["pid"] for p in info.get("foreground_processes", [])]
        ids = rollout_ids(pids, cwd)
        if len(ids) != 1 or (sid and sid not in ids):
            return name, None
        sid = ids.pop()
    return name, sid if sid and UUID.fullmatch(sid) else None


def launch(pane, kind, sid):
    # Never replay old flags, a positional prompt, HERDR_PANE_ID or an arbitrary command.
    if kind == "shell":
        return []
    if kind not in ("claude", "codex") or not sid or not UUID.fullmatch(sid):
        return None
    if pane.get("agent_status") not in ("idle", "done"):
        return None
    if kind == "codex":
        return ["codex", "--no-daemon", "resume", sid]
    return ["claude", "--resume", sid]


def layout(doc, plan, terminals):
    """Append only missing spaces/tabs. Leave app edits and unrelated items alone."""
    spaces = doc.setdefault("spaces", [])
    for sp in plan:
        space = next((s for s in spaces if s["id"] == sp["space_id"]), None)
        for tab in sp["tabs"]:
            panes = tab["panes"]
            if not panes or any(p["from"] not in terminals for p in panes):
                continue
            if space is None:
                space = dict(id=sp["space_id"], name=sp["name"], folder=panes[0]["cwd"], tabs=[])
                spaces.append(space)
            tid = tab["herdr_tab"]
            if any(t["id"] == tid for t in space["tabs"]):
                continue
            blocks = []
            for p in panes:
                addr = terminals[p["from"]]["address"]
                blocks.append(dict(id="pm" + addr, type="block", content={"terminal": addr}))
            space["tabs"].append(dict(id=tid, name=tab["name"],
                                      root=dict(id=tid, type="row", children=blocks)))
    return doc


def indexed(hc):
    terms = [t for t in tui.list_all(hc) if "/" not in t["address"]]
    result = {}
    for t in terms:
        key = t["labels"].get(tui.LABEL_FROM)
        if key:
            if key in result:
                raise SystemExit("Duplicate source labels in Core, check hc ls first")
            result[key] = t
    return result


def contains_terminal(node, address):
    if (node.get("content") or {}).get("terminal") == address:
        return True
    return any(contains_terminal(child, address) for child in node.get("children", []))


def verify(t, kind, sid, cwd):
    if t["state"] != "live" or not t.get("pid"):
        return False
    if kind == "codex":
        return bool(sid) and sid in rollout_ids(children(t["pid"]), cwd)
    if kind == "claude":
        return bool(sid) and sid in (t.get("foreground") or {}).get("argv", [])
    return t["cwd"] == cwd


def migrate(args):
    raw = tui.herdr_json(["--session", args.tui_session, "api", "snapshot"])
    snap = tui.snapshot_body(raw)
    src = {p["pane_id"]: p for p in snap["panes"]}
    selected = set(args.pane or src)
    if not selected or selected - src.keys():
        raise SystemExit("No matching TUI panes")
    if not tui.core_socket_exists(args.hc_session):
        raise SystemExit("Start the target core with hc server start first")
    with closing(tui.Hc(args.hc_session)) as hc:
        before = indexed(hc)
        existing = tui.existing_placement(list(before.values()))
        plan = tui.build_plan(args.tui_session, snap, {}, existing, "", shell_only=True)
        counts = Counter()
        if args.verify:
            doc = hc.call("doc.get", {"name": tui.APP_DOC})["value"] or {}
            tabs = {(s["id"], t["id"]): t for s in doc.get("spaces", []) for t in s["tabs"]}
        for space in plan:
            for tab in space["tabs"]:
                for p in tab["panes"]:
                    pid = p["pane_id"]
                    if pid not in selected:
                        continue
                    pane = src[pid]
                    info = tui.process_info(args.tui_session, pid)
                    if not info or not os.path.isdir(p["cwd"]):
                        raise SystemExit(f"{pid}: no foreground information or missing directory")
                    kind, sid = identity(pane, info, p["cwd"])
                    argv = launch(pane, kind, sid)
                    t = before.get(p["from"])
                    address = ""
                    if t:
                        address = t["address"]
                        state = "verified" if verify(t, kind, sid, p["cwd"]) else "check"
                        if args.verify:
                            dest = tabs.get((space["space_id"], tab["herdr_tab"]), {})
                            if not contains_terminal(dest.get("root", {}), address):
                                state = "check"
                    elif argv is None:
                        state = "deferred"
                    elif args.verify:
                        state = "missing"
                    elif args.apply:
                        # Check for a newly busy or replaced source before each launch.
                        now = tui.snapshot_body(tui.herdr_json(
                            ["--session", args.tui_session, "api", "snapshot"]))
                        live = next((v for v in now["panes"] if v["pane_id"] == pid), {})
                        fields = ("terminal_id", "agent", "agent_session", "agent_status", "cwd", "foreground_cwd")
                        if any(pane.get(k) != live.get(k) for k in fields):
                            raise SystemExit(f"{pid}: changed, rerun the plan")
                        fresh = tui.process_info(args.tui_session, pid)
                        if not fresh or identity(live, fresh, p["cwd"]) != (kind, sid):
                            raise SystemExit(f"{pid}: foreground changed, rerun the plan")
                        params = tui.run_params(space, tab, p)
                        if argv:
                            # Pass arguments literally and return to the login shell on exit.
                            params["argv"] = ["/bin/sh", "-c",
                                '"$@"; exec "$SHELL" -l', "herdr-migrate", *argv]
                        else:
                            params["argv"] = []
                        params["labels"]["where"] = space["name"] + " / " + tab["name"]
                        result = hc.call("terminal.run", params)
                        address = result["address"]
                        state = "created"
                    else:
                        state = "planned"
                    counts[state] += 1
                    print(pid, kind, state, address, flush=True)
        if args.apply:
            current = indexed(hc)
            read = hc.call("doc.get", {"name": tui.APP_DOC})
            doc = read["value"] or {}
            old = json.dumps(doc)
            if json.dumps(layout(doc, plan, current)) != old:
                hc.call("doc.set", {"name": tui.APP_DOC, "value": doc, "version": read["version"]})
        print(dict(counts))
        return int(bool(counts["check"] or counts["missing"] or counts["deferred"]))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    group = cli.add_mutually_exclusive_group()
    group.add_argument("--dry-run", action="store_true", help="show the plan (default)")
    group.add_argument("--apply", action="store_true", help="create missing terminals, leaving TUI open")
    group.add_argument("--verify", action="store_true", help="check live terminals and session identity")
    cli.add_argument("--pane", action="append", help="restrict to a TUI pane ID (repeatable)")
    cli.add_argument("--tui-session", default="default")
    cli.add_argument("--hc-session", default="default")
    args = cli.parse_args()
    # Do not leak the invoking pane into Core or another named TUI.
    for name in list(os.environ):
        if name.startswith(("HERDR_", "HC_")):
            os.environ.pop(name)
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    with (runtime / "herdr-migrate.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return migrate(args)


if __name__ == "__main__":
    sys.exit(main())
