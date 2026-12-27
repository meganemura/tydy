# 0003 A method may say that it forwards to another

## Context

Some methods have no body of their own and only call another method of the same name with their arguments.
An example is an Active Record relation, which answers a model's class methods by calling them on the model: `Order.where(...).recent` runs `Order.recent`.
The type checker sees two declarations, `::Order.recent` and `::Order::ActiveRecord_Relation#recent`, and nothing in RBS says that the second runs the first.
So a call on a relation, or on a union of the relation and the model, blocked a rename of the model's method.
A generator that reads the booted framework can prove the forwarding, and the RBS alone cannot say it.

## Decision

The generator writes the source on the forwarder's method member: `%a{forwards_to: ::Order.recent}`.
tydy reads only marks in the project's own signature files.
When the source is in the family of a rename, the forwarder joins it: a call that reaches the forwarder is rewritten, and the forwarder's declaration is renamed with the source.
The source name in the mark changes with the declaration, so the next rename can follow the same link.
A rename that targets the forwarder itself is refused and names the source to rename instead.

tydy trusts the mark as it trusts any other RBS, and refuses one that it can show is wrong or that something else could answer for: a second mark on one member, a source that is not `::Owner.name` or `::Owner#name`, a source with another name, a source that no RBS declares, a source that is itself marked (tydy follows one step only), a module function, a forwarder that overrides or is overridden by another declaration, and a forwarder whose class the project's Ruby writes the method in.
A forwarder whose class or a class below it already answers the new name is refused as any other collision is.

The mark is one direction: a forwarder names its source, so a source can have any number of forwarders, such as a relation and an association.
The word is meant for any generated forwarder, not only a relation: a mailer's class method that calls its instance action uses the same mark, with the rules for its templates on top.

## Consequences

A generator that writes a wrong mark makes tydy write a wrong rename. The sameness check after the write still runs, but it sees only the calls the checker types.
A hand-written forwarder keeps the refusal unless its author marks it.
