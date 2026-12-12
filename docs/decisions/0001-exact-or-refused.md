# 0001 A rename is exact or refused

## Context

TypeScript renames through types: the checker knows what every property access reaches.
Ruby code reaches methods in ways a checker does not see: an untyped receiver, `send(:name)`, `&:name`, a template, a file outside the Steepfile.
A tool that renames what it sees and skips the rest writes a program that fails at run time, far from the rename.
In a measurement on two of our own projects, 9 of 17 renames forced past such a place broke the tests.

## Decision

typeshift collects every place the name occurs, from the source, not from the types.
Types only sort the places: a call that reaches the method's family is rewritten, a call that reaches only other declarations stays, and everything else is a blocker with its reason and a fix.
typeshift writes only when there is no blocker.
After the write it runs the checker again, and puts the files back unless every call keeps its kind, receiver, result, and reached declarations, with the old name read as the new one.

A Data member is a blocker unless `--members` is given, because `to_h`, `members`, `inspect`, and patterns show the member's name as data.
With `--members`, the rename is reported as `checked`, not `proven`.

## Consequences

typeshift refuses often in code with untyped receivers. The blocker says where the type was lost, so the agent adds the type and runs typeshift again, and the project's types grow where renames need them.
A refusal about a literal that is data (`{total: 1}`) is not a blocker; it is an assumption in the output, and `--strict` makes it a blocker.
