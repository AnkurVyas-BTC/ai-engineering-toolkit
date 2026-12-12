---
name: check-push
description: Check what a git push would publish before pushing. Finds keys and passwords anywhere in the unpushed history, private files, leftover debuggers, and commits made with the wrong account. Use before a first push, before making a repo public, or when asked to push.
allowed-tools: Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/check_push.rb" *) Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/check_push.rb")
---

# Check a push

A push cannot be taken back. Once a key has been public for a moment, treat it as stolen.

## 1. Check

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/check_push.rb"
```

It reads every commit and message that the remote does not have yet. A key that was added and then removed is still in there.

This checks a plain `git push`. For another push, add the same words: `check_push.rb origin my-branch`.

Before a repo goes public, check everything, including what was pushed while it was private:

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/check_push.rb" --history
```

| It says | What to do |
| --- | --- |
| looks like a key | Stop and tell the user. Do not push. Do not rewrite history without their yes |
| is a private file | The same. Then add it to `.gitignore` |
| is already on another remote | Ask the user if this remote may have it too. The other one may be private |
| still has a debugger, or a merge conflict marker | Fix it in a new commit |
| has not committed to this repo before | Ask the user if this is the right account. Work and personal accounts are easy to mix up |

If a key was ever pushed, deleting it is not enough. The user has to replace it with a new one where it was made. Say so.

## 2. Look at what a script cannot judge

- **Who and where.** Compare `git config user.email` with `git remote -v`. Does this account belong with that repo?
- **Names.** If the repo is or will be public, search the diff for company names, customer names and internal addresses.
- **The message.** Does each commit message say what its commit does?

## 3. Push only what the user asked for

Push the branch they named, to the remote they named. A yes to one push is not a yes to the next. Never use `--force`
unless they asked for it in those words.

Make the push a command of its own. Do not join it to a commit or a branch change, because then there is nothing to check yet.

This plugin also runs the script by itself when you are about to push. If it stops a push, do not look for another way to
push. Show the user what it said.
