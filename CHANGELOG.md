# Changelog

## [Unreleased]

- A rename goes past a handler or an assertion that reads an exception only in ways that give the same under both names, as `error.class`, `raise error`, and `assert_includes error.message, "no such shelf"`. Before, any such read stopped the rename of a method that a call reaches on a value that may be nil.
- A rename also goes past a handler that does nothing with an exception but report it: a line for `Rails.logger`, `Sentry.capture_exception`, or the `puts` of a command. The text then names the method by its new name, so each such place is an assumption, and `--strict` refuses it. It refuses as before where the project may read the text again, as with a logger or a formatter of its own or a test that looks into the log.

- A name that a test only reads from a parsed answer, as in `assert_equal 6, response.parsed_body["title"]`, no longer counts as an attribute that a record may hold. The test may hold the answer or a part of it in a local, and do nothing with it but compare it with literals or ask it its size and the like. It counts in a class below `ActionDispatch::IntegrationTest`, where no code that the test could run names `parsed_body`.

- With `--templates DIR`, a rename follows `json.total shelf.total` in a Jbuilder template also where `shelf` has no type and the folder says what it stands on (`apart.within`). Before, it refused a line with both names.

- A rename of an interface's method, as `tydy rename '_Paper#total' amount`, also takes a class that has the method by an interface it includes, as a generator writes a record. Before, it left such a class with the old name.

- `tydy rename 'Order#total' amount` goes on past a call through an interface with no list where `Order` alone has all the interface's methods in the RBS. It renames the interface's method too and says the same assumption as `tydy rename '_Paper#total' amount`, which was needed before. Where more classes fit, another class of the project has a method of the name, or a text of the project has a `method_missing` or spells the name as a symbol or in a string, it refuses as before. A send that shows neither its method nor its arguments is listed as an assumption. A class of the project that has another method of any such interface in its Ruby only now refuses, and not for the first interface alone.

- A rename past a record's attributes also reads the queries in files that are no Ruby, as `config/queries.yml`, `db/top.SQL`, and what stands behind `__END__`.

- A rename writes `{ title: }` and `show(title:)` as `{ title: label }` and `show(title: label)`. Before, it changed the key with the call. A template's `<%= { title: } %>` is written the same way; before, its call was left.

- A rename refuses where a line of `delegate` takes the method's name from a list, as `delegate *%i[title], to: :leaf` does, or where a line of Ruby's `Forwardable` calls the name, also as `delegate [:title] => :leaf`. A list that the text fills later, and a hash for the line, count too. Before, it left the line, which then raised.

- A rename takes the method that Active Support's `delegate :title, to: :leaf` makes along with the one it calls, and the symbol in the line with them. The RBS says which objects `leaf` gives, or the folder of `--templates` does (docs/templates.md), which is an assumption. It refuses where one of these objects answers with another method, and where the line has a `prefix:`.
- The names in a line of Active Support's `delegate` and the title of a `test "..." do` no longer count as attributes that a record may hold, and `require "delegate"` no longer counts as another body of `delegate`.
- With `--templates DIR`, a row of `apart.rows` may name `singleton(::Order)`, so a class method is renamed past the calls that reach no class of its family.
- A rename no longer stops at a send by a parameter where every caller writes a symbol for it and none of them defines a constant or runs code: it took such a send for one that may assign a constant.
- A rename follows `shelves.map(&:title)` where `shelves` is one of several classes that include `Enumerable`, or the objects answer the method through an interface that its classes include.
- A rename follows a name written in `send(:title)`, `stubs(:title)`, and their kin in more projects: a class that extends a module, an unsaved record, and a project that spells `method:` or `"send"` where nothing can define a method. It also refuses where a template, a script, or a string of code may give `send` or `stubs` another body, which it did not read before.
- With `--templates DIR`, a name that is a local of the compiled template on any line no longer stops a rename where the view and the method's classes have nothing to do with each other.
- A record behind a call with no type, as one of `apart.within`, no longer stops a rename by the `method_missing` that Active Model gives every record. It answers only the attributes of the record, so the rename refuses where the schema, SQL, a symbol, or a string of the project writes the old name or the new one, bare or between an affix of Rails (`title_was`), and where the project or a gem changes what counts as an attribute. Else it is an assumption. An attachment of Active Storage hands a name on to its blob, so there the blob is asked the same.
- Where only some classes behind a `_Shared` interface of sigfactory get the new name, and no call goes through its member, the rename takes the member out of the interface. Before, it refused.
- A module that the project's Ruby writes and no signature declares no longer counts as one that may give nil any name, where a script mixes it into every object with an `include` at the top of its file. Its methods are read from its text.
- A rename refuses where the project's Ruby may give a class the old name or the new one in a way that its RBS does not say: `Page.define_method(:label)`, `Page.include(Late)` of a module with such a method, a struct's member, a delegator, a string run as the body of the class, or a body opened under another constant. Before, such a rename could change what a call answers.
- A test of a view no longer stops the rename of a helper where the routes mount an engine with no `as:`, if the gem of the engine shows the name that Rails gives it.
- With `--templates DIR`, a rename follows a call with no type where the folder's list names the classes of every object the call can stand on, as the reader of a polymorphic association (`apart.within`, docs/templates.md). Each such call is an assumption, and `--strict` refuses it.

- A rename of an instance method takes the class method that a library writes for it along, as Active Support does on a class of `CurrentAttributes`, where the RBS marks the class method `forwards_to` the instance method

- `tydy rename` reads `%a{implemented_by_includers}` on an interface as a list of the classes that the RBS gives a module whose self type is the interface, such as the views that hold a Rails helper.

- A route that `resource` draws for an action its controller lacks no longer stops the rename of that action in other controllers on Rails 8, whose lazy routes give every controller a `method_missing`.

## [0.8.0]

- A rename through a method marked `forwards_to` also refuses where a method that runs with the forwarding class as self mixes in a module, or runs in a loop or a block of an installer, that may give the class the old or the new name. Code whose every name is written and is another one passes.

- A call through a method marked `forwards_to` no longer stops at a macro whose `class_eval` string only writes defs, where every caller hands it a symbol and none names the method or its new name. A send by a parameter counts as a send of each symbol its callers write

