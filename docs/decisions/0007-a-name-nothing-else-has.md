# 0007 A call with no type is the method's where nothing else has the name

## Context

A call on a receiver with no type blocks a rename of every method with that name, since the call may reach the method and may reach another one.
Where no other method has the name, the second half is gone: the call reaches the method, or an object that has no such method, and then it raises NoMethodError before the rename and after it.
Calder and Grunwald found calls of this kind common in C++ in 1994, under the name "unique name", and Ruby programs name many methods with several words, such as `ready_for_pickup?`.

A type checker cannot use this. That a value is an `Order` says more than that a call on it can only reach `Order`, so no type follows.
A rename needs only the second.

## Decision

`tydy rename` and `tydy refs` take an untyped call for the method's where all of these hold. `SoleName` asks them, `Definers` reads the places that give methods names, and `Spellings` and `Libraries` read the texts.

- No other class, module, or interface of the RBS has the name, outside the method's family, and no untyped call writes it as `name=`.
- No text of the project spells the name in another role: as a symbol, a string, a key, a def, or a word in a template, a YAML file, JavaScript, a text file, or data. A comment, a local variable, a parameter, a message, and the title of a test are no such role. `{ total: }` spells a key, and a parameter is a role where the project calls `parameters`.
- No text spells the name in other letters (`weight-label`, `weightLabel`, `WEIGHT_LABEL`, "Weight label").
- Every place where the project's Ruby gives a method a name shows its names, and none is this one: `define_method` and its like, `attr_*`, `Struct.new`, `Data.define`, code in a string, `load` of a file, a macro of a library in a class body, and a call on the class of any library method whose own body defines methods. A block that a class body gives to `test`, `setup`, or the like of a test library runs on a test, so the calls in it are no calls on the class. A place shows a name by a literal, by a list written out that a block walks, by a parameter of a method whose every call shows it, or by a pattern whose letters rule the asked name out: `"#{state}_label"` may give any name that ends in `_label`. One place that shows nothing, such as `define_method(row["name"])`, closes the rule for the whole project, and the blocker names it.
- No other text puts letters of the name around a hole, since a library may be handed it: an interpolation, `format("%s_label", state)`, `[state, "label"].join("_")`, `prefix:` in a macro. Nor does a text spell the word from which Active Record makes such a name, as `weight` for `weight_was`.
- No text picks methods by a pattern that the name matches, as `methods.grep(/_label\z/)` does.
- Nothing in the project answers every name: `method_missing`, an OpenStruct with members that the text does not show, Hashie, `JSON.parse` with an `object_class`.
- No file of a gem in the lock, of Ruby's own library, or of the ruby binary has the name. The running bundle must be the project's whole bundle.
- The call has a receiver written out, its arguments fit the method, and the receiver is not a call such as `config` or `variant`, whose object often answers every name.
- The new name passes the same questions, so the renamed call cannot reach something that the old one did not.

Each call taken this way is an assumption of its own, `--strict` refuses it, and a write is `checked` and not `proven`.
Where a text of the project keeps the name from being the method's alone, the blocker's fix names the place.

## What it takes for granted

The rule reads texts, so an object whose method names come from elsewhere is not seen:

- data that gives an object the name while the program runs, such as a column of a query built by hand, or an attribute from an API that a gem turns into a method
- a macro of a library that runs through a second file of the library before it defines a method, called in a method of a class with a name from a call
- a program that reads its own source, such as names taken from its comments
- code outside the project that calls the method by its name, such as another application. No check of tydy sees this one, for a typed call or an untyped one.

A call that reaches the renamed method itself by a name put together at run time, as `order.public_send(params[:column])`, breaks after a typed rename and after this one. This rule adds nothing to it and takes nothing away.

## Alternatives refused

- Search the texts for each way to spell or build the name. The first form did, and each of two rounds of review found about 30 small programs that built it another way: `one + "_" + "label"`, `sub`, a template of code, a table in UTF-16. All of them end at a call that gives a method the name, and an application has few of those.
- Ask the running application which classes answer the name. It shows one process on one day, and tydy starts no application. As a measurement it agreed with the texts.
- Take the call where the name is alone in the RBS only. `OpenStruct.new(ready_for_pickup?: 7)` answers the name with no declaration anywhere.
- Call the rename proven. The three cases above stay open.

## Consequences

A short or common name, such as `total`, still blocks, since some gem or Ruby itself has it.
A search of every gem in the lock takes some seconds for the first name, and is kept for the next ones.
