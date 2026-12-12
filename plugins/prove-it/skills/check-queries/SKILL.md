---
name: check-queries
description: Find repeated database queries (N+1) in a Rails app from its log, and prove a fix with query counts. Use when a page or job is slow, when reviewing code that loops over records, or before saying that something is faster.
argument-hint: "[log file]"
allowed-tools: Bash(ruby "${CLAUDE_SKILL_DIR}/scripts/find_repeated_queries.rb" *)
---

# Check database queries

Do not guess from the code which page is slow. Run it and count.

## 1. Make a log worth reading

Load the page or run the job in development, with at least 20 records on it. With two records, a query per record looks
harmless. Use data that the app's own seeds or factories create. Never copy production data to do this.

## 2. Count

```sh
ruby "${CLAUDE_SKILL_DIR}/scripts/find_repeated_queries.rb" log/development.log
```

It shows each query that ran five times or more in one request or job, and the line of code that ran it. Write down the
total before you change anything.

## 3. Choose the fix that fits

| The line does this | Fix |
| --- | --- |
| Reads an association inside a loop | `preload` it where the list is loaded |
| Counts an association inside a loop | One grouped `count`, or a counter cache |
| Saves one record at a time | `insert_all` or `upsert_all`. They skip validations, so check the rows first |
| Looks up the same record again | Load it once and pass it in |

Add `strict_loading` to lists that must stay fixed. A missing association then raises in a test instead of slowly adding
queries back.

## 4. Prove it

Run the same page again and compare the totals. Then write a test that loads the list with 2 records and with 10, and
expects the same number of queries. That test keeps working when the app grows. A test for an exact number does not.

Say "37 queries became 4", because you counted that. Do not say "faster" unless you also timed it, with the data size and how
many times you ran it.