- A rename through a receiver that may be nil no longer stops at a `rescue` or an `assert_raises` that cannot read the old name: one that takes no NoMethodError and asks the exception only for plain facts, or an assertion whose exception nobody reads. Code that may give `test`, `each`, or the assertion another body, or that spells the name of the test, keeps the refusal, and so does `ObjectSpace`. Where the project sends a name that no text shows, the rename says in an assumption that such a send runs no test. Compiled templates are read as Ruby instead of as text.

- The `bin/bundle` that Bundler wrote no longer counts as a reader of the exception that a call on nil raises, and an ERB template that nothing compiled is read by its tags

- A rename refuses a call on a local that a block, a lambda, a loop, a `rescue`, or a pattern writes again with an object of another class. The type checker keeps the type of the first write there and says nothing, so the rename was written and the program broke. A call behind such a local, or on a local made from it, is refused too.

- With `--templates DIR`, a rename follows the calls behind one that raises on nil, as `label` in `Desk.open.refresh.label`, where the folder's `calls.json` says what they reach (`past_nil`, docs/templates.md). It still refuses where nil answers the new name or code may read the name in the exception.

- A rename accepts the last def of a `class_methods` block where the call is a statement and reaches `ActiveSupport::Concern#class_methods`, which only returns the name. Project code that may give `class_methods` or `module_eval` another body keeps the refusal. This counts a name made at run time, code in a string, a file of any name that Ruby can load, and a trace.

- Rename can follow a single Mocha `any_instance.unstub` selector when the class and dispatch are known and the statement discards the returned names.

- Rename refuses a Mocha selector when project code can redirect the double or its any_instance proxy.

- A rename follows implicitly missing elements through arguments returned by a chain of project methods.

- A rename checks nested literal splats and stops when a mutable array or keyword hash can supply nil to a call whose behavior on nil can change.

- A rename checks earlier arguments used as defaults and array literals expanded into a call for implicitly missing elements.

- When a method returns an optional parameter, a rename now checks for implicitly missing elements in its default if the caller omits the argument.

- Rename reads overloads on RBS interfaces when checking nullable receivers, avoiding a class lookup error.

- A rename refuses when a local can pass the old or new method name as a symbol block argument.

- A rename now refuses when an included RBS interface hides the Ruby method a symbol proc may call.

- When a symbol proc blocks a rename, the diagnostic points to the block argument and flags an untyped or failing call before suggesting block expansion.

- A method rename now checks for project changes to `Symbol#to_proc` before rewriting `&:name`. Block expansion shares that check. A symbol proc naming the destination also blocks the rename.

- A rename now refuses to rewrite a captured Method unless the code calls it immediately with `.call`. A retained Method can reveal its original name.

- Renames now check computed method predicates with an implicit receiver, including checks inherited from a parent class.

- A rename now refuses a computed name in a method predicate with an explicit receiver, including `respond_to?` and `method_defined?`.

- Method renames now check whether a send or method predicate uses the destination name, including through another send.

- A method rename now refuses a computed method lookup or a lookup of the destination that may start succeeding after the edit.

- A rename now refuses a literal call through `send` or a related method when an indirect definition or alias could have replaced it.

- In a Jbuilder line such as `json.total shelf.total`, rename can change the typed argument call while preserving the field name when the source and compiled calls agree.

- A rename now stops when a compiler adds a local that can hide a helper call on a later template line. The refusal explains how to check each render for the missing local.

- A rename can now keep a call on a known receiver beside a same-named call on a receiver that may be nil when checking the edited file.

- For a computed method name, a rename points to the message in a chain. With `--strict`, two such calls on one line have separate columns.

- A rename now accounts for aliases of forwarding classes made by `const_set`, including computed constant names.

- A rename now checks for constant assignments that can hide a forwarding class behind a second name.

- A rename now refuses when a Ruby file outside the checker defines the destination on a marked forwarder or its subclass.

- When more than one source location can make nil answer a method, a refused rename now points to up to three additional locations and counts the rest.

- A rename refuses a literal call on a class when an extended module supplies the method. A module singleton of the same name is a separate method.

- `rename-ivar` now refuses ambiguous reopenings, inheritance and aliases even when a constant path contains spaces after `::`.

- With Steep, a Mocha double stays a blocker when an assignment or a second declaration can shadow the checked class name. Direct uses of `const_set` or `remove_const` also keep doubles as blockers.

- Rename can leave a local read in the first line of ERB or Jbuilder when the compiler binds the local from `local_assigns` and preserves the exact expression, and the target belongs to separate classes outside the view ancestry.

- When Rails draws both PATCH and PUT for the same resource update, rename now reports the conventional action name as fixed.

- A rename checks leading required arguments and explicit keywords returned by a project method for lookups that can silently return nil.

- A rename now refuses a literal selector passed to `send`, `__send__`, `public_send` or `method` when a lookup can silently supply nil.

- A rename now follows an implicitly nullable lookup returned by a project method, including direct delegation and explicit returns.

- A rename now checks which lookup supplies a receiver through case, begin and rescue expressions.

- A rename now checks RBS overloads marked `implicitly-returns-nil` when nil can answer a selector or an exception may reveal its name.

- A refusal involving an exception on nil now points to the nullable variable or the call producing the receiver when the checker identifies it.

- A rename now refuses a call on a nullable receiver when an exception handler may read the method name.

- With Steep, a rename now accounts for assignments to other locals skipped by `||=` or `&&=`.

- With Steep, a call on the result of `||=` or `&&=` on an instance or global variable now accounts for the value the variable can keep.

- With Steep, a local assigned by `||=` or `&&=` may keep its previous value. A rename now refuses when the two receiver types differ.

- For an unresolved call from a noted file, `tydy refs` and `tydy rename` now explain when to regenerate the templates folder.

- `tydy refs` and `tydy rename` refuse a call when an untyped argument can select another overload with a different result, including a result passed through parentheses or a local variable in Ruby. The same check applies to a literal method name in `send`, `__send__`, `public_send` and `method`.

