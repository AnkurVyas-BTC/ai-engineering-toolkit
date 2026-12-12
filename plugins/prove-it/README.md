# prove-it

Skills that make a coding agent show proof before it says "done". Each one has instructions for the agent and a small Ruby
script that does the checking.

| Skill | Use it |
| --- | --- |
| `check-readme` | After writing a README, or before making a repo public |
| `check-jobs` | When writing or reviewing Rails background jobs |
| `check-queries` | When a Rails page is slow, or before saying that it is faster |
| `check-labels` | When building or reading evals for an AI feature |
| `check-push` | Before a push, or before making a repo public. A hook also runs it when Claude is about to push |
| `prove` | At the end of a piece of work. You start it with `/prove-it:prove` |

You need Ruby 3.3 or newer. The push check also works on Ruby 2.6. There are no gems to install, and the scripts do not use the
network.

The hook can stop a push that would publish a key. It asks you about unfamiliar accounts, debuggers, first pushes and commands
it cannot read. It starts a small Ruby program before each shell command, which took about 40 ms on my laptop. To turn it off,
disable the plugin or copy only the skills you want.

Examples, tests and limits are in the [main README](https://github.com/AnkurVyas-BTC/ai-engineering-toolkit).
