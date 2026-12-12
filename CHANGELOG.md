# Changelog

## [Unreleased]

- `delete` checks whether RBS still requires an implementation. `encapsulate` verifies the new reader and refuses split bodies checked against a single declaration. Both checks run even when the checker hides missing definitions.
- `tydy require-keyword METHOD PARAM` makes a keyword required and supplies its literal default at calls that omitted it.
- `tydy inline-param METHOD PARAM` moves a literal shared by every call into a local variable and removes the required positional parameter.
- `tydy data-keywords FILE:LINE` labels positional arguments in a single Data constructor call when the Ruby and RBS member orders agree.
- `tydy extract-type FILE:LINE:COLUMN NAME` names one type in a handwritten method signature and lists matching types in the same class or module.
- `tydy extract-module CLASS NAME METHODS` moves public methods to a new module that the class includes, in a file beside the class's file, with an RBS whose self type is an interface of what the bodies call on self. It is checked like a pull-up.
- `tydy inline-type TYPE` expands a project-local RBS alias using resolved names and removes the declaration.
- `tydy fill-case FILE:LINE` lists the symbols that no `when` names, using the type Steep sees at the case. It leaves the fallback intact.
- `tydy move-constant CONSTANT CLASS` moves a constant that holds a literal into another class, with its RBS and every reference. It is checked like a constant, and names each file that must load the new one.
- `tydy delete-class NAME` removes a class or a module that nothing names, with its RBS, a file left with nothing else, and the requires of that file. It is checked like a delete of a method.
- `tydy use-method METHOD FILE:LINE` replaces a duplicate expression with a call to a private helper when both expressions reach the same declarations with the same types.
- `tydy static METHOD` makes a public instance method that reads nothing of its object a class method, at every call and in the RBS. It is checked like a move.
- A plan for an instance method refuses when the RBS declares the class-level method of the same name and no def in the project makes it: a library, such as ActionMailer::Base, may pass the class-level call to the instance method.
- A def in `class_methods do` is read as the method of the module `ClassMethods`, as ActiveSupport::Concern builds it. Before, tydy read it as the method of the module around the block, and a delete removed a method still in use.
- A rename, and every step on top of it, refuses a def inside another block of the class body, which may define the method on another class, and an instance method that a `self.method_missing` of the class or an ancestor may reach, as ActionMailer does.
- `tydy pull-up` refuses a body that calls on self a method the superclass does not have, and names the call. Before, the check after the write put it back.
- `tydy extract` moves a `return` in the middle of a method when the lines set nothing read later and the method never returns nil: the new method returns nil when the lines run to their end, and the call returns its value unless it is nil.
- `tydy pull-up` no longer refuses for a literal, a template, or a call on an untyped receiver that names the method: the name and self stay, so they reach it as before. It lists an assumption that every subclass of the superclass answers the name, which a framework that looks methods up by name, such as Rails routing, sees.
- A rename refuses a name that a gem of the bundle looks up with `respond_to?`, `send`, `try`, or `method`, because the gem may call it on the project's objects as a hook. Before, renaming an ActionText hook broke the app.
- A symbol passed to a call without a receiver in a block of the class body (`included do after_update :x end`) is renamed with the method, as one in the class body is. Before, the rename left it behind.
- `tydy extract-constant FILE:LINE TEXT NAME` names a literal as a constant of its class, with its type in the class's RBS. A symbol that names a method or a member, and a string of a file that does not freeze its string literals, refuse it. It is checked like a constant.
- A refusal of a constant's new name, a reader name, a parameter name, a pull-up body, or a reorder no longer goes on to list edits after the blocker.
- `tydy extract` ends the new method with the value of its last line when that line only sets the one local the caller reads, instead of setting a local the new method never reads.
- `tydy inline-local` puts no parentheses around a value that becomes a whole argument of a call with parentheses, or a keyword's value there: `rank((scores.where(...)), 3)` is now `rank(scores.where(...), 3)`. `a and b` and `not a` keep them.
- `tydy class` renames the class where it is the namespace of a longer name in the RBS (`class ::Round::Spread`, `-> Round::Spread`), and `--move-file` moves the folders beside the file that hold the nested classes, with the `require`s that name them. Before, the signatures stopped loading and the write was put back.
- A write put back because the signatures stopped loading prints one `reason` that says so, instead of a difference for every call.
- delete removes `private def x = ...` with its line. Before, it refused the def as sharing its line.
- `tydy inline-constant CONSTANT` puts the literal a constant holds at every reference, and removes the assignment and the RBS declaration. A string is inlined only where each file that reads it has `frozen_string_literal: true`. It is checked like a constant.
- `tydy block FILE:LINE NAME` writes `&:NAME` out as `{ _1.NAME }` when every method the call reaches yields one value, so a rename of NAME can follow the call. A rename refused at `&:NAME` now names this command in its fix.
- A symbol passed to a call without a receiver in the class body (`before_action :check`, `with: :handle`) is renamed with the method and listed as an assumption; delete and the other shape changes refuse it. Before, the rename left it behind.
- A def under a bare `module_function` refuses a rename when the RBS declares its module method and its instance method apart. Before, the module method's calls were left behind.
- A script without an extension whose first line runs Ruby (`bin/setup`) is read for the name like any Ruby file the Steepfile does not check. Before, delete removed a method such a script called.
- delete leaves the diagnostics inside the removed def out of the check after the write. Before, it put a delete back for them.
- `tydy group METHOD A,B,... CLASS [--as NAME]` turns required positional parameters next to each other into one `Data.define` object: the def, each read in the body, every call, the `#:` and `# @rbs` comments, and the signature, with the class's RBS beside it. It is checked like the other shape changes.
- `tydy class OLD NEW [--move-file]` renames a class or a module: every Ruby reference that resolves to it, every type name in the project's RBS, and the type names in rbs-inline comments, each resolved in its nesting. A file named after the class moves with `--move-file`, with its signature file and the `require`s that name it. It is proven: after the write, each call and each diagnostic is the one before with the old name read as the new one.
- `tydy constant` reads through a class the RBS does not know, such as a test, when that class defines, inherits, and includes nothing that may hold the name, and refuses a constant the project's Ruby never sets, such as a stub of a library.
- `tydy encapsulate CLASS @NAME` adds a private reader for an instance variable, with its signature, and reads the variable through it in the class's own instance methods. The reader is a `def`, because Steep reports a method an `attr_reader` defines as missing. It is checked like a constant.
- `tydy push-down METHOD SUBCLASS` moves a public method to one direct subclass, when every call's receiver is typed as that subclass or below it. It is checked like a move.
- `tydy pull-up METHOD` moves a public method to the superclass, with its comments and its signature. A call in the body on self that reached the subclass's method reaches the superclass's after the move; the check reads the two as one. It is checked like a move.
- `tydy extract-local FILE:LINE TEXT NAME` names an expression on a line: `NAME = TEXT` goes before its statement, when the expression is the first thing in the statement that runs code. It is checked like a constant.
- `tydy inline-local` puts a value that runs code into the condition of an `if` or an `unless`, which runs first.
- `tydy inline-local FILE:LINE` puts the value of a local set once where it is read, and removes the assignment. A value that runs code is inlined only when it is read once, in the next statement, before anything else runs. It is checked like a constant.
- `tydy constant OLD NEW` renames a constant that holds a value, at its assignment, every reference that resolves to it, its RBS declaration, and `private_constant`. It is checked: no call loses its type and every diagnostic stays.
- `tydy add METHOD NAME DEFAULT [--type TYPE]` adds a keyword parameter with a default to the def and the signature, and leaves every call as it is. It is checked like a move.
- The `command` a write prints quotes an argument a shell would split or expand.
- `tydy reorder METHOD A,B,...` puts the required positional parameters in a new order, at the def, every call, and the signature. A call whose arguments might see each other's effects refuses it. It is checked like a move.
- `tydy param METHOD OLD NEW` renames a parameter in the def, the body, the `# @rbs` comments, and the signature, and a keyword's label at every call. It is checked like a move.
- `tydy annotate METHOD` writes the return type Steep infers where the signature returns `untyped`, in the RBS and in an rbs-inline `#:` comment. It is checked like a move.
- `tydy delete`, `tydy private`, `tydy drop`, and `tydy keyword`: remove a method nothing calls, make a method private when every call is on self, remove a parameter the body never reads, and turn the last positional parameter into a keyword. Each is checked like a move.
- `docs/refactorings.md` lists the refactorings of type-aware tools in other languages and where tydy stands on each.
- `skills/tydy/SKILL.md`, a skill for a coding agent that refactors with tydy.
- The `command` of a rename written with `--members` carries `--members`, so it replays the same edits.
- `tydy move METHOD PARAM` moves a method to the class of one of its parameters, which becomes `self`, and rewrites every call and both signatures. It is checked like an extract.
- `refs`, `inline`, and `move` work on a method whose name ends in `?` or `!`; they refused it as a name tydy does not write.
- A method that hides a `Kernel` method, such as a private `open`, is renamed alone, with one assumption, instead of being refused as one method with every `open` of every library.
- A private method is not blocked by a call on another receiver, or by a literal outside a `send`, in a file the Steepfile does not check.

## [0.1.0] - 2026-12-12

- `tydy refs METHOD` lists every place that reaches a method, and every place that might.
- `tydy rename METHOD NEW` renames a method, its overrides, its calls, and its RBS, or refuses with the reason and a fix. `--write` writes it and checks that every call still reaches what it reached.
- `--checker steep` runs Steep in process, for a project without scarp.
- `tydy extract FILE:FIRST-LAST NEW` moves statements into a new private method, with its RBS from the types Steep knows where the statements start.
- `tydy extract` moves a `return` when the lines run to the end of the method; the new method returns the type the method around it declares.
- `tydy inline METHOD` puts a one-expression body in place of every call and removes the method and its RBS.
- Without `--checker`, tydy runs scarp when it is on the PATH and Steep otherwise.
