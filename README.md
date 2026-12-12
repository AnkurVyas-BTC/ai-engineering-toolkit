# AI Engineering Toolkit

An AI coding agent says "done" in the same confident voice whether it is done or not. This is a plugin for
[Claude Code](https://code.claude.com/docs) that makes it show proof.

Each skill is two things: instructions for the agent, and a small script that checks. The agent can misread instructions.
It cannot talk a script out of its answer.

| Skill | What its script finds | Planted problems found | False alarms |
| --- | --- | --- | --- |
| `check-readme` | Links, files, headings and commands that do not exist | 5 of 5 | 0 |
| `check-jobs` | Background jobs that start before the data is saved, or hide their own errors | 3 of 3 | 0 |
| `check-queries` | The same database query run again and again in one request | 3 of 3 | 0 |
| `check-labels` | Test sets for AI features that would give a misleading score | 6 of 6 | 0 |
| `check-push` | Keys anywhere in the unpushed history, private files, debuggers, the wrong account | 4 of 4 | 0 |

The last two columns come from a small example app with problems planted in it, next to things that look wrong and are fine.
The tests check these numbers. I planted the problems myself, so they show that the scripts work, not that they catch
everything. What they miss is [listed below](#limits).

## See it work

You need Ruby 3.3 or newer and git. This uses no AI model and no network:

```
git clone https://github.com/AnkurVyas-BTC/ai-engineering-toolkit.git
cd ai-engineering-toolkit
bin/demo
```

```
check-jobs
  Jobs that start before the data is saved, or hide their own errors
  $ find_risky_jobs.rb app
    app/jobs/overdue_job.rb:8  perform hides this error, so the queue will never retry it
    app/models/loan.rb:4  after_create queues a job before the commit. Use after_commit
    app/models/loan.rb:12  deliver_later runs before the transaction commits. ApplicationJob's setting does not cover mail
  Found 3 of 3 planted problems. False alarms: 0.
```

The last line of that output is a real trap. Rails can hold a job back until the transaction commits, and most apps switch
that on in `ApplicationJob`. Emails sent with `deliver_later` use a different job class, so they are not held back. I found
this while building [rails-engineering-patterns](https://github.com/AnkurVyas-BTC/rails-engineering-patterns).

## Install

In Claude Code:

```
/plugin marketplace add AnkurVyas-BTC/ai-engineering-toolkit
/plugin install prove-it@ai-engineering-toolkit
```

Claude then uses a skill when it fits the task. You can also start one yourself, such as `/prove-it:check-readme`.

To use one skill without the rest, copy its folder from [`plugins/prove-it/skills`](plugins/prove-it/skills) to
`~/.claude/skills`. Every script is a single file with no gems to install, so you can also run it without any agent:

```
ruby plugins/prove-it/skills/check-readme/scripts/check_readme.rb README.md
```

## Putting them together

**`/prove-it:prove`** is a workflow for the end of a piece of work. The agent lists what it claims, runs the checks that fit,
and sends the claims to a second agent, [the doubter](plugins/prove-it/agents/doubter.md). The doubter starts with no memory
of the work and is told to show that each claim is false. It is not told what the first agent believes, because an agent that
knows the expected answer tends to agree with it. You get a table: proved, not proved or wrong.

**The push hook** looks at every command that Claude is about to run. If the command pushes, the hook works out which branches
or tags go to which remote, and checks those. It stops a push that would publish a key. It asks you when something else looks
odd, or when it cannot tell what the command pushes. Before the first push from a repo it shows which account the commits
belong to. A skill is advice that an agent may forget. A hook does not wait to be remembered.

## What has been tested

- **The scripts**: yes, with Minitest, on Ruby 3.3, 3.4 and 4.0. `check-push` is also tested on Ruby 2.6, the version that comes
  with macOS, because the hook depends on it.
- **The README check**: also run on the READMEs of 208 installed Ruby gems. It did not crash. It found five links to missing
  headings. Four were real mistakes, one of them in Devise 4.9.4, and one was a false alarm that is now fixed. The other things
  it reported were mostly files that gems leave out of the installed copy, so they say little about false alarms.
- **The push check**: also timed on a made-up repo with 50,000 unpushed commits. It took 19 seconds on my laptop. The hook
  gives up after 20 seconds and asks you.
- **The plugin files**: they pass `claude plugin validate --strict`, and a test runs the hook with the kind of input that
  Claude Code sends. In a live session, the hook also stopped two pushes of a fake key and let a clean push through.
- **Whether the skills make an agent better**: not measured yet. [`evals`](plugins/prove-it/evals) has six cases that compare
  Claude with and without the plugin. Running them uses your Claude account:

```
claude plugin eval plugins/prove-it --scaffold --allow-tools Bash
```

## Limits

- `check-jobs` looks inside one method or block at a time. It misses a job queued by a method that is called from a
  transaction somewhere else. The skill tells the agent to read every job for that reason.
- `check-jobs` expects the queue to be outside the app's database, such as Redis, or Solid Queue in a database of its own. If
  your jobs are in the same database as your data, they are saved together, and its "before the commit" reports do not apply.
- `check-push` knows keys by their shape, and only the kinds listed in
  [the script](plugins/prove-it/skills/check-push/scripts/check_push.rb). It does not read files that git treats as binary, or
  the messages of tags. It is not a replacement for a full secret scanner.
- The hook sees commands that Claude runs, not ones you type yourself. It misses a push made by another program, such as
  `rake release`, a git alias or a script of your own. It only watches the Bash tool, so not PowerShell on Windows.
- If Ruby is missing, the hook cannot run and Claude Code carries on without it.
- `check-readme` does not know whether a task exists, such as `rake something` or `npm run something`. It says nothing about a
  path if its first folder does not exist here. On macOS it misses a file name with the wrong capital letters.
- `check-queries` needs a development log. Rails does not log queries in production by default.
- `check-jobs` and `check-queries` are for Rails. The other three work in any repo.

## Make your own

The pattern is small enough to copy:

1. Pick one mistake that an agent has made more than once.
2. Write a script that finds it, with exit code 1 when it does.
3. Plant the mistake in an example, next to something similar that is fine. Check that the script can tell them apart.
4. Write the skill: run the script, fix what it finds, show the output, and say what was not checked.

To work on this repo, run `bundle install` and then `bundle exec rake`.

## Licence

[MIT](LICENSE). The example app is made up.
