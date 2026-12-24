# Organize constants, classes and files

First distinguish a value such as `Rate::STANDARD` from a class or module such as `Ledger`. For a lowercase RBS type alias, use the [type guide](types.md). Plan without `--write`. These examples show selected JSON Lines from separate shop copies with Steep.

## class

Use the fully qualified old name and the new short name. Inspect the resolved references in Ruby, RBS and type comments. A class whose name determines a file path can make a rename without file moves invalid.

```sh
tydy class Ledger Journal
```

```jsonl
{"blocker":{"path":"lib/ledger.rb","line":1,"reason":"lib/ledger.rb is named after Ledger, and an autoloader finds the class by it","fix":"pass --move-file to move it"}}
{"result":{"class":"::Ledger","edits":6,"moves":0,"blockers":1,"verdict":"refused"}}
```

If the files should follow the new name, plan again with `--move-file` before writing. Inspect `move` records for both the class and its nested names. Check `require` paths and any framework conventions.

```sh
tydy class Ledger Journal --move-file --write
```

```jsonl
{"move":{"from":"lib/ledger.rb","to":"lib/journal.rb"}}
{"move":{"from":"sig/ledger.rbs","to":"sig/journal.rbs"}}
{"move":{"from":"lib/ledger/entry.rb","to":"lib/journal/entry.rb"}}
{"move":{"from":"sig/ledger/entry.rbs","to":"sig/journal/entry.rbs"}}
{"result":{"class":"::Ledger","edits":8,"moves":4,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Ledger Journal --move-file"}}
```

Test loading from a fresh process. A process that already loaded the old files can hide a broken path.

To put a class into a namespace below its own, give the whole new name. `class Ledger` becomes `class Books::Ledger` where it stands, so its body reads the same constants as before. Move the files named after it first, those of its nested classes too.

```sh
tydy move-file lib/ledger.rb lib/books --write
tydy move-file lib/ledger/entry.rb lib/books/ledger --write
tydy class Ledger Books::Ledger --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":251,"kind":"reference","text":"Books::Ledger"}}
{"edit":{"path":"sig/ledger.rbs","line":1,"kind":"signature","text":"module Books\nend\n\n"}}
{"edit":{"path":"lib/books/ledger.rb","line":5,"kind":"namespace","text":"module Books; end\n\n"}}
{"result":{"class":"::Ledger","edits":9,"moves":0,"blockers":0,"verdict":"written","proof":"checked","command":"tydy class Ledger Books::Ledger"}}
```

The namespace must be a module. To give the class another name as well, rename it in a run of its own.

## delete-class

Check for references outside the class or module, including type comments, string lookups, nested classes and autoload entry points. Select this only when the entire definition can go. A file shared with unrelated code must keep that code. Inspect `remove` records and edits to files requiring the deleted files.

```sh
tydy delete-class Sticker --write
```

```jsonl
{"remove":{"path":"lib/sticker.rb"}}
{"remove":{"path":"sig/sticker.rbs"}}
{"result":{"class":"::Sticker","edits":1,"removes":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy delete-class Sticker"}}
```

## constant

Rename a value in place when the value and its owner are right but the name is unclear. Here `Rate::STANDARD` becomes `Rate::FULL`. Other namespaces can use the same short name.

```sh
tydy constant Rate::STANDARD FULL --write
```

```jsonl
{"result":{"constant":"::Rate::STANDARD","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy constant Rate::STANDARD FULL"}}
```

## extract-constant

Select an unambiguous literal in a class. Pass the exact Ruby spelling, including any quotes around a string. Use a fresh constant name. Symbols naming methods, accessors or Data members have a separate meaning.

```sh
tydy extract-constant lib/shop.rb:307 1 EXTRA --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":306,"kind":"def","text":"  EXTRA = 1\n\n"}}
{"edit":{"path":"sig/shop.rbs","line":150,"kind":"signature","text":"  EXTRA: Integer\n"}}
{"edit":{"path":"lib/shop.rb","line":307,"kind":"reference","text":"EXTRA"}}
{"result":{"constant":"::Scale::EXTRA","at":"lib/shop.rb:307","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-constant lib/shop.rb:307 1 EXTRA"}}
```

Here a `1` in `weights.sum + 1` becomes `Scale::EXTRA`, referenced as `EXTRA` inside the class. For a computed expression evaluated on each call, use [extract-local](expressions.md).

## inline-constant

Choose this when readers are better served by the literal itself. The assignment and RBS declaration disappear. A string needs frozen string literals in every relevant file to preserve identity. Keep the constant when consumers depend on the name.

```sh
tydy inline-constant Rate::STANDARD --write
```

```jsonl
{"result":{"constant":"::Rate::STANDARD","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-constant Rate::STANDARD"}}
```

## move-constant

Use this when a different class should own an existing literal. Supply the destination class, leaving the short name intact. Verify the destination does not already define it.

```sh
tydy move-constant Envelope::STAMP Parcel --write
```

```jsonl
{"result":{"constant":"::Envelope::STAMP","to":"::Parcel::STAMP","edits":5,"blockers":0,"verdict":"written","proof":"checked","command":"tydy move-constant Envelope::STAMP Parcel"}}
```

Check loading order. A reference in a different file can now need the destination file loaded first. Follow any load-order assumptions and run the affected entry points in fresh processes.
