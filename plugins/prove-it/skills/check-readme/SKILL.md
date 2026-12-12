---
name: check-readme
description: Check that a README or other Markdown file is true. Use after writing or changing a README, before making a repo public, or when asked whether the docs are right.
argument-hint: "[file]"
allowed-tools: Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/check_readme.rb" *)
---

# Check a README

Wrong docs fail quietly. No test goes red when a file is renamed or a number goes out of date. So check each statement
against the repo, not against what you remember writing.

## 1. Find what is broken

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/check_readme.rb" README.md
```

Each line is a link, file, heading or command that does not exist. Fix the README, unless the README is right and the file
is missing. In that case ask which one to change.

It does not know tasks such as `rake something` or `npm run something`. Run those yourself, or list them and look.

## 2. Prove the claims

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/check_readme.rb" --claims README.md
```

This lists sentences with a number or a word like "always". The script cannot tell whether they are true. For each one, find
proof you can point at: output from a command you ran just now, a test that checks it, or the line of code that does it.

| What you find | What to do |
| --- | --- |
| Proof | Keep it |
| It is different | Write what you measured, and how |
| No proof | Say less, or delete it |

Read the sentences the script did not list too. "It retries failed emails" has no number in it and can still be wrong.

## 3. Follow it as a stranger

Clone the repo into a new, empty folder and run the README's own steps, in order, with nothing extra. If you had to do
something that is not written down, write it down.

If a step costs money, needs a password or changes something outside the folder, do not run it. Ask, or report it as not
checked.

## 4. Report

List each claim with its proof and what you changed. List what you did not check, and why. Never write that the README is
correct if any claim is still unproved.
