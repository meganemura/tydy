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
A compiler may add a binding such as `item = local_assigns[:item]` on the first line.
For a single ERB tag or a Jbuilder first line, tydy can leave `display(item)` or `cache item do` alone when the exact expression appears once in the compiled line, the argument is a local read at the matching byte offset, and the only other local of that name there is the binding.
The target must be an instance method on classes outside the declared view ancestry. The view must not declare or inherit the name in either the project or the compiled signatures. Without separate compiled signatures the project must place the view under `ActionView::Base`. A module method can still run when a render omits the local.
There must be no call of the name on that line. Reflective calls such as `send`, method enumeration and block arguments in the compiled template prevent this exception.
The compiler must supply code that represents the template wherever it is rendered. If a name is a local in one rendering and a method in another, report the template as uncompiled with a reason.
Outside this exception, if the compiler counts more locals than the template spells, the line blocks even when the compiler sees no call. A render that omits a local can call a helper instead.
Then the calls go through the same rule as the project's calls: all of them reach the method's family, and tydy renames each spelling that is no local; or none does, and the line is left; or one is untyped or goes through an interface, and the line blocks.
A line with calls to different methods normally blocks because the compiler can move the calls.
For a Jbuilder field with one argument, such as `json.total shelf.total`, tydy can rename the inner call alone.
Both calls must have explicit receivers, the field must have a known declaration, and the value one too or a place in `apart.within`, and the ASCII line must be identical in the source and compiled text.
The two Ruby trees must put each call at the positions the checker reports and place the argument's method name at the source bytes to edit.
Independent calls, shifted columns and an unresolved receiver still block.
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

A route may name an action that its controller does not have, as `resources :users` names seven.
The checker finds no method for that call, and a rename of another controller's action leaves it, where the RBS declares the controller as a class with no `method_missing` or `action_missing`, and declares each owner of the renamed method as a class.
A line of a routes file whose calls reach the method is a place only when it spells the name once for each of those calls, and every call on it reaches the method.
`action: :retry` and `to: "posts#retry"` are renamed in place.
A verb's path that also names the action, as in `post :retry`, keeps the path and names the action: `post :retry, action: :redo`, so the URL and the route helper stay as they were.
The value of `as:` names the route helper, so it does not count as a spelling of the action, and it stays.
A name that `resources` fixes (`only: %i[show]`) refuses, and so does a line that reaches the method without spelling it, such as `resources :posts`.
A routes file with no entry refuses.
A write that changes a routes file needs `--compile`, as a template does, and the calls of the compiled routes are compared before and after.

## Noted texts

A generator of a project's RBS can hand its own checker more than the files hold: comments at the ends of lines, such as `# @type self: ::Host` on a module's `def`, which say what `self` is there.
tydy runs the checker on the plain files, so a call that only the note resolves is a call tydy cannot follow, and the rename blocks.
The same folder can hold those noted texts and the checker's calls over them:

```json
{"version": 1,
 "templates": [],
 "noted": [{"path": "lib/labelled.rb", "text": "noted/lib/labelled.rb",
            "original": "<SHA-256 of the file's bytes>", "digest": "<SHA-256 of the noted text>"}]}
```

| Field | What tydy reads it for |
| --- | --- |
| `path` | The project file, relative to the project root. |
| `text` | The noted Ruby, relative to DIR. It keeps every line and column of the file and only adds comments. |
| `original` | The file's digest when the generator read it. tydy uses the noted text only while the file on disk has this digest. |
| `digest` | The digest of the noted text as written. tydy does not read it. |

`calls.json` holds the calls of each noted text, with `files[].path` the `text` path.
tydy takes them in place of the file's own calls, at the file's path, so a call there is renamed, reached, or blocked by the same rule as any other, and the edits go to the file.
A file with no entry is read as before.
A folder whose `templates` and `routes` are both empty holds noted texts alone: tydy reads the templates and the routes file as it does without `--templates`, since the generator compiled none of them.

A noted text that cannot stand for its file is refused, never read as the plain file: when the file changed after the generator read it, when the file is gone, or when `calls.json` holds no calls for the text.
The refusal is on line 1 of each such file that spells the method's name.

A write over noted calls needs `--compile`, the command that writes DIR again.
After the write, tydy runs it and compares the checker's calls with the noted texts written again in their files' places, before and after.
A noted text that cannot stand for its file after the write is a difference, and the files are put back.

