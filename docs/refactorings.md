# Refactorings

The refactorings that type-aware tools of other languages offer, what each is in Ruby with RBS, and where tydy stands.
The sources are the TypeScript language service (as VS Code offers it), IntelliJ IDEA and ReSharper, rust-analyzer, Rope for Python, and Rector for PHP.

`proven` means a replay of the command gives the same edits and every call reaches what it reached, with the new name read for the old.
`checked` means the checker runs after the write and sees the same program, or the files are put back.

## Done

| Refactoring | Found in | tydy | Proof |
| --- | --- | --- | --- |
| Rename a method, its overrides, and its signatures | all | `rename` | proven |
| Rename an interface's method with every class that fits the interface | IntelliJ (implementations of an interface) | `rename '_Name#method'` | checked |
| Rename a Data member and its keyword arguments | TS (rename property) | `rename --members` | checked |
| Find references | all | `refs` | |
| Judge whether a commit is a refactoring alone | | `safe` (replays the commands a commit names) | |
| Make an optional keyword required | Rope (inline parameter) | `require-keyword` (supply a literal default where omitted) | checked |
| Omit an argument equal to its default | Dart ([avoid_redundant_argument_values](https://dart.dev/tools/linter-rules/avoid_redundant_argument_values)) | `omit-default` (optional keywords with simple literal defaults) | checked |
| Remove a flag argument | Fowler (Remove Flag Argument) | `split-flag` (two forwarding methods, suggestions only) | |
| Inline a parameter | IntelliJ | `inline-param` (one fixed literal at every call) | checked |
| Use named arguments | Roslyn | `data-keywords` (one call to a plain Data constructor) | checked |
| Unify overloads | [typescript-eslint](https://typescript-eslint.io/rules/unified-signatures/) | `unify-overloads` (a private RBS method with one differing argument type) | checked |
| Extract a type alias | TypeScript, rust-analyzer | `extract-type` (one type in a method signature) | checked |
| Rename a type parameter | TypeScript, Roslyn | `rename-type-param` (one method type in handwritten RBS, including its bounds and block) | checked |
| Rename a type alias | rust-analyzer | `rename-type` (a project-local alias and its resolved references in handwritten RBS) | checked |
| Inline a type alias | rust-analyzer | `inline-type` (a local, nonrecursive alias without type parameters) | checked |
| Find values of the expected type | GHC (typed hole fits) | `fits` (existing keyword arguments, suggestions only) | |
| Extract an interface | Roslyn | `extract-interface` (suggest a structural contract and list the calls that would change target) | read-only |
| List missing cases | Go (gopls Fill switch) | `fill-case` (symbol literals left to the fallback) | |
| Merge identical case branches | Gleam (MergeCaseBranches) | `merge-when` (adjacent branches in a finite symbol case) | checked |
| Extract method | all | `extract` (a `return` in the middle of the method too, with a flag when the method may return nil) | checked |
| Inline method | TS, IntelliJ, rust-analyzer, Rope | `inline` | checked |
| Inline a single call | [gopls](https://go.dev/gopls/features/transformation#refactorinlinecall-inline-call-to-function) | `inline-call` (bypass a forwarding method and keep the public API) | checked |
| Generate a delegate method | rust-analyzer | `delegate` (two public calls without arguments, suggestions only) | |
| Use an existing method for a duplicate expression | Rope (Use Function) | `use-method` (a private helper of one parameter) | checked |
| Move instance method to the class of a parameter | IntelliJ, ReSharper | `move` | checked |
| Safe delete an unused method | IntelliJ, ReSharper | `delete` | checked |
| Make a method private when every call is on self | IntelliJ (change visibility), rust-analyzer (fix visibility) | `private` | checked |
| Remove an unused parameter | IntelliJ (safe delete parameter), rust-analyzer, Rope (change signature) | `drop` | checked |
| Turn positional parameters into keywords | TS (convert parameters to destructured object), Rope (change signature) | `keyword` | checked |
| Rename a parameter, and a keyword's label at calls | all | `param` | checked |
| Remove a redundant type assertion | TypeScript (no-unnecessary-type-assertion), Kotlin (detekt) | `drop-assertion` (a method local assigned once) | checked |
| Write the inferred return type | TS (infer function return type), rust-analyzer | `annotate` | checked |
| Reorder parameters | IntelliJ, ReSharper, Rope (change signature) | `reorder` | checked |
| Preserve Whole Object | Fowler, Refactoring (2nd ed., chapter 11) | `preserve-object` (adjacent reader arguments of a private method, suggestions only) | |
| Introduce a parameter object | IntelliJ, ReSharper | `group` (a `Data.define` for required positional parameters next to each other) | checked |
| Add a parameter with a default | IntelliJ, Rope (change signature) | `add` (a keyword) | checked |
| Rename a constant | all | `constant` (a value, not a class) | checked |
| Rename a class or a module | all | `class` (`--move-file` moves the file an autoloader reads) | proven |
| Put a class or a module into a namespace below its own | ReSharper, RubyMine (move) | `class A::B A::C::B` | checked |
| Safe delete a class | IntelliJ, ReSharper | `delete-class` (with the file that holds nothing else) | checked |
| Inline a constant | IntelliJ, ReSharper | `inline-constant` (a literal whose value is the same object each time) | checked |
| Extract a constant | IntelliJ, ReSharper, Rope | `extract-constant` (a literal, into the class it is written in) | checked |
| Move a constant to another class | IntelliJ (move static member), ReSharper | `move-constant` (a literal) | checked |
| Extract a module | IntelliJ (extract superclass, extract interface), ReSharper (extract interface, extract superclass) | `extract-module` (public methods, into a module the class includes) | checked |
| Move a file to another folder | TS (update imports on file move), IntelliJ (move file) | `move-file` (requires, `__dir__` paths, generated signatures, and mentions), for a project with no autoloader | checked |
| Split a long class into files | TS (move to file, move to new file), rust-analyzer (extract module to file) | `split` (the same class opened again in a new file; what loading reaches stays) | checked |
| Split a reassigned local | Fowler (Split Variable) | `split-local` (one assignment and the reads it supplies) | checked |
| Inline a local variable | all | `inline-local` | checked |
| Extract a local variable | all | `extract-local` | checked |
| Pull up a method | IntelliJ, ReSharper, Rope | `pull-up` (a public method outside Rails controller hierarchies) | checked |
| Push down a method | IntelliJ, ReSharper | `push-down` (a public method, to one subclass) | checked |
| Make a class method an instance method | Swift (import as member) | `instance` (a first parameter of the same class) | checked |
| Make a method static | IntelliJ (make static), ReSharper (make static), rust-analyzer (convert to associated function) | `static` (a public method that reads nothing of its object) | checked |
| Write `&:name` out as a block | Ruby only (RubyMine's "convert to block") | `block`, when every method the call reaches yields one value | checked |
| Rename an instance variable | Sorbet LSP (FieldRenamer) | `rename-ivar` (one class with handwritten RBS) | checked |
| Encapsulate an instance variable | TS (generate get/set accessors), IntelliJ | `encapsulate` (a private reader) | checked |
| Screen and rewrite RuboCop cops with type checks | RuboCop (`Style/ArrayFirstLast`, `Style/NumericPredicate`, `Performance/Count`, `Style/HashEachMethods`) | `cop` (candidate screening with isolated trial checks; `--write` rewrites and rechecks) | checked |

## Planned, in order

None now.

## Not planned

| Refactoring | Why |
| --- | --- |
| Turn a block into `&:name` | RuboCop's `Style/SymbolProc` does it, and it hides the call from the type checker |
| Pass `&method(:name)` for a block | the type checker sees a `Method`, not the call, so a rename could no longer follow it |
| Replace conditional with polymorphism | the shape is a design choice, not one a type proves |
| Convert to async, optional chaining, template strings | no Ruby counterpart that types decide |