- Before renaming a call on a receiver that may be nil, check whether a hook of a module that the code mixes into `Object` can give nil the old or new method. The check follows the modules inside that module, and the refusal names the line that may add the hook, or the line that mixes the module in where only a signature declares one.

- Refuse to edit the name in `send`, `public_send`, `__send__` or `method` when the project may have replaced the dispatcher. A replacement can pass the name to a different object.

- A rename now checks individual keyword and record values, keyword splats and collection element types before relying on an overload's result. An untyped element or an omitted key can change which method the next call reaches.

- A named keyword rules out an overload that takes no arguments. A keyword splat alone can still be empty.

## [0.7.4]

- `tydy move-file` preserves home paths in `File.expand_path` and refuses to use a local or overridden `__dir__` as the file's directory.

- `tydy split` refuses to reorder writes to a moved constant or change the receiver of `Data.define` through a parallel or conditional assignment.

- New split files identify the reopened owner after magic comments. Subsequent splits keep adjacent requires together.

- `tydy move-file` adjusts a relative path in `File.expand_path("..", __dir__.to_s)` when it can identify the built-in calls.

- An explicit `--checker /path/to/scarp` runs outside the caller’s bundle so its RubyGems wrapper can activate the selected installation.

- `tydy split` carries a bare `module_function` section into the new file for modules of plain methods. It checks both the private instance method and the singleton copy.

- `tydy safe` groups skipped replays by the earlier change to checker inputs in the final result.

- `tydy split` moves a literal `Data.define` and its adjacent class reopening together when the body only adds instance methods.

## [0.7.3]

- `tydy block` refuses to expand a symbol proc when code inside a class or module may change `Symbol#to_proc` through `Symbol` or `Object::Symbol`.

- When expanding a symbol proc adds an untyped call, the rollback report suggests checking the type of the yielded value.

- When `tydy block` cannot find the requested name, it shows which name to pass if the line has a single symbol proc with a supported name.

## [0.7.2]

- Renaming a method now updates its name in each forwarding declaration's `forwards_to` annotation so the next rename can follow the same link.

- When recompiling fails after a rename, tydy puts the files back and reports the failure without counting calls that lost their type notes as changes.

- When a call on a union with `nil` blocks a rename, tydy now points to project code that may give `nil` the old method name.

## [0.7.1]

- When a call blocks a rename, the fix can now point to the checker's missing method, argument type or overload diagnostic at the selector or argument.

- `tydy rename` refuses a method defined under the old or new name inside a `Class.new`, `Module.new`, `Struct.new` or `Data.define` block. A subclass built this way can intercept a renamed call.

## [0.7.0]

- `tydy rename --premises FILE` shows rows from a saved JSON Lines report that name a method in the family or point to an edited line. It also counts unmatched rows for separate review.

- When a receiver is an untyped numbered block parameter such as `_1`, the hint points to the block and the method that yields to it. Hints also omit the enclosing name when the checker supplies none.

- `tydy rename` refuses a name defined by a Rails scope and a method that a separate signature may expose through `delegate_missing_to`. A write could leave the scope definition or delegated calls under the old name.

- `tydy rename` refuses to rely on a conditional override to leave a call unchanged. If the override never runs, the call can still reach the renamed method.

- `tydy rename` follows calls typed through an interface that a class includes to the class or module that implements the method. Previously the plan could leave those calls unchanged and fail the check after writing.

- `tydy safe BASE [HEAD]` says which commits leave the program as it was, for a pull request in CI. A commit is `safe` when it changes only comments, layout, signatures, documentation, or adds tests, or when the refactorings its message names (`Tydy: rename 'Item#total' price_total`) give the same files when tydy runs them again on the parent. For every other commit it lists the methods and files to read, and exits 1. A trailer can name only a refactoring inside the project, and none runs on signatures or a Steepfile that the same range changed (docs/decisions/0006-safe-commits.md).

- `tydy rename` no longer takes a script such as `bin/release`, which runs in a process of its own and names no code of the project, for one that may give nil a method. Before, an `include SSHKit::DSL` at its top refused every rename that a call on a value or nil reaches.

- A write is no longer rolled back only because the type checker went on counting its type variables from 9 to 10 between the two runs.

## [0.6.0]

- `tydy rename` leaves a route that names an action its controller does not have, as `resource :profile` names `new`, when it renames that action of another controller. Before, each such route refused it.

- `tydy rename --templates DIR` renames the route of an action that a module gives its controller, or refuses it as for the controller's own actions. Before, the rename went through and the route kept the old name.

- `tydy rename --templates DIR` leaves a call with no type where the folder lists it as one that reaches no object of the method's class, such as a call that stands on no controller. Each is an assumption, which `--strict` refuses, and the write is `checked` in place of `proven`. `docs/templates.md` has the format.

- `tydy rename` renames the action in a route whose helper has the same name, as in `get "/top" => "topics#top", as: "top"`, and keeps the helper's name. Before, the line refused since it spelled the name twice.

## [0.5.0]

- `tydy rename '_Paper#total' amount` and `tydy refs '_Paper#total'` take a method of an interface. The rename covers every class that the RBS gives all the methods of the interface, the calls through it, and the interface itself, and lists those classes as an assumption. It refuses where the project's Ruby shows another class that may fit, where every object fits, and where a library's class does. A rename of one class's method that stops at a call through an interface now names the interface's method to rename.

## [0.4.0]

- `tydy rename` renames an `attr_writer`, which becomes `def cost=(value)` that sets the old variable, and each half of an `attr_accessor`, whose other half stays an attribute. A line such as `item.price += 1` refuses with a way to write it out.

- `tydy class A::B A::C::B` puts a class or a module into a namespace below its own. The class keeps the nesting of its body, each reference takes the new part of the name, and a new module is opened before the class and declared in the RBS.

- `tydy class` renames the references in a Ruby file the type checker did not read, such as a test, where the syntax settles what the constant names. Before, any mention of the name there refused the rename, one in a comment included. A name that the syntax does not settle still refuses.

- `tydy class` and `tydy constant` refuse a string or a symbol that is the whole path of the constant, as in `Object.const_get("Shop::Tax")`. Before, only the last name alone did, so such a line kept the old name.

