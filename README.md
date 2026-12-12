# tydy

tydy (type + tidy) refactors Ruby the way its RBS types prove: it renames, extracts, inlines, moves, pulls up, pushes down, and deletes methods, makes them private or class methods, adds, changes, renames, reorders, and groups their parameters, writes the return types Steep infers, renames constants, classes, and modules, deletes classes and modules nothing names, inlines, extracts, and moves constants, inlines and extracts local variables, reads instance variables through readers, and writes `&:name` out as a block, or refuses with the reason.
[docs/refactorings.md](docs/refactorings.md) lists what the type-aware tools of other languages do and where tydy stands on each.

In TypeScript, a rename goes through the type checker, which knows what every call reaches.
tydy does that for Ruby with RBS: the type checker (scarp or Steep) says which declaration each call reached, and tydy rewrites the calls that reached the method, its overrides, and its signatures.
Ruby also reaches methods in ways no checker sees: an untyped receiver, `send(:name)`, `&:name`, a template.
tydy finds those by the name, and writes nothing while one is left.

## Quick start

Add it to the Gemfile of a project that Steep checks:

```ruby
gem "tydy", group: :development
```

```sh
bundle exec tydy rename 'Item#total' price_total
```

```json
{"edit":{"path":"lib/shop.rb","line":8,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":14,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":33,"kind":"call","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":4,"kind":"signature","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":8,"kind":"signature","text":"price_total"}}
{"result":{"method":"::Item#total","to":"price_total","family":["::Item#total","::Gift#total"],"edits":5,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"renamable"}}
```

`Gift#total` overrides `Item#total`, so it is renamed too. `Box#total` is another method with the same name, so its call stays (`elsewhere`).
Add `--write` to write the rename. tydy then runs the checker again and puts the files back unless every call still reaches what it reached.

