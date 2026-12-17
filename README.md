# Agent Board

A small floating panel for the Mac that shows every Claude Code session, what it is doing, and when it needs you.

## Run it

```bash
./scripts/build-app.sh && open "/Applications/Agent Board.app"
```

This installs it in Applications. It opens at login (right-click → **Open at login** to turn that off). Right-click the panel to quit. Tests: `./scripts/test.sh`.

## What it reads

Each running Claude Code session writes `~/.claude/sessions/<pid>.json`. The panel reads those once a second, groups them by project (worktrees join their project) and shows which are working. It never reads the `.key` files beside them.

## Steps and progress

Click **Turn on steps** on the panel to add a small hook to `~/.claude/settings.json` (a copy of the original is kept as `settings.json.agentboard-backup`). Right-click → **Turn off steps** removes it again, leaving your other settings alone.

The hook (`agentboard-hook`, inside the app) runs in the background on each tool call, at the end of each turn and when a session ends. It saves only the session's task-list steps and a short action such as "Editing Board.swift" to `~/Library/Application Support/AgentBoard/steps/`. If a turn ends on a question, it saves that question too, and waits in the background for your reply. Requests and replies are kept as small files only until they are collected. It never saves file contents or other messages, and it never sends anything anywhere. If it ever stops working, sessions carry on as normal and the panel shows **Steps paused · Turn back on**.

Each session is an explorer crossing a world (mountains, jungle, sea, snow or space). Every step done plants a green flag and moves him on; long task lists are shown 3 to 6 steps at a time. A session without a task list wanders, with no flags or count. When a session needs you, its explorer turns orange and panics. Idle sessions rest at the camp at the bottom; click the line above it to see which they are.

The drawings are in `Resources/scenes.js`; `node scripts/check-scenes.mjs` checks them. They stop when the panel is tucked away, and stand still when the Mac is set to reduce motion.

## Approvals

With steps on, the hook also catches Claude's approval requests. If the panel is running, a speech bubble with the exact command or file opens under that session's explorer. You get a Mac notification; clicking it brings the panel out. If the panel is tucked away, the explorer jumps up and down beside the tab; click him to bring the panel back.

- **Approve** answers yes, once. **Deny** answers no. **Always allow** (only when Claude offers it) adds Claude's own "don't ask again" rule.
- Only your click or typing answers. Nothing is ever approved or answered automatically.
- A question card (choices) opens as a bubble too. Click a choice, or type something else. Once you start, you have a minute after each click or key press. **Answer in the session** hands it back at once. A plan to approve can only be answered in the session, so its button opens it.
- When a session's last message ends with a question ("Shall I merge it?"), the bubble offers **Not yet** and **Yes, merge it**, or a box to type in. The words you click or type are exactly what Claude gets, marked as your reply from this panel. If a reply doesn't arrive, the panel says so and the question comes back.
- If you don't answer within 30 seconds, or the panel isn't running, the request goes to the session's normal prompt as usual.

## Pull requests

Every 30 seconds the panel finds the branch each session's folder is on and asks GitHub, through the `gh` tool you're signed in with, for that repo's open pull requests. A session with an open pull request moves out of the idle list and shows "PR #12 · checks 3 of 5", "checks failed: test" or "ready to merge"; click it to open the pull request.

Notifications come only when something needs you: checks that failed (a Vercel preview refused by Vercel's daily build limit doesn't count), a pull request that's ready while its session waits for your yes, and a merge.

## iPhone widget

Right-click → **Share with iPhone widget** (on once a gist is set up). Each minute the panel uploads a small status file to a secret GitHub gist through `gh`: session names, project, state (needs you, working, waiting on checks), current step, steps done, and pull request checks. Never commands, file contents, messages or approval details. A secret gist isn't listed anywhere, but anyone with its address can read it.

Set the gist with `defaults write app.agentboard.panel gistId <id>`. The widget itself is made with Claude's iPhone widget builder and is not part of this repo.