- `tydy rename` settles more names in a file the type checker did not read, such as a test, from its syntax. `Shop::Item.total(rows)` is renamed or left by the class its constant names, through `Item = Shop::Item` too. A call on self in a class that defines the name itself is left, and in a block of that class it is listed as an assumption, as is the def. A key of a hash (`{ total: 1 }`, `row.fetch("total")`) is an assumption, as it is in a checked file. Every other spelling there still refuses.

## [0.3.0]

- `tydy rename` renames the name in `private_class_method :total`, `private :total`, `protected :total`, and the public ones, a list such as `private %i[total raw]` included, where the call is in the body of a class whose method of the name is the renamed one. Where it is another method, the line is left. Before, the first form refused the rename, and a list was only listed as an assumption though the old name in it raises NameError.

- `tydy refs --each` keeps what it read of the project's Ruby between methods. On a project of 2,484 Ruby files each method after the first takes about 2 seconds in place of 10.

- `tydy rename` follows `items.map(&:total)` and Active Support's `item.try(:total)`. The RBS of `map` says what it yields, and where every class of that reaches the method, the symbol is renamed. Where each reaches another method, the symbol is left and does not block. A block that takes more than one value, an element that may be nil or is `untyped`, and a mix of the two still refuse, and `tydy block` still writes the block out.

- A call on a value that may be `untyped`, such as `(flag ? card : given).fee` with an untyped `given`, refuses a rename. Steep and scarp leave the untyped part out when they join types, so before the rename was written with the verdict "proven", and the call on the other object kept the wrong name. tydy now needs scarp 0.4.0 or later, for its `--exact-joins`; it stops with an older one and names the update. `--checker steep` works as before.

- `tydy rename` of an `attr_reader` keeps the instance variable: `attr_reader :price` becomes `def cost = @price`, and the RBS `attr_reader cost (@price): Integer`. Names listed beside it stay in their `attr_reader`, and the type comment of rbs-inline is kept with a `# @rbs @price` line. Before, the new reader read `@cost`, which nothing wrote, and a class whose RBS declares `@price` got nil with the verdict "proven".

- `tydy rename` refuses where one object may have a method of the old or the new name of its own: `def card.fee`, `class << card`, `card.define_singleton_method(:fee)`, a def in `card.singleton_class.class_eval` or `card.instance_eval`, and `card.extend(Extra)` where `Extra` answers the name. A receiver of an unrelated class, by its type or as a constant, does not block. Before, some of these renames were written, and the object answered with another method.

- `tydy rename` refuses `alias_method :kept, computed_name` in a class of the family unless the source shows that the name is another one, and a new name that only the Ruby defines there by an attribute, an alias, `define_method`, or `delegate` with its prefix. A `define_method`, a `define_singleton_method`, or an attribute with a computed name is listed as an assumption.

- `tydy rename` of a writer such as `price=` leaves an `attr_reader :price` beside it, and a rename of a reader an `attr_writer`. Before, the other half refused the rename.

- `tydy split CLASS NEW_FILE MEMBERS [--in FILE]` moves members of a class or a module that grew too long, byte for byte, to a new file that opens the same class again. Private sections and lines such as `private_constant :NAME` go with what they name, and the first file requires the new one after its class. A member that code reaches while the class loads refuses, as does one that reads `__FILE__`, one defined twice, and a project with an autoloader. The checker then compares every call at the line its text went to.

- The check after a write no longer counts the order of a union's members, which scarp prints in the order of the files. Before, a write that moved a file was put back for `(A | B)` against `(B | A)`.

- `tydy move-file FILE... FOLDER` moves files of a project that requires them by hand to another folder, with the requires, the paths built on `__dir__`, the generated signatures of rbs-inline, and the mentions of the path from the root in any text. A computed require, a file that reads its own place in another form, a pattern with a folder that would lose a file, and a project with an autoloader refuse the move.

- `--calls` works with a checker that ran in another bundle, where the rbs gem is another copy. Before, tydy added its own `stringio` signatures to the checker's, and stopped with "Duplicated declaration: ::StringIO::VERSION".

- `tydy rename` reads a call on `((::Owner & ::Owner::_Unsaved) | nil)` as it reads one on `(::Owner | nil)`: an intersection of a class with interfaces is an object of the class, as long as no interface of it declares the name. Before, such a call refused every method of the name in the project.

- `tydy rename` asks the project's Ruby, and not only its signatures, whether nil answers the old or the new name. A file that reopens `NilClass`, `Object`, or `Kernel` with the name, or that may give nil any name (`method_missing`, a mixed in module that no signature declares, a computed `define_method`, the class of nil handed on as a value), refuses the rename. Before, the rename was written, and the call on nil gave another result.

- `tydy rename` reads `%a{forwards_to: ::Owner.name}` (or `::Owner#name`) on a method member of the project's own RBS as a method that only calls the named one, as a relation calls a model's class method (docs/decisions/0003-forwards-to.md). When the source is in the family, calls that reach the forwarder, alone or in a union with the source, are renamed with it, and so is the forwarder's declaration. A rename of the forwarder itself is refused and names the source. A second mark, a source with another name or that no RBS declares, a chain of marks, an override of the forwarder, and a def of the name in the forwarder's class are refused with their place.

- `tydy rename` and `tydy refs` read `%a{mailer_action: PREFIX ...}` on a class method, the class-level call Action Mailer answers with the instance action of the name. The class method joins the action's family, its calls are renamed with it, and the action's views under the first prefix move to the new name (`move` lines, and `moves` in the result). A view under a parent's prefix, a view of the new name, a locale key under the action, a file that names the template path or chooses templates or view paths, and a def of the class method are refused. Without the annotation, a class-level call refuses the rename as before.

- `tydy rename` renames the literal of a Mocha double, `obj.stubs(:name)`, `obj.expects(:name)`, and `C.any_instance.stubs(:name)`, when the checker says the call reaches Mocha's own declaration and the subject is of one class whose method of the name is in the family. A subject of one class and interfaces counts when no interface declares the name. Any other double, a hash of names, and RSpec's `receive` still block.