When something might reach the method and the types do not say, tydy refuses and says how to fix it:

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the parameter thing of ::Report#loose is untyped in its signature: give it a type"}}
```

## Commands

| Command | What it does |
| --- | --- |
| `tydy refs METHOD` | Every place that reaches METHOD. `complete` is true when nothing else might. |
| `tydy require-keyword METHOD PARAM` | Makes a keyword mandatory and passes its former literal default wherever it was omitted. Preserves nullable types. |
| `tydy omit-default METHOD PARAM` | Removes an optional keyword only at calls that repeat its literal default. The method and RBS stay unchanged. Edited calls follow future changes to the default. |
| `tydy inline-param METHOD PARAM` | Moves a required positional argument into the method when every caller passes the same simple symbol, small integer, boolean or nil. |
| `tydy data-keywords FILE:LINE` | Adds member names to one positional call of a plain Data constructor. Requires both forms of `.new` and the `.members` tuple in RBS. |
| `tydy unify-overloads METHOD` | Combines two handwritten RBS overloads of a private instance method into a union when just one required positional argument differs. Steep checks calls, inferred body types and diagnostics. |
| `tydy extract-type FILE:LINE:COLUMN NAME` | Names one type in a handwritten RBS method signature. Select its first character, counting from 1. It lists other occurrences in the same class or module as suggestions and leaves them unchanged. |
| `tydy rename-type TYPE NEW` | Renames a project-local alias and its references in handwritten RBS. Use one Steep target and an unqualified lowercase new name. |
| `tydy inline-type TYPE` | Expands a project-local RBS alias at its uses and removes its declaration. Requires Steep. Keep public, generic and recursive aliases. |
| `tydy fits FILE:LINE:COLUMN --keyword NAME` | Shows locals that fit an existing keyword value. Select the start of a call (line and column from 1). Steep checks each substitution in memory. No files change. |
| `tydy extract-interface METHOD PARAM _NAME` | Suggests a minimal RBS interface for a parameter used only as a receiver. Lists matching public signatures and calls that `refs` and `rename` would stop tracing to the class. Requires Steep and never writes. |
| `tydy fill-case FILE:LINE` | Lists the symbols in the subject’s type that no `when` names. It uses Steep and leaves the file unchanged, including any fallback branch. |
| `tydy merge-when FILE:LINE` | Joins adjacent single-symbol branches with identical bodies. Select the first `when`. Steep checks the finite set of symbols and the calls in both branches. |
| `tydy rename METHOD NEW` | Plans the rename. Exit 0 when it can be written, 1 when it is refused. |
| `tydy rename METHOD NEW --write` | Writes it and checks it. Exit 3 when the program changed, and the files are put back. |
| `tydy extract FILE:FIRST-LAST NEW` | Plans a new private method from those lines, typed by Steep where the lines start. `--write` writes the method, the call, and the RBS line. |
| `tydy inline METHOD` | Plans to put the body in place of every call and remove the method. `--write` writes it. |
| `tydy inline-call METHOD FILE:LINE` | Bypass a public forwarding method at one implicit self call in its class. The wrapper must pass its required positional arguments once each in order. Its definition, signature and other callers stay in place. |
| `tydy delegate METHOD SECOND --as NAME` | Suggests a public method and RBS for two argument-free calls, such as `cart.lines.size`. Steep checks the body and lists matching sites. Review the new public API. No files change. |
| `tydy use-method METHOD FILE:LINE` | Replace one statement with a private helper in the same class and file. Its body must make the same calls on one parameter as the statement makes on one local. |
| `tydy delete METHOD` | Plans to remove a method that nothing calls, with its comments and signature. Restores the method if an RBS interface still requires it. |
| `tydy private METHOD` | Plans to make a method private when every call has no receiver or `self`. |
| `tydy drop METHOD PARAM` | Plans to remove a parameter the body never reads, from the def, every call, and the signature. |
| `tydy keyword METHOD PARAM` | Plans to turn the last positional parameter into a keyword of the same name: `record(s, p)` becomes `record(s, person: p)`. |
| `tydy param METHOD OLD NEW` | Plans to rename a parameter in the def, the body, the comments, and the signature; a keyword's label changes at every call too. |
| `tydy reorder METHOD A,B,...` | Plans to put the required positional parameters in a new order, in the def, every call, and the signature. |
| `tydy group METHOD A,B,... CLASS [--as NAME]` | Plans to turn required positional parameters that sit next to each other into one parameter object: `CLASS = Data.define(:a, :b)` goes above the def, the parameters become one, each read of `a` in the body becomes `name.a`, every call passes `Owner::CLASS.new(a: ..., b: ...)`, and the signature and the class's RBS take the types from the method's signature. NAME is the new parameter, `CLASS` in snake case by default. |
| `tydy add METHOD NAME DEFAULT [--type TYPE]` | Plans to add a keyword parameter with a default to the def and the signature; every call stays. The type is the class of a literal default, or `--type`. |
| `tydy constant OLD NEW` | Plans to rename a constant that holds a value, at its assignment, every reference that resolves to it, and its RBS declaration. Each reference is resolved through its nesting and the project's RBS, the way Ruby looks it up. |
| `tydy class OLD NEW [--move-file]` | Plans to rename a class or a module: every Ruby reference that resolves to it, every type name in the project's RBS that resolves to it, and the type names in rbs-inline comments, each resolved in its nesting. A file named after the class refuses, because an autoloader finds the class by it; `--move-file` moves it, with its signature file, the folders beside them that hold the nested classes (`lib/round/spread.rb`), and the `require`s that name them. A nested name such as `::Round::Spread` changes in every signature file. |
| `tydy delete-class NAME` | Plans to remove a class or a module that nothing names: each place the Ruby opens it, its RBS declarations, a file left with nothing else, and the requires of that file. |
| `tydy inline-constant CONSTANT` | Plans to put the literal a constant holds at every reference that resolves to it, and remove the assignment and its RBS declaration. A string is inlined only where every file that reads it freezes its string literals, so each reference is still the same object. |
| `tydy extract-constant FILE:LINE TEXT NAME` | Plans to name the literal whose text is TEXT on that line as a constant of the class it is written in: `NAME = TEXT` goes at the top of the class body, `NAME: Type` in the class's RBS, and the literal becomes `NAME`. A string is extracted only from a file that freezes its string literals. |
| `tydy move-constant CONSTANT CLASS` | Plans to move a constant that holds a literal into another class: the assignment with its comments, the RBS declaration, and every reference as the new path. An assumption names each file that reads it from another file now. |
| `tydy extract-module CLASS NAME METHODS` | Plans to move public methods of a class, with their comments and signatures, to a new module NAME in a file of its own beside the class's file, which the class includes. The module's RBS takes an interface of what the bodies call on self as its self type, so each call reaches what it reached. Outside Rails, the class's file requires the new one. |
| `tydy inline-local FILE:LINE` | Plans to put the value of the local set on that line where it is read, and remove the assignment. |
| `tydy extract-local FILE:LINE TEXT NAME` | Plans to name the expression whose text is TEXT on that line: `NAME = TEXT` goes before its statement, and the expression becomes `NAME`. |
| `tydy pull-up METHOD` | Plans to move a public method to its superclass with its comments and signature. Calls stay as they are. Other subclasses gain the method. Refuses a Rails controller parent under `ApplicationController`, `ActionController::Base` or `ActionController::API` to avoid exposing a new action. |
| `tydy push-down METHOD SUBCLASS` | Plans to move a public method to one direct subclass, when the type checker typed every call's receiver as that subclass or below it. |
| `tydy instance METHOD PARAM` | Moves a public class method onto its first parameter of the same class. Requires a single Ruby file, handwritten RBS and a local of exactly that type at every call. Uses Steep. Keep the class method if external code calls it. |
| `tydy static METHOD` | Plans to make a public instance method that reads nothing of its object a class method: `def self.x`, every call `r.x(a)` as `Owner.x(a)`, and `def self.x:` in the RBS. |
| `tydy rename-ivar CLASS @OLD @NEW` | Renames a variable in the class's instance methods and handwritten RBS, keeping the public methods. Requires a direct subclass of Object without subclasses or mixins. Check for outside reflection and stored objects first. |
| `tydy encapsulate CLASS @NAME` | Plans a private reader `def NAME` for the instance variable, with its signature, and turns each read in the class's own instance methods into a call of it. Writes stay. Checks the new def and signature even when missing definitions are hidden. |
| `tydy block FILE:LINE NAME` | Plans to write `&:NAME` on that line out as `{ _1.NAME }`, so the type checker sees the call and a rename of NAME can follow it. Every declaration the call reaches must yield one value in the RBS, because a symbol's proc passes the rest as arguments. |
| `tydy drop-assertion FILE:LINE` | Removes a trailing `#: Type` from a single local assignment when Steep infers the same type at the assignment and every read. Projects with generated signatures also need `rbs-inline`. |
| `tydy annotate METHOD` | Plans to write the return type Steep infers where the signature returns `untyped`. |
| `tydy move METHOD PARAM` | Plans to move the method to the class of PARAM, which becomes `self`: `r.m(x, a)` becomes `x.m(a)`. `--as NAME` names it there. `--write` writes it. |

