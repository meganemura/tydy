# 0007 A call with no type is the method's where nothing else has the name

## Context

A call on a receiver with no type blocks a rename of every method with that name, since the call may reach the method and may reach another one.
Where no other method has the name, the second half is gone: the call reaches the method, or an object that has no such method, and then it raises NoMethodError before the rename and after it.
Calder and Grunwald found calls of this kind common in C++ in 1994, under the name "unique name", and Ruby programs name many methods with several words, such as `ready_for_pickup?`.

A type checker cannot use this. That a value is an `Order` says more than that a call on it can only reach `Order`, so no type follows.
A rename needs only the second.

## Decision

`tydy rename` and `tydy refs` take an untyped call for the method's where all of these hold. `SoleName` asks them, and `Spellings` and `Libraries` read the texts.

- No other class, module, or interface of the RBS has the name, outside the method's family, and no untyped call writes it as `name=`.
- No text of the project spells the name in another role: as a symbol, a string, a key, a def, or a word in a template, a YAML file, JavaScript, or data. A comment, a local variable, a parameter, and the title of a test are no such role.
- No text builds a name that may be this one. `"#{state}_label"` stands for every name that ends in `_label`, and so does `prefix:` in a macro.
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
- a name put together from parts that stand in different files with no interpolation, `send`, or macro near them
- code outside the project that calls the method by its name, such as another application. No check of tydy sees this one, for a typed call or an untyped one.

## Alternatives refused

- Ask the running application which classes answer the name. It shows one process on one day, and tydy starts no application. As a measurement it agreed with the texts.
- Take the call where the name is alone in the RBS only. `OpenStruct.new(ready_for_pickup?: 7)` answers the name with no declaration anywhere.
- Call the rename proven. The three cases above stay open.

## Consequences

A short or common name, such as `total`, still blocks, since some gem or Ruby itself has it.
A search of every gem in the lock takes some seconds for the first name, and is kept for the next ones.
