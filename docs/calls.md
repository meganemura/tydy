# The calls JSON

tydy takes one input from a type checker: what each call of each Ruby file reaches.
`scarp check --format=json --calls --exact-joins` prints it (scarp 0.4.0 or later), and `--checker steep` builds the same fields with Steep in the tydy process.
Another checker that prints these fields can stand in for both.

Where a value comes from several places, as in `(flag ? card : given).fee`, Steep's own join leaves an `untyped` one out and types the call from the rest.
`--exact-joins` keeps the call `untyped`, and `--checker steep` joins the same way, so a rename refuses it.
A command given to `--checker` must name `--exact-joins` in what `check --help` prints; tydy stops otherwise. A file given to `--calls` must come from a run with the flag, which tydy cannot tell from the file.

```json
{"version": 1,
 "files": [{"path": "lib/shop.rb", "kind": "ruby", "status": "typed",
            "calls": [{"method_name": "total", "node": "send", "start": {"line": 33, "column": 22},
                       "kind": "typed", "receiver_type": "::Item", "return_type": "::Integer",
                       "method_decls": ["::Item#total"]}],
            "diagnostics": [{"code": "Ruby::NoMethod", "start": {"line": 3, "column": 4}, "message": "..."}]},
           {"path": "sig/shop.rbs", "kind": "signature", "diagnostics": []}],
 "targets": [{"signature_files": ["sig/shop.rbs"], "libraries": [{"name": "core", "path": "..."}]}]}
```

| Field | What tydy reads it for |
| --- | --- |
| `files[].kind` | A `ruby` file supplies calls and diagnostics. A `signature` file supplies RBS diagnostics, even when the checker can still type the Ruby files. |
| `files[].status` | `typed` means the checker read the file. A name in any other Ruby file blocks a rename. |
| `calls[].method_name`, `start`, `end` | Where the call is. Columns count characters. The exclusive end distinguishes calls with the same name and start, such as the two calls in `text.text`. Without it, tydy refuses an ambiguous edit. |
| `calls[].kind` | `typed` calls are sorted by `method_decls`. Any other kind on a call with the name blocks. |
| `calls[].method_decls` | The declarations the call reached, as RBS names them (`::Item#total`, `::Room.find`). |
| `calls[].arguments`, `keywords`, `keyword_splats` | An argument, a type argument such as the element of `Array[untyped]`, or a value in the `entries` of a record can be untyped and select the wrong overload. When present, these fields let a rename detect that uncertainty in a receiver chain. In Ruby source it also follows parentheses and assignments to the same local binding. |
| `calls[].receiver_chain` | For an `untyped` receiver: the links of the receiver, the last with `context` (`class_name`, `method_name`). On an instance variable, `in_type_env: false` tells the blocker to suggest declaring the variable. |
| `calls[].receiver_type`, `return_type`, `diagnostics` | Compared before and after a write. |
| `targets[].signature_files`, `libraries` | The RBS the hierarchy is built from. |