METHOD is `Owner#name` or `Owner.name`, as RBS names it.

| Option | |
| --- | --- |
| `--checker CMD` | The command that prints the calls JSON. `steep` runs Steep in the tydy process. By default tydy runs `scarp` when it is on the PATH, and Steep otherwise. Steep checks RBS files for new diagnostics as well as checking Ruby calls. |
| `--calls FILE` | Read the calls JSON from a file. |
| `--members` | Rename a Data member too. `to_h` and `inspect` show the new name, so the result is `checked`, not `proven`. |
| `--strict` | A literal that spells the name (`{total: 1}`) blocks too. |

## What blocks a rename

- A call on an `untyped` receiver with the same name. The fix says where the type was lost.
- A call that reaches the method and another declaration together.
- A call through an interface.
- `send(:name)`, `respond_to?(:name)`, `&:name`, `alias`, `method_missing`.
- The name in a template, or in a Ruby file the Steepfile does not check, a script without an extension whose first line runs Ruby included.
- A gem of the bundle that looks the name up (`respond_to?(:name)`, `send(:name)`, `try(:name)`), which may call it on the project's objects as a hook. tydy reads the source of the gems the process loaded, so run it with `bundle exec`. For a private method, only the forms that reach a private method count.
- A def under a bare `module_function` whose RBS declares the module method and the instance method apart; `def self?.name` makes them one method.
- A `self.method_missing` in the class or an ancestor, which may pass a class-level call to the instance method, as ActionMailer does, or an RBS that declares the class-level method of the same name with no def in the project, the sign that a library passes it on.
- A def inside a block of the class body (`included do`, `Module.new do`), which may define the method on another class. A def in `class_methods do` is the method of the module `ClassMethods`, as ActiveSupport::Concern builds it.
- A family member declared by a library, or a new name already available in the RBS on the class or a descendant that inherits the old method.
- A Ruby `def` for the destination on one of those receivers, even in a file outside the Steepfile. This check relies on the hierarchy known to RBS.
- A direct read of `__method__` or `__callee__` in a definition being renamed.

