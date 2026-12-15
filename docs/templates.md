# Compiled templates

The type checker does not read templates, so tydy cannot know from the calls JSON what a call in `show.html.erb` reaches.
A caller that can compile the templates, such as a tool that boots the app, hands tydy the compiled Ruby and the checker's calls over it.
`tydy rename` and `tydy refs` read them with `--templates DIR`.

## Without the folder

tydy reads each template for its Ruby: inside ERB tags, after Slim's and Haml's `-` and `=`, after a tag's `=`, and inside `#{}`.
A spelling of the name in the text, in a CSS class or id, in a comment, or as a local of the template's Ruby (a block's parameter) is no place.
Any other spelling, or one where tydy cannot tell code from text (an attribute list), blocks the rename.
A template of another handler blocks on every spelling.

## The folder

```
DIR/templates.json
DIR/calls.json
DIR/<one Ruby file a template>
```

`templates.json` lists the templates:

```json
{"version": 1,
 "templates": [{"path": "app/views/posts/show.html.erb", "handler": "erb", "compiled": "app/views/posts/show.html.erb.rb"},
               {"path": "app/views/posts/_card.html.slim", "handler": "slim", "reason": "..."}],
 "forwards": {"::Views::Posts#current_user": ["::PostsController#current_user"]}}
```

| Field | What tydy reads it for |
| --- | --- |
| `path` | The template, relative to the project root. |
| `handler` | The template's handler (`erb`, `slim`, `haml`). For messages only. |
| `compiled` | The compiled Ruby, relative to DIR. Line N of it is line N of the template: the compiler puts what it adds on lines that are there, such as a class and a method opened on line 1, or after the template's last line. Columns need not match. |
| `reason` | In place of `compiled`, for a template the caller could not compile: why. A spelling in its Ruby blocks with that reason. |
| `forwards` | A declaration of the compiled code that stands for methods of the project, such as the view's copy of a controller's `helper_method`: a call that reaches it reaches each method in the list. A declaration of the compiled code that is no key reaches no method of the project. |

`calls.json` is the [calls JSON](calls.md) of a checker run over the compiled files, with `files[].path` the `compiled` path.

## What a template line becomes

A line of a template is a place only when its Ruby spells the name once for each call of that name on the same line of the compiled file, and once for each local or parameter of that name there.
Then the calls go through the same rule as the project's calls: all of them reach the method's family, and tydy renames each spelling that is no local; or none does, and the line is left; or one is untyped or goes through an interface, and the line blocks.
A line whose calls reach the method and another one blocks, because the compiled columns do not say which spelling is which.
A template that names the method in its Ruby and has no entry in `templates.json` blocks.

## After a write

`--write` checks the written templates as it checks the Ruby.
`--compile CMD` is the command that writes DIR again; tydy runs it in the project after the write and compares the calls in the compiled files before and after, by file and line.
A rename that would write a template without `--compile` is refused.
When the command fails, or a call changed, the files are put back.

```sh
tydy rename 'Shelf#total' amount --templates tmp/compiled --write --compile 'bin/compile-templates tmp/compiled'
```
