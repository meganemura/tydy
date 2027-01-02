# 0002 An interface may list the classes behind it

## Context

An interface is structural: any object with its methods may stand behind it, including one of a class the project does not declare.
So a call typed to an interface member blocks a rename of every method with that name.
Some interfaces are generated with a closed set of classes behind them.
An example is the self type of a module that a generator writes from the classes that include the module.
The generator knows the set, and the interface alone cannot say it.

## Decision

The generator writes the set as an annotation on the interface: `%a{implemented_by: ::Page, ::Section}`.
tydy reads a call through such an interface as a call on the listed classes and the classes below them, as it reads a call on a union of them.
When all of them answer the name with the family, the call is rewritten and the interface member is renamed with the family, so the classes still satisfy the interface.
When none of them does, the call stays.
When some do and some do not, the rename is refused.

tydy trusts the list as it trusts any other RBS: the type checker does not check it, and tydy does not prove that no other object reaches the call.
Where the classes are exactly the ones that include a module whose self type is the interface, the generator writes `%a{implemented_by_includers}` and tydy reads the list from the RBS. Such a class may lack a method of the interface, as a test does that includes one helper of a page without the others: its object raises at the call before the rename and after it. tydy refuses one that could answer the old name or the new one all the same, and asks what it asks of the classes of the family: whether one object gets either name, and whether a class below is missing from the RBS. As on nil, it refuses where code may read the name in the exception. Rails gives each helper module to the view of every controller, so a list on each helper would repeat hundreds of names.

tydy refuses a list that it can show is wrong: a name that is not a class, a class that no RBS declares, a class that lacks a method of the interface, or a class that includes a module whose self type is the interface and is not listed or below a listed class.
An interface with no list is refused as before, unless the rename starts from the interface's own method ([0004](0004-behind-an-interface.md)).

## Consequences

A generator that writes a wrong list makes tydy write a wrong rename. The sameness check after the write still runs, but it sees only the calls the checker types.
A hand-written interface keeps the refusal unless its author lists the classes.