A symbol passed to a call without a receiver in the class body, or in a block there, such as `before_action :require_host`, `rescue_from E, with: :handle`, or `after_update :touch_room` in `included do`, is renamed with the method, because the framework sends it to the class's instances; the rename lists it as an assumption. The other changes refuse it.

A method that hides a `Kernel` method, such as a private `open`, is renamed alone.
Kernel's methods are called without a receiver, and inside the class the type checker sends that call to the class's own method.
The rename lists one assumption: library code that runs with the object as `self` and calls the name without a receiver.
A private method is called without a receiver or with `self.`, so a call on another receiver, or a literal outside a `send`, in a file the Steepfile does not check does not block it.

## What blocks the other steps

- Extract: `return` in lines that do not run to the end of the method, unless the lines set nothing read later and give no value (for a nullable result the new method returns a flag and the value, so returning nil can still leave the caller), `yield`, `super`, `break` or `next` that leave the lines, `binding` and `__method__`, a string over several lines, a method with no RBS, and lines that give the value of the code around them while they also set a variable read later.
- Delete: a call that reaches the method, and a literal that spells the name, such as a route string (`"desk#greet"`) or a callback, which may still call it. Private: a call with another receiver. Drop: a body that reads the parameter, and an argument that is not a variable or a literal. Keyword: a parameter that is not the last positional one, and a call that passes a hash without braces there. Each of them also: an override, and every place that blocks a rename.
- Param: a new name that is already a local, a parameter, or a call in the method, a body that calls `binding` or `local_variables`. For a keyword: a bare `super`, a call that passes a double splat, an override, and every place that blocks a rename. Reorder: an order that is not every required positional parameter once, a parameter after a splat, a bare `super`, a splat at a call, two arguments that run code, or one that may change what another reads, an override, and every place that blocks a rename. Group: parameters that are not required, not next to each other in the given order, or fewer than two, a class name the owner has already, a new name that the body uses as a local or calls without a receiver, a body that sets one of the parameters or calls `binding`, a bare `super`, a splat at a call, an override, and every place that blocks a rename. Add: a name already used in the method, a default that is not a literal without `--type`, a def with `**nil`, a bare `super`, a splat or a double splat at a call, a hash without braces at a call of a method that took no keywords, an override, and every place that blocks a rename. Constant: a class or a module, a constant the RBS does not declare or a library declares, a new name that is a constant already, a reference the RBS cannot resolve, a reference in a class the RBS does not know when that class defines, inherits, or includes something that may hold the name, a constant the project's Ruby never sets, a symbol or a string of the name (`const_get(:RATE)`), and the name in a file the checker did not read. Class: what refuses a constant, but a class; a class the project's Ruby never opens or sets, such as a stub of a library; a name in an rbs-inline comment that the RBS cannot resolve there; a file named after the class without `--move-file`, and a file of the new name. Inline-constant: what refuses a constant, a constant set more than once or written in another way (`||=`), a value that is not an integer, a float, a symbol, `nil`, `true`, `false`, or a string, a string read in a file that does not freeze its string literals, and an assignment that shares its line. Extract-constant: a name the project or a library declares already, or that a file the checker did not read holds, text that is not one integer, float, symbol, or string on the line, a literal outside a class body or in `class << self`, a symbol that names a method or a member (`attr_reader :x`, `Data.define(:x)`, `send(:x)`), a string in a file that does not freeze its string literals, and a class whose header shares its line. Inline-local: a local set more than once, a value with a heredoc, and a value that runs code, unless it is read once in the next statement and nothing else runs before the read. Extract-local: a name already used in the scope, text that is not one expression on the line or occurs twice there, the whole statement, a statement that shares its line, and code that runs before the expression in its statement or may skip or repeat it; the condition of an `if` runs first. The check after the write puts back a condition Steep narrows on, such as `type.nil?`. Pull-up: a method that overrides or is overridden, a private or protected method, a superclass the project does not declare or that answers the name already, a `super` in the body, and a constant the superclass's nesting resolves to another one, and a call on self to a method the superclass does not have, such as a private helper of the subclass; the check after the write puts back a body that uses anything else the superclass lacks. Push-down: what refuses a pull-up, but a `super`, and a call whose receiver is not typed as the subclass or below it. Static: a body that reads its object (`self`, an instance variable, `super`, or a call without a receiver but a Kernel one), a private or protected method, because an instance method cannot call a private class method, a method that overrides or is overridden, a class method of the name already, a receiver that is not a variable or a constant, a call with `&.`, and every place that blocks a rename. Encapsulate: a variable the class's RBS does not declare, a reader name the class, an ancestor, or a subclass answers, a local of that name where a read is, and a read followed by an operator without a space (`@x -1`). Block: a name that is not a plain method name, a call the type checker did not type, a method that yields more than one value or takes no block in the RBS, a block around it with numbered parameters, a call without parentheses, and the same `&:name` twice on the line. Move-constant: what refuses an inline of a constant, a value that is not a literal, a class or a module, the class it is in already, a name the class has already, and a class with no body in a file the checker read. Extract-module: a method that overrides or is overridden, a private or protected method, a method that is also a member, a body with `super` or an instance variable, a constant the module's nesting resolves to another one, a call on self to a method the class does not have, defs that are not statements of one class body, a signature that spans lines, a class with type parameters, a name or a file that exists already, and a class written inside another class. Delete-class: a reference outside the class's own code, in the Ruby, the RBS, or an rbs-inline comment, a literal that names it, a class nested in it, a library's class, the name in a file the checker did not read, a class that shares its lines with other code, and a file named after the class that keeps other code. Annotate: an inferred type that holds `untyped`, and a signature that returns no `untyped`.
- Move: an override, a body that reads the class it leaves (an instance variable, `self`, or a call without a receiver other than a `Kernel` one), a parameter whose signature is not one class of the project, a destination with no class body or no signature file, a receiver or an earlier argument that is not a variable or a literal, and every place that blocks a rename.
- Inline: an override, a body of more than one expression, a body that sets a local variable, an argument that is not a variable or a literal, a body that reads `self` called on another receiver, and every place that blocks a rename.

