# 0006 A commit is safe when the program is shown to be the same

## Context

A person who merges a pull request wants to know which commits need a careful read.
The type checker cannot say it. A program that type checks has no broken call, but `items.sum` and `items.max` have one type and give two results.
We counted the commits of six Ruby repositories of our own (990 commits). About a third touch no code of the program: documentation, signatures, tests. Almost none is a refactoring alone, because a refactoring and a change of behavior land together, and no tool rewarded splitting them.

## Decision

`tydy safe BASE HEAD` judges each commit against its parent and has two answers. `safe` means that the program is shown to do what it did. `read` means that it is not shown, with each file and method that is left to read. It never says that a change is wrong.

A commit is safe when each file it changes is one of these:

- Ruby with the same syntax tree. Prism compares the values and flags, so a `frozen_string_literal` comment counts as code.
- A signature, or prose outside `app/`, `lib/`, and `config/`, that no string of the program names.
- A new test, or a test file that only gained tests. A test that changed is left to read: the program is the same, but its guard may be weaker.
- What a refactoring gives. The message names the command in a trailer, `Tydy: rename 'Item#total' price_total`. tydy runs it again on the parent in a clone of its own, with every check that `--write` has, and compares the files with the commit. What differs is judged like any other change.

The trailer is a claim that tydy checks. A commit with a wrong one is `read`.

## What it does not claim

- The numbers of lines move, so a backtrace, or a program that reads its own source, may show another text. `__LINE__` itself is compared.
- Code outside the repository is not seen. A rename of a public method of a gem is `safe` here and breaks the gem's users.
- A replayed step is as good as the command: `proven` or `checked`, with its assumptions, which are printed. `--strict` leaves a commit with an assumption to read.
- Each commit is judged on its parent. Two safe branches can break each other when they merge, so a merge of two lines of work is `read`: rebase, then judge.

## Refused alternatives

- Call a commit safe because the types are the same before and after. See the context.
- Find the refactoring from the diff. The author, or the agent, knows the command, and a guess that fails looks like an unsafe change.
- Call a new method safe because nothing called its name before. In a real commit the changed methods call the new ones, so a person reads both.
