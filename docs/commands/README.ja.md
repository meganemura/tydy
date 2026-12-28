# リファクタリングコマンド一覧

[tydy](../../README.ja.md)

## コマンド

| コマンド | すること |
| --- | --- |
| `tydy refs METHOD` | METHOD に届く所をすべて出します。ほかに届きうる所がなければ `complete` が true です。`rename` と同じく、インターフェースのメソッドも指定できます。 |
| `tydy safe BASE [HEAD]` | BASE の後から HEAD までの各コミットを判定します。CI 向けです。`safe` は、プログラムが前と同じだと示せたという意味です。コメント、レイアウト、シグネチャ、文書、新しいテストだけの変更か、メッセージの `Tydy: rename 'Item#total' price_total` のような行に書いたリファクタを親コミットで走らせ直した結果と一致した変更です。それ以外は `read` で、読むべきメソッドとファイルを出します。全部が safe なら終了コード 0、読むものがあれば 1 です。`--strict` では、前提条件つきのコミットも `read` にします。履歴が要ります(GitHub Actions では `fetch-depth: 0`)。[何を保証するか](../decisions/0006-safe-commits.md)(英語)。 |
| `tydy require-keyword METHOD PARAM` | キーワード引数を必須にし、省略していた呼び出しにだけ元の既定値を追加します。既定値は単純なリテラルに限り、型が nil を許すかどうかは変えません。 |
| `tydy omit-default METHOD PARAM` | 既定値と同じリテラルを渡す呼び出しでだけ、キーワード引数を省略します。メソッドの定義と RBS は変えません。後で既定値を変えると、省略した呼び出しにも新しい値が使われます。 |
| `tydy split-flag METHOD POSITION TRUE_NAME FALSE_NAME` | 必須の `bool` 引数に `true` と `false` の両方が渡される場合に、それぞれの値で元のメソッドを呼ぶ公開メソッドを提案します。引数の位置は 1 から数えます。変数を渡す呼び出しはそのままにして、提案を Steep で検査します。ファイルは変更しません。 |
| `tydy inline-param METHOD PARAM` | すべての呼び出しで同じシンボル、小さな整数、真偽値、nil のいずれかを渡す必須位置引数を、メソッド内のローカル変数にします。 |
| `tydy data-keywords FILE:LINE` | 標準の Data コンストラクタの呼び出しを 1 か所指定し、位置引数にメンバー名を付けます。RBS に両形式の `.new` と `.members` のタプルが必要です。 |
| `tydy unify-overloads METHOD` | 非公開のインスタンスメソッドに手書きの RBS で定義した 2 つのオーバーロードが、必須の位置引数 1 つの型だけ異なる場合に、その型をユニオン型にまとめます。 |
| `tydy extract-type FILE:LINE:COLUMN NAME` | 手書きの RBS のメソッド宣言で、型の先頭を 1 から数えた行と列で指定して別名を付けます。同じクラスやモジュール内でその型を使っている他の箇所は、候補として表示するだけで変更しません。 |
| `tydy rename-type-param FILE:LINE:COLUMN NEW` | 手書きの RBS で、角括弧内の型変数名の先頭を 1 から数えた行と列で指定し、そのメソッドのオーバーロード 1 つに限って宣言と参照を改名します。 |
| `tydy rename-type TYPE NEW` | 手書きの RBS で、プロジェクト内で完結する型別名とその参照をまとめて改名します。Steep のターゲットを 1 つにまとめ、新しい名前は名前空間を付けずに小文字で始めてください。 |
| `tydy inline-type TYPE` | プロジェクト内で完結する RBS の型別名を参照先に展開し、宣言を削除します。Steep が必要です。外部に公開する別名、型引数のある別名、再帰する別名は残してください。 |
| `tydy fits FILE:LINE:COLUMN --keyword NAME` | 既存のキーワード引数に渡せるローカル変数を表示します。行と列は 1 から数え、呼び出しの先頭を指定します。Steep がメモリ上で置き換えを試し、ファイルは変更しません。 |
| `tydy extract-interface METHOD PARAM _NAME` | レシーバーとしてのみ使う引数について、必要な操作だけを含む RBS インターフェースを提案し、採用すると `refs` と `rename` が実装を追えなくなる呼び出しを示します。 |
| `tydy fill-case FILE:LINE` | Steep がその行で絞り込んだ型から、どの `when` にも列挙されていないシンボルを表示します。`else` 節も含め、ファイルは変更しません。 |
| `tydy merge-when FILE:LINE` | 隣り合う 2 つの `when` がそれぞれ別のシンボルを 1 つずつ指定し、処理が同じなら 1 つにまとめます。先頭の `when` の行を指定します。Steep でシンボルの候補を列挙でき、両方の枝で呼び先と型が一致する場合に限ります。 |
| `tydy rename METHOD NEW` | 名前の変更を計画します。書けるなら終了コード 0、断るなら 1 です。 |
| `tydy rename METHOD NEW --write` | 書き込んで確かめます。プログラムが変わったら終了コード 3 で、ファイルは元に戻ります。 |
| `tydy rename METHOD NEW --templates DIR [--write --compile CMD]` | コンパイル済みのテンプレートと注記つきのテキスト([templates.md](../templates.md))の呼び出しを読み、テンプレートの呼び出しや、生成ツールの注記でだけ決まる呼び出しも名前を変えます。`--write` では、書いたあと `--compile` で DIR を作り直して確かめます。 |
| `tydy extract FILE:FIRST-LAST NEW` | その行を新しい private メソッドにする計画を出します。型は、その行の始まりで Steep が知っているものです。`--write` で、メソッドと呼び出しと RBS の 1 行を書きます。 |
| `tydy inline METHOD` | すべての呼び出しを本体で置き換えて、メソッドを消す計画を出します。`--write` で書きます。 |
| `tydy inline-call METHOD FILE:LINE` | 公開メソッドが必須の位置引数を順に 1 回ずつ転送する場合に、同じクラス内で受け手を省略した呼び出しを 1 か所だけ転送先の呼び出しに変えます。元のメソッドの定義とシグネチャ、ほかの呼び出しは残ります。 |
| `tydy delegate METHOD SECOND --as NAME` | `cart.lines.size` のように引数なしの呼び出しが 2 つ続く箇所に、公開メソッドと RBS を提案します。Steep で本体を検査し、該当箇所を表示します。公開 API を追加する影響を確認してください。ファイルは変更しません。 |
| `tydy use-method METHOD FILE:LINE` | 指定した行の式を、同じファイルの同じクラスにある private メソッドの呼び出しに置き換えます。式のローカル変数とメソッドの引数はそれぞれ 1 つで、呼び出す先と型がすべて一致する場合に使えます。 |
| `tydy delete METHOD` | どこからも呼ばれないメソッドを、コメントとシグネチャごと消す計画を出します。RBS のインターフェースが実装を要求していれば元に戻します。 |
| `tydy private METHOD` | すべての呼び出しが受け手なしか `self` のとき、メソッドを private にする計画を出します。 |
| `tydy drop METHOD PARAM` | 本体が読まない引数を、定義とすべての呼び出しとシグネチャから消す計画を出します。 |
| `tydy keyword METHOD PARAM` | 最後の位置引数を同じ名前のキーワード引数にする計画を出します。`record(s, p)` は `record(s, person: p)` になります。 |
| `tydy param METHOD OLD NEW` | 引数の名前を、定義と本体とコメントとシグネチャで変える計画を出します。キーワード引数なら、すべての呼び出しのラベルも変えます。 |
| `tydy reorder METHOD A,B,...` | 必須の位置引数の順番を、定義とすべての呼び出しとシグネチャで変える計画を出します。 |
| `tydy preserve-object METHOD` | private メソッドのすべての呼び出しで、同じオブジェクトの属性を同じ順で続けて渡しているとき、オブジェクトをそのまま渡す案を表示します。Steep でメモリ上の変更を検査し、ファイルは変更しません。新しい型への依存と、副作用や例外の順序を確認してください。 |
| `tydy group METHOD A,B,... CLASS [--as NAME]` | 隣り合う必須の位置引数を、1 つの引数オブジェクトにまとめる計画を出します。定義の上に `CLASS = Data.define(:a, :b)` を置き、引数を 1 つにし、本体の `a` の読み取りを `name.a` にします。すべての呼び出しは `Owner::CLASS.new(a: ..., b: ...)` を渡します。シグネチャとクラスの RBS の型は、メソッドのシグネチャから取ります。NAME は新しい引数の名前で、既定は `CLASS` のスネークケースです。 |
| `tydy add METHOD NAME DEFAULT [--type TYPE]` | 既定値つきのキーワード引数を、定義とシグネチャに足す計画を出します。呼び出しはそのままです。型は、既定値がリテラルならそのクラス、ほかは `--type` で渡します。 |
| `tydy constant OLD NEW` | 値を持つ定数の名前を、代入とその定数を指すすべての参照と RBS の宣言で変える計画を出します。参照は、Ruby が探すのと同じように、書かれた入れ子とプロジェクトの RBS でたどります。 |
| `tydy class OLD NEW [--move-file]` | クラスかモジュールの名前を変える計画を出します。そのクラスを指す Ruby の参照、プロジェクトの RBS の型の名前、rbs-inline のコメントの型の名前を、それぞれの入れ子でたどって変えます。クラスの名前のファイルがあると断ります。オートローダーはファイルの名前でクラスを探すからです。`--move-file` を付けると、そのファイルを、シグネチャのファイル、その隣で入れ子のクラスを持つフォルダ(`lib/round/spread.rb`)、それらを指す `require` ごと動かします。`::Round::Spread` のような入れ子の名前も、すべてのシグネチャのファイルで変えます。 |
| `tydy class A::B A::C::B` | クラスかモジュールを、今の名前空間の下にある名前空間へ入れる計画を出します。`class B` はその場で `class C::B` になります。クラス本体の入れ子は前と同じなので、中の定数が別のものを指すことはありません。参照には新しい部分が付きます(`B` は `C::B`、`::A::B` は `::A::C::B`)。別の `C` が先に見つかる場所では、完全な名前で書きます。クラスを開くファイルは、まだ開いていなければその前で `module C; end` を開き、新しいモジュールは RBS で 1 回だけ宣言します。クラスの名前のファイルは、新しい名前空間のフォルダに入るまで断ります。移すには `move-file` を使います。 |
| `tydy delete-class NAME` | どこからも名前を使われていないクラスかモジュールを消す計画を出します。Ruby で開いている所、RBS の宣言、ほかに何も残らないファイル、そのファイルの require を消します。 |
| `tydy inline-constant CONSTANT` | 定数が持つリテラルを、その定数を指すすべての参照に置き、代入と RBS の宣言を消す計画を出します。文字列は、読むファイルがどれも文字列リテラルを凍らせるときだけです(どの参照も同じオブジェクトのままにするため)。 |
| `tydy extract-constant FILE:LINE TEXT NAME` | 指定行の TEXT に一致するリテラルを、そのクラスの定数として抽出する変更案を示します。`NAME = TEXT` をクラス本体の先頭に、`NAME: Type` をクラスの RBS に追加し、リテラルを `NAME` に置き換えます。文字列は、文字列リテラルを凍結するファイルからだけ抽出します。 |
| `tydy move-constant CONSTANT CLASS` | リテラルを持つ定数を別のクラスへ移す計画を出します。コメントつきの代入、RBS の宣言を移し、参照を新しいパスに書き換えます。ほかのファイルから読むことになるファイルは、前提条件として示します。 |
| `tydy extract-module CLASS NAME METHODS` | クラスの public メソッドを、コメントとシグネチャごと新しいモジュール NAME へ移す計画を出します。モジュールはクラスのファイルの隣の新しいファイルに置き、クラスが include します。モジュールの RBS は、本体が self で呼ぶものをまとめたインターフェースを self 型にするので、どの呼び出しも元と同じ所に届きます。Rails でなければ、クラスのファイルが新しいファイルを require します。 |
| `tydy split CLASS NEW_FILE MEMBERS [--in FILE]` | 長くなったクラスやモジュールのメンバーを、同じクラスを開き直す新しいファイルへ移す計画を出します。本文とコメントは 1 バイトも変えません。MEMBERS は、`name`、クラスメソッドの `.name`、定数や入れ子のクラスの `Name`、本体の並び順で続くメンバーをまとめる `first..last` を、コンマでつなぎます。通常のメソッド定義と区分だけのモジュールでは、引数なしの `module_function` を新しいファイルにも書き、特異メソッドとインスタンスメソッドの両方を検査します。シンボルを並べた `Data.define` と、その直後にインスタンスメソッドだけを足すクラス定義は一緒に移せます。`private` などの区分と、`private_constant :NAME` のような行は、指しているメンバーと一緒に移します。元のファイルは、クラスの後で新しいファイルを require します。クラスの読み込み中に走るコードが届くメンバーは断ります。そのメンバーを持つクラスを複数のファイルが開いているときは、`--in` でどのファイルかを指定します。 |
| `tydy move-file FILE... FOLDER` | ファイルを別のフォルダへ移す計画を、そのファイルへ届くすべてのパスごと出します。require、`__dir__` から組み立てたパス、rbs-inline が生成したシグネチャ、文章の中のパスを直します。クラスの名前は変わりません。オートローダーがパスから定数を探すプロジェクトでは、`tydy class --move-file` を使ってください。 型検査で組み込みの呼び出しと確認できる場合は、`File.expand_path("..", __dir__.to_s)` の相対パスも調整します。 |
| `tydy split-local FILE:LINE NAME` | メソッド内で何度も代入するローカル変数について、指定した行での代入とその値を読む箇所だけを新しい名前に変え、各読み出しの型を Steep で確認します。 |
| `tydy inline-local FILE:LINE` | その行で設定するローカル変数の値を、読むところに置き、代入を消す計画を出します。 |
| `tydy extract-local FILE:LINE TEXT NAME` | その行で TEXT と書かれた式に名前を付ける計画を出します。文の前に `NAME = TEXT` を置き、式を `NAME` にします。 |
| `tydy pull-up METHOD` | public なメソッドをコメントとシグネチャごと親クラスへ移し、呼び出しはそのままにします。移動先が `ApplicationController`、`ActionController::Base`、`ActionController::API` またはその子孫の場合、ほかのコントローラにアクションが増えるおそれがあるため移動を拒否します。 |
| `tydy push-down METHOD SUBCLASS` | すべての呼び出しの受け手がその子クラスかその下の型だと型検査器が決めたとき、public なメソッドをその直接の子クラスへ移す計画を出します。 |
| `tydy instance METHOD PARAM` | 先頭の引数が自分のクラスのインスタンスなら、その引数をレシーバーにして公開クラスメソッドをインスタンスメソッドに変えます。定義と呼び出しが 1 つの Ruby ファイルにあり、手書きの RBS が必要です。すべての呼び出しで先頭の実引数がそのクラスの型のローカル変数であることを Steep で確認します。外部から呼ばれるクラスメソッドは残してください。 |
| `tydy static METHOD` | オブジェクトの中身を読まない public なインスタンスメソッドを、クラスメソッドにする計画を出します。`def self.x` にして、呼び出し `r.x(a)` を `Owner.x(a)` に、RBS を `def self.x:` にします。 |
| `tydy rename-ivar CLASS @OLD @NEW` | 公開メソッドの名前を保ったまま、インスタンスメソッドと手書きの RBS で変数名を変更します。対象は Object を直接継承し、子クラスもミックスインもないクラスです。外部からのリフレクションや保存済みのオブジェクトへの影響を事前に確認してください。 |
| `tydy encapsulate CLASS @NAME` | インスタンス変数の private な読み取りメソッド `def NAME` をシグネチャごと足し、クラス自身のインスタンスメソッドでの読み取りをその呼び出しにする計画を出します。代入はそのままです。定義漏れの診断が非表示でも、追加した定義とシグネチャを確認します。 |
| `tydy block FILE:LINE NAME` | その行の `&:NAME` を `{ _1.NAME }` と書き出す計画を出します。型検査器がその呼び出しを見られるようになり、NAME の名前の変更がたどれます。記号の proc は残りの値を引数として渡すので、呼び出しが届くすべての宣言が RBS で値を 1 つだけ渡すときに限ります。 |
| `tydy drop-assertion FILE:LINE` | メソッド内で一度だけ代入するローカル変数について、代入時とすべての読み出し時に Steep が同じ型を推論できれば行末の `#: 型` を削除します。シグネチャを生成するプロジェクトでは `rbs-inline` も必要です。 |
| `tydy annotate METHOD` | シグネチャが `untyped` を返すところに、Steep が推論した戻り値の型を書く計画を出します。 |
| `tydy move METHOD PARAM` | PARAM のクラスへメソッドを移す計画を出します。PARAM は `self` になり、`r.m(x, a)` は `x.m(a)` になります。`--as NAME` で移した先の名前を決めます。`--write` で書きます。 |
| `tydy cop COP [FILE:LINE]` | `Style/ArrayFirstLast`、`Style/NumericPredicate`、`Performance/Count`、`Style/HashEachMethods` の候補を型検査器の解決結果と隔離コピーでの試行チェックで絞り込みます。`candidate` と `blocker` の行を出力します。`--write` を付けると検証済みの候補を書き込み、書き込み後の型検査で診断や戻り値型が変わった場合は元に戻します。 |

METHOD は RBS の書き方で `Owner#name` か `Owner.name` です。

| オプション | |
| --- | --- |
| `--checker CMD` | calls JSON を出すコマンドです。`steep` なら tydy の中で Steep を動かします。指定しなければ、PATH に `scarp` があれば scarp を、なければ Steep を使います。Steep を使う場合は、Ruby の呼び出しに加えて RBS ファイルに新しい診断が出ていないかも確認します。 |
| `--calls FILE` | calls JSON をファイルから読みます。 |
| `--members` | Data の項目も変えます。`to_h` や `inspect` に新しい名前が出るので、結果は `proven` でなく `checked` です。 |
| `--strict` | 名前と同じ文字の値(`{total: 1}` など)も止める理由にします。 |