## Proven and checked

tydy prints the command and a digest of the files it read.
For a method rename, `proven` means the plan had no blockers and the calls and diagnostics matched after accounting for the new name.
Review the reported assumptions, especially where runtime behavior depends on names or declarations missing from RBS.
The [Lean experiment](verification/rename/README.md) proves a dispatch property under explicit assumptions. The CLI does not run Lean or certify all Ruby behavior.
A class rename is `proven` the same way: after the write, each call and each diagnostic is the one before with the old name read as the new one.
This fits a workflow that lands refactorings apart from behavior changes.
Every other step is `checked`: the checker runs after the write, and every call keeps its types and every diagnostic stays (an inline may narrow the types in the body, and a move's calls reach the method in its new class), or the files are put back.
A move writes the signature as resolved RBS (`::Cart`); in a project that writes its signatures with rbs-inline, run rbs-inline after it.

## For agents

[The tydy skill](skills/tydy/SKILL.md) helps a coding agent choose a command by intent, review a plan and respond to a refusal or rollback.
Its six guides include examples with real CLI output, from [checking who calls a method](skills/tydy/references/methods.md) to [changing a signature](skills/tydy/references/parameters.md).
Copy the entire `skills/tydy/` directory, including `references/`, into the project's `.agents/skills/` for Codex or `.claude/skills/` for Claude Code.

## Requirements

Ruby 3.3 or later, and the project's type checker: [scarp](https://github.com/meganemura/scarp) or Steep 2.1.
The calls JSON is described in [docs/calls.md](docs/calls.md).

[日本語](README.ja.md)
