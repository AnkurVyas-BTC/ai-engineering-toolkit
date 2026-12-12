---
name: prove
description: Check every claim about the current work and report which are proved, not proved or wrong.
argument-hint: "[what to check: a file, a branch, or the last answer]"
disable-model-invocation: true
---

# Prove it

Check this: $ARGUMENTS

If nothing is named above, check what you have said about the current work, including the commit messages on this branch.

## 1. List the claims

Write each claim as one short sentence that could be false. "Improved the import" is not a claim. "The import runs 6 queries
for 2,000 rows" is. Include the ones you are sure about, because those are the ones nobody checks.

## 2. Run the checks that fit

| The work touches | Use |
| --- | --- |
| A README or other docs | `check-readme` |
| Background jobs | `check-jobs` |
| Database queries, or any claim about speed | `check-queries` |
| Evals, prompts or accuracy numbers | `check-labels` |
| Commits that are about to be pushed | `check-push` |

Then run the project's own tests and read the output.

## 3. Ask someone who does not know your answer

Send the list of claims to the `prove-it:doubter` agent. Give it the claims and where the code is. Do not tell it which ones
you believe, what you ran or what you found. If it knows your answer, it will tend to agree with you.

## 4. Settle each claim

| Result | When |
| --- | --- |
| Proved | There is output from a command that was run after the last change |
| Not proved | Nobody could check it. Say what it would take |
| Wrong | The output says something else. Show it |

If you and the doubter disagree, run the command again and believe the output.

## 5. Report

Show a table: claim, result, proof. Put the wrong ones first. Offer to fix them, or to reword the claims that cannot be proved.
Do not add a summary that sounds more certain than the table.
