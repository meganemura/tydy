# 0005 A generator may say that an untyped call reaches no object of a class

## Context

A call on a receiver with no type blocks a rename of every method with that name.
For most classes that is right: the receiver often is an object of the class.
For a Rails controller it seldom is.
Rails makes a controller for each request and hands it to nobody, so an app that passes no controller on has none in `@hat.update`, whatever `@hat` is.
In three Rails applications, 24 controller methods were blocked only by calls with no type, and a reading of all the texts of the application showed for about 19 of them that no such call stands on a controller.

The type checker cannot say that, and a type would be a guess.
A generator that boots the application and reads all of its texts can.

## Decision

The folder of `--templates` may list calls that reach no object of some classes, each with what the generator takes for granted ([the format](../templates.md#calls-apart-from-a-class)).
A rename of an instance method leaves a listed call where every class of the method's family is among those classes.

The list is not a proof, since the generator does not read the code of the libraries.
So each call left this way is an assumption of its own, `--strict` refuses it, and a write is `checked` and not `proven`.
The list holds the digest of every text it was made from.
Where one changed, or the project holds a Ruby file that the list was not made from, the calls block as before.

The same list may name the classes that a call with no type stands within (`within`).
Rails gives the reader of a polymorphic association no type, and a generator that reads each write of it knows the classes.
There the rename follows the call, as it follows a call on a union.
It asks of a class without the method what it asks behind an interface ([0002](0002-implemented-by.md)), and of nil what it asks of a receiver that may be nil.

## Alternatives refused

- Read the project's texts for this in tydy. What Rails hands on, and which modules a booted class holds, is what the generator knows.
- Leave the calls without a word. A reader of the result could not tell what it stands on.
- Do the same for every class. For about 240 of 269 other methods in the three applications, a blocking call does reach the class, so only a type helps.

## Consequences

A library that keeps a controller and hands it to the application under another name would call the old name and raise NoMethodError. The assumption says so.
