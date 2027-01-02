# AGENTS.md

Context for agents that work in this repository.

For work on formal models, proof replay or validation of an actual edit, start with the [verification index](verification/README.md), the [research goals](docs/goals.md), the current decision in [verification/PLAN.md](verification/PLAN.md) and the [tydy-lean-verification skill](.agents/skills/tydy-lean-verification/SKILL.md).

## What this is

tydy refactors Ruby the way a project's RBS types prove. `tydy rename` renames a method at every call that reaches it, its overrides, and its signatures, or refuses with the reason and a fix. `tydy refs` lists the same places without writing.
The type checker says which declaration each call reached (the calls JSON, `docs/calls.md`); tydy finds every other place the name occurs from the source, and writes only when nothing is left that might reach the method.
The design records are in `docs/decisions/`. Read them before you change the shape.

## Layout

- `lib/tydy/calls.rb` reads the calls JSON, from scarp or from a file. `steep_calls.rb` builds the same JSON with Steep in process; it is the one file that touches Steep, whose type check service is not a public API, with `steep_joins.rb`, which keeps an untyped arm when Steep joins types.
- `lib/tydy/hierarchy.rb` reads the project's RBS: the family of a method (the declarations it overrides and that override it, closed over the hierarchy) and whether a name is free. It reads RBS, never Ruby.
- `lib/tydy/source.rb` holds the project's files as Prism trees, with the class each node is written in.
- `lib/tydy/rename.rb` plans a rename: edits, blockers, and assumptions. `object_methods.rb` finds the methods one object has of its own, which the type checker does not report, and `given_methods.rb` the ones that a class gets by another way than its RBS or its body: a module, a definer with a receiver, a struct, a string of code. `sameness.rb` compares the calls before and after a write.
- `lib/tydy/apart.rb` reads, from the folder of `--templates`, the calls with no type that a generator shows to reach no object of some classes, or only objects of some classes (`docs/decisions/0005-calls-apart-from-a-class.md`).
- `lib/tydy/extract.rb` plans an extract from Prism (which locals cross the cut) and Steep (their types at the cut); `kept.rb` checks the calls after it. `inline.rb` plans an inline on top of a rename plan, which finds every place the name occurs.
- `lib/tydy/inline_call.rb` follows a public forwarding method at one implicit self call and keeps the wrapper for other clients.
- `lib/tydy/use_method.rb` matches a private helper to a statement by its calls and checks the replacement against the original result.
- `lib/tydy/unread.rb` says what the syntax alone settles about a name in a file the type checker did not read.
- `lib/tydy/plan.rb` is what a change of one method's shape shares on top of a rename plan; `delete.rb`, `privatize.rb`, `drop.rb`, `keyword.rb`, `param.rb`, `reorder.rb`, `group.rb`, `add.rb` (on top of `param.rb`), and `annotate.rb` are such changes.
- `lib/tydy/own_scripts.rb` says which scripts, such as `bin/release`, never run with the project's code. `nil_texts.rb` asks it, since what such a script mixes into Object reaches no other file. A new way to run a script with the project goes in here.
- `lib/tydy/concern_blocks.rb` says where nobody reads the value of a `class_methods` block, so a def may stand last in it. It is an allowlist: `extend ActiveSupport::Concern` is the one use of the module it knows to be harmless.
- `lib/tydy/exception_readers.rb` says which text may read the selector of the NoMethodError that a nil raises. Every way to hold an exception counts but the ones it shows to be harmless. A row of `LIBRARY` needs the body of the class read first.
- `lib/tydy/exception_uses.rb` lists the reads of an exception that give the same under the old name and the new one, as `error.class` and `error.message.include?("no such shelf")`. It is an allowlist: a literal counts only where it holds a character that no name of a method can touch.
- `lib/tydy/reported_exceptions.rb` says where a handler does nothing with an exception but log it, print it in a command, or hand it to an error tracker. The text that a person reads then holds the new name, which `rename.rb` says as an assumption. It is an allowlist, and steps back where the project may read the text again.
- `lib/tydy/bundler_binstub.rb` knows the `bin/bundle` that Bundler wrote, by digest. Read the template of a Bundler before you add a row.
- `lib/tydy/ruby_calls.rb` says which names Ruby itself may call a method by. Its list is every name that the C sources of Ruby hold.
- `lib/tydy/rewritten_locals.rb` says whether the receiver of a call stands on a local whose later write the checker does not follow. `FOLLOWED` is an allowlist of the nodes through which it does: run both checkers on a form before you add it.
- `lib/tydy/replaced_bodies.rb` says whether the project may give a method of some names another body. It is an allowlist of what shows its names in full: a new way to hand a name on, or to run a string, goes into its lists.
- `lib/tydy/mixed_in.rb` says what a module gives nil once it is mixed into `Object`, or that a hook may add any name. It is an allowlist: add a use that is known to add no hook, never a way to add one.
- `lib/tydy/delegations.rb` finds the lines `delegate :title, to: :leaf` whose method is one with the family's, for a rename alone. It is an allowlist of the line's form: an option it does not know leaves the line a literal, which refuses.
- `lib/tydy/record_attributes.rb` says whether Active Model's `method_missing` may answer a name on a record: it reads each literal of the project as the name of a column or an alias. A new way for a query to name one goes into `QUERIES`.
- `lib/tydy/answer_keys.rb` says which keys a test reads from a parsed answer of its own, which reach no query. It is an allowlist: add a use of an answer that is known to change nothing. `answer_classes.rb` says the same of the classes that parse the answer and hold it.
- `lib/tydy/constant.rb` plans a constant's rename on its own: the calls JSON holds no constants, so it resolves each reference through the nesting and the RBS. `rename_class.rb` is the same for a class or a module, with the type names of the RBS and of rbs-inline comments, and the file an autoloader reads. `nest_class.rb` puts a class into a namespace below its own on top of that plan.
- `lib/tydy/inline_constant.rb` plans an inline of a constant that holds a literal, on top of a constant plan, which finds every reference.
- `lib/tydy/extract_constant.rb` plans a constant for a literal in its class, with the checks of a constant's rename for the new name. `move_constant.rb` moves such a constant to another class on top of an inline plan, which finds every reference. `delete_class.rb` removes a class nothing names on top of a class rename plan. `extract_module.rb` moves methods to a new module the class includes, on top of a rename plan per method, which finds each def and signature.
- `lib/tydy/split.rb` moves members of a class to a new file that opens it again, and follows the code that runs while the class loads to refuse a member it needs. `move_file.rb` moves files to another folder with every path that reaches them.
- `lib/tydy/inline_local.rb` plans an inline of a local variable from Prism alone: when the value may run later or more often, and when that cannot be told apart. `extract_local.rb` is the same rule the other way.
- `lib/tydy/expand_block.rb` writes `&:name` out as a block when the RBS says every method the call reaches yields one value.
- `lib/tydy/encapsulate.rb` plans a private reader for an instance variable from the class's RBS and the reads in its own methods.
- `docs/refactorings.md` is the catalog: what other languages' tools do, and which tydy does.
- `lib/tydy/move.rb` plans a move to the class of a parameter on top of a rename plan; `moved.rb` checks the calls after it. `pull_up.rb` is a move to the superclass, `push_down.rb` to a subclass, and `static.rb` to the class itself.
- `lib/tydy/commits.rb` judges the commits of a range for `tydy safe` and runs the refactorings a message names again on the parent, in a clone; `same_program.rb` says of one changed file why the program is the same, or what to read (`docs/decisions/0006-safe-commits.md`). It is an allowlist: a change it does not know is to read.
- `lib/tydy/cli.rb` is the `tydy` command; it prints JSON Lines.
- `test/fixtures/shop/` is an invented shop with each kind of place the rules decide.