- `tydy rename` reads a call the checker refuses on a receiver that may be nil, such as `(::Owner | nil)`, as a call on the other alternatives, since nil would raise. When each of them, and each class below one, answers the name, the call reaches those declarations: it is renamed with the family, or left when they are another method of the name. Before, such a call refused every method of the name in the project. A receiver that is not a union of class names, an alternative that does not answer the name, or nil answering the name or declaring its own `method_missing` is refused as before. A rename whose new name nil answers is refused where such a call reaches the family.

- A `--templates` folder that holds noted texts and no compiled template or routes file leaves the templates and the routes file read as without the folder. Before, every name a template or the routes file spells was refused with "the compiled templates hold no text".

- With `--templates`, the folder can hold noted texts: a project file with the comments a generator hands its own checker, such as `# @type self:`, and the checker's calls over it (`noted` in `templates.json`, docs/templates.md). tydy reads those calls in place of the file's own, so a call that only a note resolves is renamed with the method. A noted text whose file changed after it was written is refused, and a write over noted calls needs `--compile`, which writes the folder again for the check.

- `tydy rename` reads `%a{implemented_by: ::A, ::B}` on an interface as the only classes behind a call through it. When those classes and the classes below them answer the name with the family alone, the call and the interface member are renamed with it. When they reach another method of the name, the rename is refused. A list that names something other than a class, a class that no RBS declares or that lacks a method of the interface, or that leaves out a class that includes a module whose self type is the interface, is refused with its place. An interface with no list is refused as before.

- `tydy rename` refuses a method whose family holds a declaration in the project's own signature files that no Ruby of the project writes in that owner, such as a library class a generator declares there (`to_param` of a model, `perform` of a job): it is the library's. A method the project writes in the owner, by a `def`, an attribute, an alias, a delegation, or `define_method`, stays the project's.

- With `--templates`, a name inside a string, symbol, or regexp of a template's Ruby is a literal, as in a Ruby file, not a call that the compiled template must hold, and a name such as `/` or `[]` is spelled only where the template's Ruby calls it.

- `tydy refs` refuses a method that no signature declares and nothing reaches, with the blocker `tydy rename` gives ("could not find ... in the project"), where it called it complete with no reference. The calls Steep gives in process name the core and the libraries the target loads, so the same calls saved as JSON and read with `--calls` give the same family; before, a saved file named no library, and a subclass lost its superclass there.

- `tydy rename` refuses an action that a router calls by name and the type checker cannot see: a public method of a controller that a `resources` line reaches by convention, or whose name picks a template in the controller's view folder. Such a rename used to be written. The templates folder can hold the compiled routes (`routes`, `unsettled_routes`, and `default_render` on a template, docs/templates.md): a route that spells the action (`post :retry`, `to: "posts#retry"`) is renamed with it, keeping its path.

- `tydy rename` renames `send(:name)`, `public_send(:name)`, `__send__(:name)` and `method(:name)` when the checker types the receiver as one class or module and the name reaches a method of the family there, and renames an `alias`, an `alias_method`, and an RBS `alias` in a class of the family with the method. An untyped receiver, a union or interface receiver, `&:name`, and an alias outside the family still block.

- A `send`, `public_send`, `__send__`, or `try` whose name is made at run time adds its assumption to a rename only where it may reach the method: the name's spelled values match the old or the new name, the receiver's type is related to the owners, and a constant receiver is one the project opens.

- `tydy rename` and `tydy refs` take compiled templates with `--templates DIR` (docs/templates.md), with the declarations a view forwards to the project's methods and the templates the caller could not compile: a call in a template's Ruby is renamed when the checker's calls over the compiled template say it reaches the method, and `--write` runs `--compile CMD` and checks the templates compiled after the write. Without the folder, a template's text, CSS classes and ids, comments, and the locals of its Ruby no longer block a rename; only its Ruby does.

- `tydy refs --each FILE` answers many methods in one process (one a line, `-` reads stdin): it reads the calls, the RBS and the sources once and prints one JSON line a method with its exit status and the lines `refs METHOD` prints for it. A plan reads each signature file once for the whole process, and turns RBS character offsets into bytes in C, so a large generated signature file no longer slows every method.

- `Hierarchy#family` stops crossing `BasicObject#initialize` and `Object#initialize` so unrelated initializers are not merged into one family, and `rename` / parameter refactorings refuse `#initialize` directly with a single constructor blocker instead of listing every library `#initialize`.

- `tydy cop` rejects subclasses of `Array`, `Hash`, or `Integer` only when a subclass overrides one of the cop's target methods, so unrelated framework subclasses no longer block `Style/ArrayFirstLast`, `Style/HashEachMethods`, `Performance/Count`, or `Style/NumericPredicate`.

- Support `--write` on `tydy cop` to apply verified candidates with post-write type-check verification and automatic rollback on mismatch.

- Fix `tydy private` on `def self.name` singleton methods to emit `private_class_method def self.name` instead of invalid `private def self.name`.

- Added `Style/HashEachMethods` screening to `tydy cop`, matching `Hash#each { |k, v| ... }` when only one parameter is used (`each_key` / `each_value`), explicitly rejecting `keys.each` / `values.each`, dynamic binding observation, `untyped` hashes, and altered `Hash`.

- Added `Performance/Count` screening to `tydy cop`, matching `Array#select { ... }.count` chains with literal blocks free of `break`/`next`/`redo`/`return`, excluding `&` block arguments, `untyped` arrays, custom collections, and altered `Array`, and trial-checking `::Array#count` returning `::Integer`.

- Added `Style/NumericPredicate` screening to `tydy cop`, restricting `> 0`, `< 0`, and `== 0` candidates to `::Integer`, parenthesizing non-atomic receivers, excluding nilable/untyped/non-`Integer`/altered `Integer`, and trial-checking `::Integer#positive?`/`negative?`/`zero?` returning `bool`.

- Added read-only `tydy cop COP [FILE:LINE]` command with `Style/ArrayFirstLast` screening, verifying `::Array#[]` resolution, excluding tuples/untyped/subclassed or refined `Array`, and trial-checking replacement diagnostics and return types in an isolated copy.

- `group` refuses before writing when the target method has no RBS signature (inline or `.rbs`) for the grouped parameters, instead of proposing empty `#: ` member annotations that fail on `--write`.

