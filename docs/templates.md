# Compiled templates

The type checker does not read templates, so tydy cannot know from the calls JSON what a call in `show.html.erb` reaches.
A caller that can compile the templates, such as a tool that boots the app, hands tydy the compiled Ruby and the checker's calls over it.
`tydy rename` and `tydy refs` read them with `--templates DIR`.

## Without the folder

tydy reads each template for its Ruby: inside ERB tags, after Slim's and Haml's `-` and `=`, after a tag's `=`, and inside `#{}`.
A spelling of the name in the text, in a CSS class or id, in a comment, or as a local of the template's Ruby (a block's parameter) is no place.
A spelling inside a string, symbol, or regexp of the template's Ruby is a literal, as in a Ruby file: it is an assumption when the literal's whole value is the name (or names it as a route's action), and it blocks under `--strict`.
A name that is no word, such as `/` or `[]`, is spelled only where the template's Ruby calls it (`a / b`, `x[1]`); text, a path, and an empty array are no places. Where a span of Ruby does not parse alone (a Slim or Haml line that opens a block), each of its characters that can start the name blocks.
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

## Routes

A router calls an action by its name, and when an action renders nothing itself, Rails renders the template that has the action's name.
Neither is a call in the project's Ruby.
Without the folder, tydy refuses a rename of a public method of a controller when a `resources` or `resource` line of `config/routes*.rb` names the controller and the method is one of the seven actions it reaches by convention (`index`, `show`, `new`, `create`, `edit`, `update`, `destroy`), and when a template in the controller's view folder has the method's name.
A literal that spells the name in a routes file blocks as a literal in any file the checker did not read.

The folder can also hold the routes, compiled from the booted router, in the same `templates.json` and the same `calls.json`:

```json
{"version": 1,
 "templates": [{"path": "app/views/posts/index.html.erb", "handler": "erb", "compiled": "...",
                "default_render": ["::PostsController#index"]}],
 "routes": [{"path": "config/routes.rb", "compiled": "config/routes.rb.rb"},
            {"path": "config/routes/admin.rb", "reason": "..."}],
 "unsettled_routes": [{"path": "config/routes.rb", "line": 12, "reason": "the action is a :action segment",
                       "controllers": ["::PostsController"]}]}
```

| Field | What tydy reads it for |
| --- | --- |
| `routes[].compiled` | Line N calls, on an instance of its controller, each action that a route defined on line N of the routes file reaches, such as `::PostsController.new.show;`. A line with a route holds nothing else. |
| `routes[].reason` | In place of `compiled`, for a routes file the caller could not compile: a rename of any public method of a controller refuses with it. |
| `unsettled_routes` | A route that is no call: one with no source location, or whose controller or action is not a literal. A rename of a public method of each named controller, or of any controller for `"*"`, refuses with the reason. |
| `default_render` | On a template entry: the actions whose implicit render picks this file. A rename of one of them refuses, because the file's name follows the action's. |

A line of a routes file whose calls reach the method is a place only when it spells the name once for each of those calls, and every call on it reaches the method.
`action: :retry` and `to: "posts#retry"` are renamed in place.
A verb's path that also names the action, as in `post :retry`, keeps the path and names the action: `post :retry, action: :redo`, so the URL and the route helper stay as they were.
A name that `resources` fixes (`only: %i[show]`) refuses, and so does a line that reaches the method without spelling it, such as `resources :posts`.
A routes file with no entry refuses.
A write that changes a routes file needs `--compile`, as a template does, and the calls of the compiled routes are compared before and after.
