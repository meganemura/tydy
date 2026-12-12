# The calls JSON

typeshift takes one input from a type checker: what each call of each Ruby file reaches.
`scarp check --format=json --calls` prints it, and `--checker steep` builds the same fields with Steep in the typeshift process.
Another checker that prints these fields can stand in for both.

```json
{"version": 1,
 "files": [{"path": "lib/shop.rb", "kind": "ruby", "status": "typed",
            "calls": [{"method_name": "total", "node": "send", "start": {"line": 33, "column": 22},
                       "kind": "typed", "receiver_type": "::Item", "return_type": "::Integer",
                       "method_decls": ["::Item#total"]}],
            "diagnostics": [{"code": "Ruby::NoMethod", "start": {"line": 3, "column": 4}, "message": "..."}]}],
 "targets": [{"signature_files": ["sig/shop.rbs"], "libraries": [{"name": "core", "path": "..."}]}]}
```

| Field | What typeshift reads it for |
| --- | --- |
| `files[].status` | `typed` means the checker read the file. A name in any other Ruby file blocks a rename. |
| `calls[].method_name`, `start` | Where the call is. The column counts characters. |
| `calls[].kind` | `typed` calls are sorted by `method_decls`. Any other kind on a call with the name blocks. |
| `calls[].method_decls` | The declarations the call reached, as RBS names them (`::Item#total`, `::Room.find`). |
| `calls[].receiver_chain` | For an `untyped` receiver: the links of the receiver, the last with `context` (`class_name`, `method_name`). It becomes the fix a blocker suggests. |
| `calls[].receiver_type`, `return_type`, `diagnostics` | Compared before and after a write. |
| `targets[].signature_files`, `libraries` | The RBS the hierarchy is built from. |