- `group` decodes sliced argument expressions as UTF-8 (refusing invalid UTF-8 before writing) and `Plan#write` writes edit bytes directly, fixing `JSON::GeneratorError` and encoding errors when grouped arguments contain multibyte UTF-8 literals such as Japanese strings.

- `Calls#differences` alpha-normalizes singly and multiply numbered Steep type variables (such as `T(1)(2)`) per entry so identical rechecks report no spurious differences while distinct type variables stay distinct.

- `rename` stops lexical superclass resolution at the first enclosing constant declared in RBS, so an inner class shadowing a top-level class of the same name no longer triggers a false missing-descendant refusal.

- `rename-ivar` no longer refuses unrelated `YAML.safe_load` / `Psych.safe_load` calls without `permitted_classes:` reaching the target class, `include`/`prepend`/`extend`/`define_method` calls targeting another constant class, or `instance_variable_get`/`set`/`defined?`/`remove_instance_variable` calls with a literal name distinct from both the old and new instance variable names.

- `rename` treats test-double calls (`stub`, `stubs`, `expects`, `unstub`, `receive`, `receive_messages`, `have_received`, including hash-key forms such as `stubs(name: value)`) as dynamic dispatch so renaming a stubbed method refuses instead of silently bypassing the stub.

- `rename` and parameter refactorings such as `require-keyword` no longer treat a typed `try` / `try!` call as runtime method dispatch when every resolved declaration is an ordinary method defined in checked source with no dynamic dispatch or `super`.

- When a module prepended to an ancestor defines the same constant, local extraction refuses `const_source_location` and names both owners (`const_get` selects the module, `const_source_location` selects the ancestor). A direct `include` of that module on the receiver stays refused and names the same owner for both lookups.

- `encapsulate` no longer refuses spaced multi-character binary operators such as `@codes << code`, `@base ** 2`, and `@base && true` as ambiguous argument calls.

- Literal matching in `rename`, `rename-ivar`, and `const_source_location` skips string/symbol literals whose unescaped bytes are not valid UTF-8 (such as `"\xFE".b`), preventing `ArgumentError: invalid byte sequence in UTF-8`.

- `add` inserts `# @rbs name: Type` above the `def` in `rbs_inline: enabled` files that do not use a `#:` method-type comment, so regenerating RBS with `rbs-inline` preserves the parameter type.

- `inline-local` can inline a single-use value into the predicate of a `case` statement on the next line, while still refusing reads inside `when` clauses or branch bodies.

- tydy needs Ruby 3.4 or later. Ruby 3.3 is no longer supported.

- Local extraction and inlining accept qualified nested namespace receivers (`::A::B.const_source_location(:NAME, false)` and inherited lookup along nested single-opening superclass chains) while refusing lexical receivers (`B.const_source_location`) that outer namespaces can shadow.

- `move-constant` and `inline-constant` refuse when removing or inserting a constant assignment would move the declaration line of a sibling constant observed by `const_source_location`.

- Local extraction and inlining can keep `::Owner.const_source_location(:NAME)` along any finite single-opening superclass chain whose steps are established earlier in the same file or by a top-level `require_relative`, with no mixins targeting the chain and the selected definition keeping its file and line.

- Local extraction and inlining can keep `::Owner.const_source_location(:NAME, false)` when the unique direct constant definition keeps its file and line.

- Local extraction and inlining can keep a direct literal `method(...).source_location` query when every possible visible declaration keeps its line.

- Local extraction and inlining check the line of each unchanged `__LINE__` in the proposed source. They can accept edits whose line shifts cancel at every observation.

- Local extraction and inlining also check explicit `source_location` and `const_source_location` queries before shifting a declaration.

- `extract-local` and `inline-local` refuse edits that could change a later `__LINE__` or a project stack observer.

- `inline-local` can carry a trailing type assertion from an extracted assignment back to its argument line. It refuses when the substitution would change an existing assertion's target.

- `extract-local` preserves a trailing type assertion on a supported direct argument. It refuses when the assertion could attach differently.

- `inline-local` can put an extracted call and its explicit type argument back into a direct positional argument on its own line.

- `inline-type` resolves explicit type arguments in classes reopened through a module alias.

- `inline-local` refuses a substitution that could attach a detached Steep type argument or move an attached argument away from its call.

- `inline-type` follows the explicit type arguments Steep attaches in checked Ruby files. It verifies their call sites after the edit.
- `inline-type` refuses possible explicit type argument references after a CRLF line ending, where Steep's comment offsets can differ from the original file.

- `inline-type` leaves `# $` comments inside heredoc interpolation alone when Steep cannot attach them to a call.

- `extract-local` carries an attached Steep type argument with the extracted call when its selector remains unambiguous.

- Renaming a type alias retargets its direct handwritten imports while keeping their local names. Import checks follow nested namespaces through module and class aliases.

- `block` refuses when project code can replace the core `Symbol#to_proc` used by the call.

- `rename-type` can rename an alias in handwritten signatures with imports. It rejects direct imports that would change their targets and references that would start resolving to a different alias.

- `block` also checks literal Ruby alias chains when deciding whether the called method can be protected.

- `extract-type` accepts a selected type spanning several lines. It preserves surrounding comments and refuses if the selected type itself contains a comment.

- `block` refuses when a matching Ruby declaration may make the method protected, including protected definitions recorded as public in RBS.

- `extract-type` can write a checked alias in a class with a superclass and in a handwritten signature with imports. It inserts the alias after the complete header and checks where the new reference resolves.

- `block` preserves comments inside the call and keeps explicit Steep type arguments on the correct selector line when expanding a symbol proc.
- `inline-type` can remove a standalone type alias spanning several lines. An embedded comment or anything sharing the declaration's first or last line still blocks deletion.

- `inline-type` resolves Steep type arguments in the call’s namespace when the comment follows a closing `end`. It refuses when calls on the annotation line disagree on the alias.
- `inline-type` can expand aliases in handwritten signatures with wildcard imports and imported namespaces. A direct import of the alias still blocks deletion, even if another import shadows it.

