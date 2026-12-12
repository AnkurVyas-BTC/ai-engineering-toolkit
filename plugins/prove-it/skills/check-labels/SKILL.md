---
name: check-labels
description: Check a labelled test set (evals, golden answers) for an AI feature before trusting a score from it. Use when building evals for a prompt, agent or classifier, when comparing two models, or when someone quotes an accuracy number.
argument-hint: "[file]"
allowed-tools: Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/check_labels.rb" *)
---

# Check a test set for an AI feature

A score is only as good as the answers it is marked against. Check the answers first.

## 1. Check the set

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/check_labels.rb" evals/questions.json
```

It reads YAML, JSON, JSON Lines and CSV. If it cannot find the fields, name them with `--input` and `--label`.

It tells you two things people often skip:

- **What you get for doing nothing.** If 65% of the cases have the same label, a program that always gives that answer
  scores 65%. Put this number next to every score you report.
- **How sure the score is.** 90% on 20 cases could really be anything from 70% to 97%. Two models that far apart may be
  equally good.

If most of the answers are different, it reads them as free text and only looks for gaps and repeated inputs.

## 2. Fix the labels before the prompt

- Two cases with the same input and different labels mean that people disagree. Agree on the rule, write it down, then
  label again.
- Read ten cases yourself without looking at the labels, and compare. If you and the labels disagree, so will the model.
- Write down what each label means, in one sentence each. If you cannot, the model cannot learn it from you.
- Add the awkward cases: messages that fit two labels, typos, other languages, and messages that try to give the model
  orders.

## 3. Keep the score honest

- Do not change the prompt while looking at the same cases that you report a score on. Keep some aside.
- Run each case more than once. Answers vary.
- Count a crash or an unreadable answer as wrong. Do not leave it out.
- For an agent that can act, count what it tried to do as well as what got through.

## 4. Report

Give the score, the do-nothing score, the number of cases, the date and the exact model. If the gap between two models is
smaller than the uncertainty, say that this test cannot tell them apart.
