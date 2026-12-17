# Agent Board

A small floating panel for the Mac that shows every Claude Code session, what it is doing, and when it needs you.

## Run it

```bash
./scripts/build-app.sh && open "Agent Board.app"
```

Right-click the panel to quit. Tests: `./scripts/test.sh`.

## What it reads

Each running Claude Code session writes `~/.claude/sessions/<pid>.json`. The panel reads those once a second, groups them by project (worktrees join their project) and shows which are working. It never reads the `.key` files beside them.
