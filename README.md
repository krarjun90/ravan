<p align="center">
  <img src="art/ravan-icon.svg" width="180" alt="Ravan logo: ten gold crowned skulls with glowing eyes">
</p>

# Ravan

A macOS menu bar app that brings questions from AI agents to you and takes your answer back to them.

<p align="center">
  <img src="art/demo.gif" width="800" alt="Demo: four agents ask questions. One withdraws its question. You answer the others from the menu bar, and the agents continue.">
</p>

- An agent asks. You get a macOS notification with its choices and a reply field.
- The menu bar icon shows how many questions wait for you. Click it to open the drawer.
- If the agent no longer needs an answer, it withdraws the question and the question clears itself.
- Answered and cleared questions stay in History for 7 days. Right-click the icon to open it.

All data stays on this Mac, in `~/Library/Application Support/Ravan`.

## Install

You need macOS 14 or later and the Apple command line tools (`xcode-select --install`). Run this in a terminal:

```
curl -fsSL https://raw.githubusercontent.com/krarjun90/ravan/main/install.sh | bash
```

It does these steps:

1. It clones the repo to `~/ravan`. If the repo is already there, it gets the latest release.
2. It builds the app on your Mac and copies it to `/Applications`.
3. It connects your agents. It shows each change and asks before it makes it: start at login, the `ravan` command,
   the tools for Claude Code, Codex, Cursor and Gemini CLI if you have them, and a short rule that tells agents
   when to ask. Cursor has no file for that rule, so there you say "ask me through Ravan".
   For Claude Code it also adds hooks that make sure Claude reads your answers, and that catch questions left in the chat.

Then allow notifications for Ravan when macOS asks, and restart open agent sessions.

To use another folder:

```
curl -fsSL https://raw.githubusercontent.com/krarjun90/ravan/main/install.sh | RAVAN_DIR=~/code/ravan bash
```

From a clone that you made yourself, run `scripts/install.sh` and then
`/Applications/Ravan.app/Contents/Helpers/ravan install`.

## Update

Ravan asks GitHub once a day if there is a new release, and tells you. To update, right-click the menu bar icon and
choose **Update to ...**. Ravan builds the new version on your Mac, replaces the app and restarts. Waiting questions
are kept. If the build fails, the old version stays.

You can also choose **Check for Updates** in the same menu, or run the install command again. To turn off the daily
check:

```
defaults write local.arjun.ravan checkForUpdates -bool false
```

## Try it

Give your agent a task with a real decision in it:

> Find duplicate photos in ~/Pictures. Before you delete anything, ask me through Ravan what to do with them.

> Suggest three names for my travel blog, ask me through Ravan which one I prefer, then add it to the header.

> Get the release ready. When all tests pass, ask me through Ravan if you may deploy.

Good questions for Ravan are short and have a clear effect:

| Question | Choices |
|---|---|
| Deploy the new checkout today? | Tonight at 10 PM, Deploy it now, Wait until Monday |
| Delete the 1,240 duplicate photos? | Move them to Trash, Delete them for good, Keep them |
| Two tests fail on the main branch too. What now? | Fix them first, Ignore them, Stop |
| What should the blog be called? | None, you type the answer |

## When Claude forgets to ask

Claude Code sometimes ends its reply with a question in the chat and does not use Ravan. `ravan install` can add a
Stop hook for this:

1. Claude finishes a reply. The hook waits 60 seconds.
2. If you did not reply in the terminal, a small Claude model (Haiku) reads that last reply. If Haiku is not available, the
   model of your session does it. It runs with your own Claude
   Code login, so it counts toward your usage.
3. If Claude needs an answer to continue, Ravan asks you, and your answer wakes Claude. Finished reports and closing
   offers ("Want me to also add tests?") are not sent.
4. If you reply in the terminal first, the question goes away.

To change the time, add `"--after", "120"` to the `args` of the hook in `~/.claude/settings.json`. To remove the
hook, delete its entry there.

## When Claude does not wait for your answer

Claude can ask through Ravan, end its turn, and never read your answer. `ravan install` can add two hooks for this:

- **Stop:** if a question from the session is open and nobody waits for it, Claude is told once per turn to wait or to
  withdraw it. If you answered already, Claude gets the answer.
- **SessionStart:** when you resume a session, Claude hears about answers it did not read and questions that closed when
  the session ended.

These hooks read only Ravan's own list of questions. They do not use a model.

## Use it from a script

A script can ask you too. It stops until you answer, and you do not have to watch the terminal:

```
npm test
answer=$(ravan ask "Tests finished. Deploy to staging?" --choice "Yes" --choice "No" --wait)
if [ "$answer" = "Yes" ]; then
  ./deploy-staging.sh
fi
```

Run `ravan help` for the other commands.

## Develop

`swift test` runs the tests. Set `RAVAN_HOME` to a short folder path to keep test data apart from your own.

To publish a release from `main`, with the GitHub CLI signed in:

```
scripts/release.sh 1.2.0 "What is new in this version."
```

It runs the tests, sets the version, and pushes the tag and the GitHub release. Users get only releases, not each push.