- Class renames update references in Steep explicit type arguments. Class deletion refuses when an explicit argument outside the class still names it.
- `inline-type` expands aliases in Steep's explicit `# $` type arguments and checks that the full list remains readable. `rename-type` flags these references before removing a name.
- `inline-type` follows inline imports in leading rbs-inline method and return annotations. Direct imports of the deleted alias and ambiguous Steep assertions still require manual changes.
- `rename-type-param` refuses a change that would redirect a bound in a generated RBS constructor, including an inherited or aliased initializer.
- `inline-type` expands aliases in type parameter bounds and defaults, including method bounds continued across Ruby comments. Qualify references in comments that depend on an inline import.
- `class` resolves wildcard imports and namespace aliases in Ruby type annotations. References to the renamed class stay correct when rbs-inline regenerates signatures, including when the import or the reference spans several comment lines.
- Class edits use parsed RBS type-name locations in inline method annotations and type assertions, preserving same-named record keys and bound type variables.
- `class` keeps class references distinct from type variables with the new name. It respects the parameters of each overload and the different scopes of instance and singleton methods.
- `class` qualifies an outer RBS alias when the new name would shadow it. A class or module alias already at the destination blocks the rename.
- `class` and `delete-class` scan parsed inline comments for type-name references. Renaming preserves Ruby strings, heredocs and RBS literal types that contain text matching a class name.
- `class` and `delete-class` check the namespace of qualified RBS class and module aliases, constants, type aliases and interfaces. Renaming an owner updates the declaration even if its target stays the same.
- `class` and `delete-class` follow RBS type parameter bounds and defaults even without imports. They also check module self types and their arguments inside the module’s scope.
- `tydy class` preserves RBS type references when a wildcard loses the old name or starts shadowing an existing alias with the new name. It updates direct imports of the renamed class while keeping their local names.
- `extract-constant` uses root-qualified built-in types in both the RBS declaration and the Ruby inline annotation so nested classes cannot shadow a literal's type.
- `delete-class` checks RBS imports before deleting a class. A wildcard can hide a different class with the same name. Even an unused explicit import must be updated before deletion.
- `move-constant` also resolves a trailing Ruby `#:` type annotation before moving it, so rbs-inline can regenerate the same type in its new class. The move preserves the bindings of imported names and reads continuation lines in the same annotation.
- `extract-constant` and `move-constant` insert RBS declarations after the complete header, including multiline type parameters, superclasses and module self types. They refuse to take an annotation from the next member on a shared line.
- `delete-class` removes only the deleted class's RBS metadata, accounts for multibyte text and avoids cutting a shared blank line twice when the class is reopened.
- `move-constant` emits fully qualified RBS type names and preserves string literal types. Unresolved relative type names block the move.
- `inline-constant` removes the RBS comment and annotations belonging to the constant. `move-constant` carries them to the new declaration. Both leave the following member's documentation intact.
- `encapsulate` leaves RBS annotations and comments on their original methods after multibyte text. The new reader goes before trailing comments. A class whose `end` shares a line with a declaration must put it on a separate line first.
- `inline-constant` and `move-constant` keep adjacent RBS declarations after multibyte text. Both refuse to remove a declaration that shares its line with other code.
- `extract-local` can name a plain symbol such as `:type_params` before a safe-navigation call, even when earlier arguments run code. The receiver and those arguments stay in place.
- `extract-local` refuses to introduce a block or lambda assignment that would overwrite a local from an enclosing scope. A name declared only after the block can still be used.
- `extract-local` and `inline-local` can now move the receiver of `cache[key] ||= value` in a method's own statement or a direct assignment to a local.
- `extract-local` keeps expressions inside postfix `if`, `unless`, `while` and `until`. An assignment before the line could run even when the condition skips the body, or run only once for a loop.
- `extract-local` and `inline-local` preserve calls and constant lookups that a nil receiver can skip under `&.`. Moving the receiver itself remains possible.
- Report the location of Steep errors in Ruby type assertions without crashing.
- Align the gem and README introductions with the GitHub description.

- `extract` and `encapsulate` follow direct local copies of immutable method names. Reassigning the original variable after the copy leaves the saved name intact.
- Before adding a private method, `extract` and `encapsulate` follow simple local assignments of symbols and frozen strings used in reflection. A conditional overwrite keeps the previous name in consideration. An unresolved local on an affected receiver has its own blocker.
- `extract` and `encapsulate` check literal names in reflective sends and method lookups. A public-only lookup can still raise the same exception class while reporting a private method in place of a missing one.
- `extract` and `encapsulate` check literal names in `respond_to?` and `private_method_defined?` before adding a private method. Omitting the second argument to `respond_to?`, or passing false or nil, still permits the edit.
- `extract` checks if its new private method could make an implicit call visible to `defined?`. It reports the file and line of the probe, even when it is outside the extraction site.
- `encapsulate` refuses to turn a variable observed by `defined?` into a reader call. It also checks for implicit calls under `defined?` that could start succeeding when the private reader is introduced.
- `extract-constant` and `inline-constant` refuse to exchange a literal and a constant inside `defined?`, including a qualified constant reference.
- `extract-local` refuses to move a nonlocal operand out of `defined?`. The assignment could run a skipped call or change the reported kind of expression.
- `inline` and `inline-local` refuse to replace a local inside `defined?` with a different kind of expression. A direct call moved there could stop executing.
- A `defined?` check of the old or proposed method name now blocks a rename even when the checker reports no call. The same source check protects delete and inline.
- `inline` and `inline-local` keep the key of a shorthand keyword or hash entry. Substituting `label` into `show(name:)` now gives `show(name: label)`.
- `inline` checks that a bare call still parses as a method call in every caller, including the implicit value of a keyword such as `show(name:)`.
- `inline` refuses to substitute a caller's local where a block could capture its name or another operation could change its value before use. A block writing a method parameter also blocks the inline.
- `inline` checks the bytes, encoding and freezing of copied string literals at each call. It keeps leading file directives and uses byte offsets when combining multibyte arguments and method bodies.
- `inline` refuses to duplicate a mutable string argument, including a single parameter read in a block or loop that can repeat.
- `reorder` and `move` now refuse to move a computation past a variable read that it can change, including a write to a local captured by a closure.

