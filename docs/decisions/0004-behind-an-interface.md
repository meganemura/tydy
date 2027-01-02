# 0004 A rename may start from an interface's method

## Context

A call typed to an interface blocks a rename of every method with that name, unless the interface lists its classes ([0002](0002-implemented-by.md)).
Generators now write interfaces for parameters whose class no caller shows, so a project gains such calls without anybody choosing them.
In three Rails applications with generated types, about 20 of the applications' own methods were called through an interface, and for 4 of them that was the only reason for the refusal.

An interface says no class, but it does say what the class must have.
A class of the RBS that lacks one of the interface's methods cannot stand behind it, because the type checker refuses it there.
Of about 35 such calls in the three applications, about 26 had one class that fits, and about 6 had two or three.

## Decision

The target of `rename` and `refs` may be an interface's method: `tydy rename '_Paper#total' amount`.
The family is then that of every class the RBS gives all the methods of the interface as public ones, or of the listed classes when the interface has a list.
The call through the interface, the interface member, and each class are renamed together, so each class still fits.
Another interface with the name joins when all the classes that fit it are in the family, and refuses the rename when only some are.

The target may also be the class's method, `tydy rename 'Order#total' amount`, where every class that fits the interface is in the family of that method.
Both names then ask for the same rename, so the plan is the one of the interface's method, with the same checks and the same assumption.
The caller did not name the interface, so this asks for more: no other class or module of the project has a method of the name or writes a `method_missing`.
Untyped code could pass such an object, and a body that does not reach each method of the interface would run with it.
Nor does a symbol or a string of the project spell the name, but in the class's own `attr_reader` and the like or in the title of a test, since a struct, the key of some data, or a column of a query gives an object a method with no definition to see.
A class method of the name refuses too, since untyped code may pass the class itself.
A send whose text shows neither the method nor what it hands on, as `target.public_send(direction, size)`, is an assumption of its own line: it is taken to give no class a method of the name.
Where another class fits too, the rename of the class's method refuses and names the interface's method to rename.
It would change more classes than the one the caller named, so the caller asks for that by naming the interface.
A change that builds on a rename, such as `private` or `move`, still refuses a call through an interface with no list.

The RBS does not know every object.
Untyped code may pass one of a class it does not declare, and the type checker says nothing.
So the result carries an assumption that names the classes, `--strict` refuses it, and a write is `checked` and not `proven`.
Where the project's own Ruby shows such a class, the rename refuses:

- A def, an attribute, an alias, or a `Struct`, `Data`, or `OpenStruct` member of the name in a class that the RBS does not give the method.
- A class that has the name in the RBS and another method of the interface only in the Ruby.

It also refuses an interface whose methods every object has, such as `to_s`, a class or a module that fits by its own methods, a library's class that fits, and an interface that rbs-inline reads from a comment.

## Alternatives refused

- Treat every interface this way in a rename of a class's method, also one that other classes fit. It would rename classes nobody asked about on an assumption that is easy to miss.
- Follow the types of the arguments that callers pass. In the three applications it settled 1 of about 20 methods, since a generator writes an interface where the callers are untyped.

## Consequences

An object of a class outside the RBS, such as a gem's, keeps the old name and raises NoMethodError at the renamed call. The assumption says so.