```sh
tydy rename 'Host#label' title --templates tmp/checked --write --compile 'sigfactory checked tmp/checked'
```

## Calls apart from a class

A call on a receiver with no type blocks a rename of any method with its name.
A generator that reads every text of the project may know more, such as that no controller is ever handed on, so that `@hat.update` reaches no controller.
The same folder can list such calls ([why](decisions/0005-calls-apart-from-a-class.md)):

```json
{"version": 1,
 "templates": [],
 "apart": {"read": {"app/models/topic.rb": "<SHA-256 of the file's bytes>"},
           "rows": [{"owners": ["::FiltersController"],
                     "assumes": "no gem hands the app one of its controllers",
                     "calls": {"update": {"app/models/topic.rb": [[155, 16]]}}}]}}
```

| Field | What tydy reads it for |
| --- | --- |
| `read` | Every text of the project that the list was made from, with its digest. Where one changed, or the project holds a Ruby file that is not there, no call of the list is left. |
| `rows[].owners` | The classes and modules whose instance methods the calls do not reach, and `singleton(::Order)` for the methods of the class itself. The whole family of the renamed method has to be among them. |
| `rows[].assumes` | What the generator takes for granted, as the middle of a sentence. |
| `rows[].calls` | By method name and path, the line and the column where each call starts, as in `calls.json`. Every call of that name that starts there is meant. A template's or a routes file's path is its `compiled` path. |

Each call left this way is an assumption, which `--strict` refuses, and a write is `checked` in place of `proven`.

### Calls within some classes

A generator may also know every class whose object a call can stand on, though the receiver has no type.
A polymorphic `belongs_to` is such a place: `leaf.content.title` runs on a `Page`, a `Section`, or a `Picture`, and on nothing else but nil.
`within`, beside `rows`, lists such calls:

```json
{"apart": {"read": {"app/views/leaves/show.html.erb.rb": "<SHA-256>"},
           "rows": [],
           "within": [{"classes": ["::Page", "::Section", "::Picture"],
                       "assumes": "no library puts an object of another class in Leaf#content",
                       "calls": {"title": {"app/views/leaves/show.html.erb.rb": [[3, 12]]}}}]}}
```

| Field | What tydy reads it for |
| --- | --- |
| `within[].classes` | The classes. An object of a class below one counts too, and so does nil. |
| `within[].assumes`, `within[].calls` | As in `rows`. |

tydy renames such a call where every class that has the method reaches the method renamed, leaves it where none does, and refuses where they differ.
An object of a class that lacks the method raises at the call, and so does nil.
So tydy also refuses where such an object, or nil, may answer the old name or the new one, or where code may read the name in the exception.
It does not read the row where two calls of the name start at one place, as in `content.title.title`.
Each call that stands on a row is an assumption, renamed or left.

The place may also be the symbol in a line of Active Support's `delegate`, as `:title` in `delegate :title, to: :content` of `class Leaf`.
It says which objects the line calls the name on, for a target whose type the RBS does not give.

An older tydy does not read `within`, and refuses these calls.

## Calls past a nil

The checker refuses a call on a value that may be nil, as `refresh` in `Desk.open.refresh.label` where `open` gives `Desk?`, and gives no type to the calls behind it.
Where nothing gives nil a method `refresh`, the line raises on nil, so `label` only ever runs on what `Desk#refresh` gives.
A generator that knows which names raise on nil can hand the checker that, and put what it then says of a call beside the plain reading, in the entry of the call in `calls.json`:

```json
{"method_name": "refresh", "start": {"line": 6, "column": 4}, "kind": "no_method", "receiver_type": "(::Desk | nil)", "return_type": "untyped",
 "past_nil": {"kind": "typed", "receiver_type": "(::Desk | nil)", "return_type": "::Desk", "method_decls": ["::Desk#refresh"], "raises_on_nil": true}}
```

| Field | What tydy reads it for |
| --- | --- |
| `past_nil` | The fields of the call in that reading. tydy takes them in place of the plain ones. Only a call that the plain reading leaves without a type has it. |
| `past_nil.raises_on_nil` | `true` where nil itself may be the receiver. `method_decls` then leaves nil's own line out. |

tydy still asks what the generator cannot know.
A call that nil may get is refused where nil answers the new name, or where code may read the method's name in the exception.
Any call read so is refused where a signature or a text of the project may give nil one of the names that the file's reading stands on, since the folder may be older than the text.