- `move-constant` refuses an early read in the destination file and reports when a method must wait for the new binding.
- Argument and receiver edits check the entire constant path. For example, `reorder`, `drop` and `inline` now account for a call such as `left` in `left::NAME`.

- `move-constant` refuses a move that would change a string's bytes, encoding or frozen state at its destination.
- `extract-constant` and `inline-constant` check whether Prism actually freezes a string. Inlining also checks the bytes and encoding at every replacement and keeps leading Ruby file directives in place. Constant edits use byte offsets even in files with multibyte characters.
- `inline-local` and `extract-local` refuse to repeat or reorder a computation such as `provider` in `provider::VALUE`. A single immediate use as a receiver remains eligible.
- `extract-constant` and `move-constant` now distinguish a nested class or module missing from RBS from an outer one with the same name.
- `inline-local` refuses to duplicate a mutable string literal, including a single read in a repeated block. This preserves shared mutations and object identity.
- `split-flag METHOD POSITION TRUE_NAME FALSE_NAME` suggests two public wrappers for boolean literals. Steep checks proposed Ruby, RBS and calls together in memory and reports excluded calls separately.
- A Ruby subclass missing from the relevant RBS hierarchy now blocks a rename when its named parent can receive the method, even outside the Steepfile.
- `rename` also checks direct Ruby definitions of the destination on known receivers, including classes reopened outside the Steepfile.
- `rename` refuses a destination already available on a subclass inheriting the old method, and a definition that reads its own name through `__method__` or `__callee__`.
- `tydy split-local FILE:LINE NAME` gives one assignment to a reused local a fresh name and follows the reads of that value until the next assignment.
- `inline-call METHOD FILE:LINE` changes one call to the method a public wrapper forwards to, preserving the wrapper for other clients.
- `fits` includes earlier local assignments in the protected body of a method with a rescue or ensure clause.
- `rename` refuses a plan with no edits before it can report a successful write. It distinguishes a missing method from one with no editable occurrences in the project.
- `tydy fits FILE:LINE:COLUMN --keyword NAME` lists in-scope values Steep accepts for an existing keyword. It never writes a replacement.
- `tydy rename-ivar CLASS @OLD @NEW` renames an instance variable across class reopenings and its handwritten RBS declaration, keeping public method names.
- `tydy instance METHOD PARAM` uses Steep to turn an application class method into an instance method on its first argument, checking the definition, signature and calls.
- A rename can change the inner call of a chain like `text.text` while leaving the outer call to a different owner alone.
- Method families list the requested owner first, followed by the other owners in name order, so the report is stable across checkers.
- With `--checker steep`, a blocker now suggests declaring an instance variable in RBS when the receiver lost its type at an undeclared read, as it does with Scarp.
- The gem ships an RBS manifest so `rbs -r tydy validate` can resolve the RBS, Logger and Prism types without the checkout.
- The tydy skill now groups commands by task and links to six guides with examples of successful writes, refusals and rollbacks. Copy the whole skill directory when updating.
- The Steep checker now validates RBS files too. A new signature diagnostic restores the files even when every Ruby file still has a typing.
- `pull-up` refuses to expose public methods on sibling Rails controllers. Keep the action where it is and share a private helper.
- `extract` can move an early return out of a method with a nullable return type. A flag distinguishes returning nil from continuing.
- A delete refuses a method that a literal spells, such as a route string (`"desk#greet"`) or a callback symbol. Before, it took the literal as an assumption and removed an action a router still called. A plan also takes a string of the form `controller#action` as naming the action.
- `delete` checks whether RBS still requires an implementation. `encapsulate` verifies the new reader and refuses split bodies checked against a single declaration. Both checks run even when the checker hides missing definitions.
- `tydy require-keyword METHOD PARAM` makes a keyword required and supplies its literal default at calls that omitted it.
- `tydy omit-default METHOD PARAM` removes a keyword argument when it matches the method’s literal default and RBS allows omission.
- `tydy inline-param METHOD PARAM` moves a literal shared by every call into a local variable and removes the required positional parameter.
- `tydy data-keywords FILE:LINE` labels positional arguments in a single Data constructor call when the Ruby and RBS member orders agree.
- `tydy unify-overloads METHOD` combines two private RBS overloads into one signature with a union at the only argument whose type differs.
- `tydy extract-type FILE:LINE:COLUMN NAME` names one type in a handwritten method signature and lists matching types in the same class or module.
- `tydy extract-module CLASS NAME METHODS` moves public methods to a new module that the class includes, in a file beside the class's file, with an RBS whose self type is an interface of what the bodies call on self. It is checked like a pull-up.
- `tydy rename-type-param FILE:LINE:COLUMN NEW` renames a method type parameter in handwritten RBS and refuses to capture another type.
- `tydy rename-type TYPE NEW` renames a local RBS alias and checks that every reference still reaches the same declaration.
- `tydy inline-type TYPE` expands a project-local RBS alias using resolved names and removes the declaration.
- `tydy extract-interface METHOD PARAM _NAME` suggests an RBS interface from public operations on a parameter and lists the calls that would resolve to the interface. It never writes.
- `tydy fill-case FILE:LINE` lists the symbols that no `when` names, using the type Steep sees at the case. It leaves the fallback intact.
- `tydy merge-when FILE:LINE` combines adjacent symbol branches with identical bodies when Steep confirms that they keep the same calls and types.
- `tydy move-constant CONSTANT CLASS` moves a constant that holds a literal into another class, with its RBS and every reference. It is checked like a constant, and names each file that must load the new one.
- `tydy delete-class NAME` removes a class or a module that nothing names, with its RBS, a file left with nothing else, and the requires of that file. It is checked like a delete of a method.
- `tydy delegate METHOD SECOND --as NAME` suggests a public method and its signature for a chain of two calls. It checks the body with Steep and leaves files unchanged.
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
- `tydy preserve-object METHOD` suggests passing an existing object to a private method instead of its individual attributes. Steep checks all known calls in memory.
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
- `tydy drop-assertion FILE:LINE` checks whether Steep can infer the same local types without a trailing assertion, then removes it on `--write`.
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
