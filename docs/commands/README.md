# Refactoring commands

[tydy](../../README.md)

## Commands

| Command | What it does |
| --- | --- |
| `tydy refs METHOD` | Every place that reaches METHOD. `complete` is true when nothing else might. METHOD may be an interface's, as for `rename`. |
| `tydy safe BASE [HEAD]` | Judges each commit after BASE up to HEAD, for CI. `safe` means the program is shown to be the same: comments, layout, signatures, documentation, new tests, or the refactorings that the message names in a trailer such as `Tydy: rename 'Item#total' price_total`, run again on the parent and compared. Every other commit is `read`, with the methods and files to read. Exit 0 when every commit is safe, 1 when one is to read. `--strict` leaves a commit with an assumption to read. Needs the history (`fetch-depth: 0` in GitHub Actions). [What it claims](../decisions/0006-safe-commits.md). |
| `tydy require-keyword METHOD PARAM` | Makes a keyword mandatory and passes its former literal default wherever it was omitted. Preserves nullable types. |
| `tydy omit-default METHOD PARAM` | Removes an optional keyword only at calls that repeat its literal default. The method and RBS stay unchanged. Edited calls follow future changes to the default. |
| `tydy split-flag METHOD POSITION TRUE_NAME FALSE_NAME` | Suggests two public wrappers when a required `bool` receives both literals. Count positions from 1. Steep checks the wrappers and calls in memory, keeping the original method for variable arguments. No files change. |
| `tydy inline-param METHOD PARAM` | Moves a required positional argument into the method when every caller passes the same simple symbol, small integer, boolean or nil. |
| `tydy data-keywords FILE:LINE` | Adds member names to one positional call of a plain Data constructor. Requires both forms of `.new` and the `.members` tuple in RBS. |
| `tydy unify-overloads METHOD` | Combines two handwritten RBS overloads of a private instance method into a union when just one required positional argument differs. Steep checks calls, inferred body types and diagnostics. |
| `tydy extract-type FILE:LINE:COLUMN NAME` | Names one type in a handwritten RBS method signature. Select its first character, counting from 1. It lists other occurrences in the same class or module as suggestions and leaves them unchanged. |
| `tydy rename-type-param FILE:LINE:COLUMN NEW` | Renames a type parameter and its uses in one handwritten RBS method overload. Select the first character of its declaration in brackets, counting from 1. Requires Steep. |
| `tydy rename-type TYPE NEW` | Renames a project-local alias and its references in handwritten RBS. Use one Steep target and an unqualified lowercase new name. |
| `tydy inline-type TYPE` | Expands a project-local RBS alias at its uses and removes its declaration. Requires Steep. Keep public, generic and recursive aliases. |
| `tydy fits FILE:LINE:COLUMN --keyword NAME` | Shows locals that fit an existing keyword value. Select the start of a call (line and column from 1). Steep checks each substitution in memory. No files change. |
| `tydy extract-interface METHOD PARAM _NAME` | Suggests a minimal RBS interface for a parameter used only as a receiver. Lists matching public signatures and calls that `refs` and `rename` would stop tracing to the class. Requires Steep and never writes. |
| `tydy fill-case FILE:LINE` | Lists the symbols in the subject’s type that no `when` names. It uses Steep and leaves the file unchanged, including any fallback branch. |
| `tydy merge-when FILE:LINE` | Joins adjacent single-symbol branches with identical bodies. Select the first `when`. Steep checks the finite set of symbols and the calls in both branches. |
| `tydy rename METHOD NEW` | Plans the rename. Exit 0 when it can be written, 1 when it is refused. |
| `tydy rename METHOD NEW --write` | Writes it and checks it. Exit 3 when the program changed, and the files are put back. |
| `tydy rename METHOD NEW --templates DIR [--write --compile CMD]` | Reads the calls in compiled templates and in noted texts ([templates.md](../templates.md)), so a template's calls, and calls that only a generator's notes resolve, are renamed too; `--compile` writes DIR again after the write for the check. |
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
| `tydy preserve-object METHOD` | Suggests passing an existing object when every call of a private helper passes the same adjacent readers. Steep checks the change in memory. Review the new dependency, side effects and exception order. No files change. |
| `tydy group METHOD A,B,... CLASS [--as NAME]` | Plans to turn required positional parameters that sit next to each other into one parameter object: `CLASS = Data.define(:a, :b)` goes above the def, the parameters become one, each read of `a` in the body becomes `name.a`, every call passes `Owner::CLASS.new(a: ..., b: ...)`, and the signature and the class's RBS take the types from the method's signature. NAME is the new parameter, `CLASS` in snake case by default. |
| `tydy add METHOD NAME DEFAULT [--type TYPE]` | Plans to add a keyword parameter with a default to the def and the signature; every call stays. The type is the class of a literal default, or `--type`. |
| `tydy constant OLD NEW` | Plans to rename a constant that holds a value, at its assignment, every reference that resolves to it, and its RBS declaration. Each reference is resolved through its nesting and the project's RBS, the way Ruby looks it up. |
| `tydy class OLD NEW [--move-file]` | Plans to rename a class or a module: every Ruby reference that resolves to it, every type name in the project's RBS that resolves to it, and the type names in rbs-inline comments, each resolved in its nesting. A file named after the class refuses, because an autoloader finds the class by it; `--move-file` moves it, with its signature file, the folders beside them that hold the nested classes (`lib/round/spread.rb`), and the `require`s that name them. A nested name such as `::Round::Spread` changes in every signature file. |
| `tydy class A::B A::C::B` | Plans to put a class or a module into a namespace below its own. `class B` becomes `class C::B` where it stands, so its body keeps the nesting it had and no constant in it resolves to another one. Each reference takes the new part (`B` becomes `C::B`, `::A::B` becomes `::A::C::B`), and is written in full where another `C` comes first. Each file that opens the class opens `module C; end` before it, unless it did already, and the RBS declares a new module once. A file named after the class refuses until it is in the new namespace's folder; `move-file` puts it there. |
| `tydy delete-class NAME` | Plans to remove a class or a module that nothing names: each place the Ruby opens it, its RBS declarations, a file left with nothing else, and the requires of that file. |
| `tydy inline-constant CONSTANT` | Plans to put the literal a constant holds at every reference that resolves to it, and remove the assignment and its RBS declaration. A string is inlined only where every file that reads it freezes its string literals, so each reference is still the same object. |
| `tydy extract-constant FILE:LINE TEXT NAME` | Plans to name the literal whose text is TEXT on that line as a constant of the class it is written in: `NAME = TEXT` goes at the top of the class body, `NAME: Type` in the class's RBS, and the literal becomes `NAME`. A string is extracted only from a file that freezes its string literals. |
| `tydy move-constant CONSTANT CLASS` | Plans to move a constant that holds a literal into another class: the assignment with its comments, the RBS declaration, and every reference as the new path. An assumption names each file that reads it from another file now. |
| `tydy extract-module CLASS NAME METHODS` | Plans to move public methods of a class, with their comments and signatures, to a new module NAME in a file of its own beside the class's file, which the class includes. The module's RBS takes an interface of what the bodies call on self as its self type, so each call reaches what it reached. Outside Rails, the class's file requires the new one. |
| `tydy split CLASS NEW_FILE MEMBERS [--in FILE]` | Plans to move members of a class or a module, byte for byte with their comments, to a new file that opens the same class again, for a class that grew too long. MEMBERS is a comma list of `name`, `.name` for a class method, `Name` for a constant or a nested class, and `first..last` for a run of members in the order of the body. For a module of plain methods, a bare `module_function` moves with its methods and both names are checked. A literal `Data.define` assignment can travel with the class immediately below it when the body only adds instance methods. The sections (`private`), and lines such as `private_constant :NAME`, go with what they name, and the first file requires the new one after its class. A member that code reaches while the class loads refuses. `--in` says which file, where several open the class with such a member. |
| `tydy move-file FILE... FOLDER` | Plans to move files to another folder with every path that reaches them: requires, paths built on `__dir__`, the signatures rbs-inline generated, and mentions of the path in any text. The classes keep their names, so where an autoloader finds a constant by its path, use `tydy class --move-file`. It can adjust the literal in `File.expand_path("..", __dir__.to_s)` when the checker identifies the built-in calls. |
| `tydy split-local FILE:LINE NAME` | Gives one assignment to a reused method local and the reads of that value a fresh name. Steep checks every read. |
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
| `tydy cop COP [FILE:LINE]` | Screens `Style/ArrayFirstLast`, `Style/NumericPredicate`, `Performance/Count`, or `Style/HashEachMethods` against the type checker's resolved declarations and a trial type check on an isolated copy. Emits `candidate` and `blocker` records. `--write` writes the verified candidates and rolls back if the post-write type check changes diagnostics or return types. |

METHOD is `Owner#name` or `Owner.name`, as RBS names it.

| Option | |
| --- | --- |
| `--checker CMD` | The command that prints the calls JSON. `steep` runs Steep in the tydy process. By default tydy runs `scarp` when it is on the PATH, and Steep otherwise. Steep checks RBS files for new diagnostics as well as checking Ruby calls. |
| `--calls FILE` | Read the calls JSON from a file. |
| `--members` | Rename a Data member too. `to_h` and `inspect` show the new name, so the result is `checked`, not `proven`. |
| `--strict` | A literal that spells the name (`{total: 1}`) blocks too. |

---

[Japanese](README.ja.md)