## Visibility

This repository is private today and intended for public release.
Write all committed text in English: code, comments, docs, commit messages.
`README.ja.md` is the one Japanese file. It follows `README.md` in the same commit, in natural Japanese, one sentence per line, with no em dash.
Do not reference private tools, private repositories, or internal working documents in committed content. Fixtures use the invented shop.

## Rules

- No runtime dependency: rbs and prism come with the project's type checker, and steep is required only for `--checker steep`. The Gemfile pins the development versions exactly. Add a dependency only with the owner's approval, pinned exactly, at least 7 days past its release.
- A rename is exact or refused (`docs/decisions/0001-exact-or-refused.md`). Never write when a blocker is left, and never leave a write that the sameness check did not pass.
- Each blocker says what the code does and how to fix it, so the agent that reads it can add the type and run again.
- A change to `lib/` keeps `bundle exec steep check` green and regenerates `sig/generated/` in the same commit. Write `#:` and `# @rbs` types on every method, constant, and instance variable. A Steep method that `lib/` starts to call goes into `sig-deps/steep.rbs`.
- A change to the CLI or an output line changes `skills/tydy/SKILL.md` in the same commit. Run its commands on a copy of the fixture and paste the output a real run printed.
- Rename methods of this repository with tydy itself, and put the command in the commit message.
- Comments say why: the constraint, or the alternative that was refused. Each file starts with its responsibility.
- A release or a change of the repository's visibility is the owner's to run. Every change that a gem user can notice adds a line under `## [Unreleased]` in `CHANGELOG.md`.

## Commands

- `bundle exec bin/test` runs every test, in one process a processor (about 3 minutes on 4 cores). `bundle exec bin/test test/rename_test.rb` runs one file. `TYDY_TEST_PROCESSES=1` keeps the tests in one process, as a debugger needs.
- `bundle exec rbs-inline --output=sig/generated lib` writes `sig/generated/` from the comments in `lib/`.
- `bundle exec steep check` checks `lib/` against `sig/` and `sig-deps/`.
- `bundle exec exe/tydy rename 'Tydy::Source#text' source_text --checker steep` runs tydy on itself.
