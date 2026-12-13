# Why a change is blocked

[tydy](../../README.md)

## What blocks a rename

- A call on an `untyped` receiver with the same name. The fix says where the type was lost.
- A call that reaches the method and another declaration together.
- A call through an interface.
- `send(:name)`, `respond_to?(:name)`, `&:name`, `alias`, `method_missing`.
- In the unreleased version, `defined?` can block a rename if it checks for the old or proposed method name, even when the type checker records no call.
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

## Checks for RBS class and constant edits (unreleased)

`class` and `delete-class` check how RBS `use` directives resolve names. If a wildcard would redirect a reference, a rename qualifies the name to keep its original target and a deletion stops. A rename retargets direct imports and keeps their local names. Before deleting a class, update or remove direct imports of it, including unused imports.

Both commands check type parameter bounds and defaults, module self types and their arguments, and the owners of declarations with qualified names. They also check class references in rbs-inline comments and Steep’s explicit `# $` type arguments. For example, renaming `Lib::Old` changes the declared name in `class Lib::Old::Alias = Object`, while the alias still points to `Object`.

`move-constant` fully qualifies type names and carries over string literal types and the constant's RBS comments and annotations. An unresolved relative type name blocks the move. The move preserves the resolved types in trailing Ruby `#:` annotations, including imported names and annotations continued across lines. `extract-constant` qualifies built-in types so a nested class cannot shadow them.

## Type alias edits (unreleased)

`rename-type` retargets direct handwritten RBS imports of the alias and preserves their local names. Before using `inline-type` to remove an alias, remove any direct import of it, even if a later import shadows that name. `inline-type` can expand references reached through wildcard imports and imported namespaces. When removing a multiline declaration, it stops if the declaration contains a comment or shares its first or last line with other code.

## Explicit Steep type arguments (unreleased)

`inline-type` follows the call that Steep attaches a `# $` comment to and checks that the attachment survives the edit. It leaves comments in heredoc interpolation alone when Steep cannot attach them to a call. It stops on possible references after a CRLF line ending, where Steep's offsets can differ from the original file.

After `extract-local` moves an annotated call, `inline-local` can restore it and its type argument to a direct positional argument on its own line. It stops if the substitution could attach a detached type argument or detach a type argument from its original call.

## Local edits and source locations (unreleased)

`extract-local` carries a trailing type assertion when it extracts a supported direct argument. `inline-local` can move the assertion from the extracted assignment back to the argument line. The edit stops if it could change which expression an existing assertion applies to.

Both commands compare the line number of each retained `__LINE__`. Insertions and deletions can cancel overall while still moving a `__LINE__` between them. The commands also stop if the edit could change an observed stack line or a declaration line read by `source_location` or `const_source_location`. A direct query such as `method(:name).source_location` can pass when the command can verify the binding and every possible declaration stays on its original line.

A direct constant query such as `::Owner.const_source_location(:NAME, false)` can also pass when the command can identify a unique direct definition on that owner and the edit keeps its file and line. An inherited query, `::Owner.const_source_location(:NAME)`, can pass when the owner has one opening and either declares the only direct definition itself or declares nothing and its top-level superclass has one opening earlier in the same file with the only definition. The commands refuse when a module is included into or prepended to either class.

## Checks for changes in Ruby behavior (unreleased)

`block` checks Ruby definitions and alias chains and stops if the called method may be protected. It also stops if project code can replace the core `Symbol#to_proc` used by the call. `block` and `extract-local` keep explicit Steep type arguments attached to their original call when the selector is unambiguous.

`defined?` can inspect an expression without evaluating it. For example, extracting a call from `defined?(fetch_price())` into an assignment could run the call. Inlining a local can change what `defined?` returns. These checks also apply when replacing a literal with a constant or an instance variable with a reader.

Before `extract` or `encapsulate` adds a private method, tydy checks whether other code could detect it. For example, a new private `title` method can change `defined?(title)` or `respond_to?(:title, true)`. The one-argument form `respond_to?(:title)` ignores private methods.
tydy follows simple local assignments of symbols and frozen strings used in reflective calls. If it cannot resolve the name on an affected receiver, it blocks the edit.

With `&.`, Ruby evaluates the receiver and skips the arguments when it is nil. `extract-local` and `inline-local` refuse to move a call or constant lookup across that guard if the edit could change whether it runs. Moving the receiver expression itself can still pass the usual checks.

`extract-local` can give a plain symbol argument a name before a safe-navigation call. It leaves the receiver and other arguments in their original order. It refuses to hoist an expression from a postfix `if`, `unless`, `while` or `until`, or to introduce a block or lambda assignment that would overwrite a local in an enclosing scope.

Both `extract-local` and `inline-local` can move the receiver in `cache[key] ||= value` when the expression stands alone in a method or is assigned directly to a local. The key is evaluated after the receiver, and the right-hand side still runs only when the lookup returns a falsey value.

When inlining, tydy preserves shorthand keys. Substituting `label` for `name` in `show(name:)` produces `show(name: label)`. The `inline` command refuses a substitution if a block could capture the caller's local or if a bare method call would become a local variable read.

---

[Japanese](README.ja.md)
