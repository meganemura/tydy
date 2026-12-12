# tydy

tydy(type + tidy)は、RBS の型が示すとおりに Ruby をリファクタします。
メソッドの名前の変更・抽出・展開・移動・削除、private への変更、引数の追加・変更・名前の変更・並べ替え、Steep が推論した戻り値の型を書くこと、定数の名前の変更、ローカル変数の展開と抽出ができます。
[docs/refactorings.md](docs/refactorings.md) に、ほかの言語の型を使う道具ができることと、tydy がそれぞれどこまでできるかを並べています。
できないときは、理由を付けて断ります。

TypeScript では、名前の変更は型検査器を通して行われます。
型検査器は、どの呼び出しがどこに届くかを知っているからです。
tydy は同じことを RBS を使う Ruby で行います。
型検査器(scarp か Steep)が、各呼び出しがどの宣言に届いたかを教えます。
tydy は、そのメソッドとその上書き、シグネチャ、そこに届いた呼び出しを書き換えます。
Ruby には、型検査器が見えない届き方もあります。
型のない受け手、`send(:name)`、`&:name`、テンプレートなどです。
tydy はそれらを名前で探し、1 つでも残っていれば何も書きません。

## はじめかた

Steep で検査しているプロジェクトの Gemfile に足します。

```ruby
gem "tydy", group: :development
```

```sh
bundle exec tydy rename 'Item#total' price_total
```

```json
{"edit":{"path":"lib/shop.rb","line":8,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":14,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":33,"kind":"call","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":4,"kind":"signature","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":8,"kind":"signature","text":"price_total"}}
{"result":{"method":"::Item#total","to":"price_total","family":["::Item#total","::Gift#total"],"edits":5,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"renamable"}}
```

`Gift#total` は `Item#total` を上書きしているので、一緒に変わります。
`Box#total` は同じ名前の別のメソッドなので、その呼び出しは変わりません(`elsewhere`)。
`--write` を付けると書き込みます。
書いたあと型検査器をもう一度走らせ、すべての呼び出しが前と同じ所に届いていなければ、ファイルを元に戻します。

型がなくて届くかどうか分からない所があると、tydy は断り、直し方を示します。

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the parameter thing of ::Report#loose is untyped in its signature: give it a type"}}
```

## コマンド

| コマンド | すること |
| --- | --- |
| `tydy refs METHOD` | METHOD に届く所をすべて出します。ほかに届きうる所がなければ `complete` が true です。 |
| `tydy rename METHOD NEW` | 名前の変更を計画します。書けるなら終了コード 0、断るなら 1 です。 |
| `tydy rename METHOD NEW --write` | 書き込んで確かめます。プログラムが変わったら終了コード 3 で、ファイルは元に戻ります。 |
| `tydy extract FILE:FIRST-LAST NEW` | その行を新しい private メソッドにする計画を出します。型は、その行の始まりで Steep が知っているものです。`--write` で、メソッドと呼び出しと RBS の 1 行を書きます。 |
| `tydy inline METHOD` | すべての呼び出しを本体で置き換えて、メソッドを消す計画を出します。`--write` で書きます。 |
| `tydy delete METHOD` | どこからも呼ばれないメソッドを、コメントとシグネチャごと消す計画を出します。 |
| `tydy private METHOD` | すべての呼び出しが受け手なしか `self` のとき、メソッドを private にする計画を出します。 |
| `tydy drop METHOD PARAM` | 本体が読まない引数を、定義とすべての呼び出しとシグネチャから消す計画を出します。 |
| `tydy keyword METHOD PARAM` | 最後の位置引数を同じ名前のキーワード引数にする計画を出します。`record(s, p)` は `record(s, person: p)` になります。 |
| `tydy param METHOD OLD NEW` | 引数の名前を、定義と本体とコメントとシグネチャで変える計画を出します。キーワード引数なら、すべての呼び出しのラベルも変えます。 |
| `tydy reorder METHOD A,B,...` | 必須の位置引数の順番を、定義とすべての呼び出しとシグネチャで変える計画を出します。 |
| `tydy add METHOD NAME DEFAULT [--type TYPE]` | 既定値つきのキーワード引数を、定義とシグネチャに足す計画を出します。呼び出しはそのままです。型は、既定値がリテラルならそのクラス、ほかは `--type` で渡します。 |
| `tydy constant OLD NEW` | 値を持つ定数の名前を、代入とその定数を指すすべての参照と RBS の宣言で変える計画を出します。参照は、Ruby が探すのと同じように、書かれた入れ子とプロジェクトの RBS でたどります。 |
| `tydy inline-local FILE:LINE` | その行で設定するローカル変数の値を、読むところに置き、代入を消す計画を出します。 |
| `tydy extract-local FILE:LINE TEXT NAME` | その行で TEXT と書かれた式に名前を付ける計画を出します。文の前に `NAME = TEXT` を置き、式を `NAME` にします。 |
| `tydy annotate METHOD` | シグネチャが `untyped` を返すところに、Steep が推論した戻り値の型を書く計画を出します。 |
| `tydy move METHOD PARAM` | PARAM のクラスへメソッドを移す計画を出します。PARAM は `self` になり、`r.m(x, a)` は `x.m(a)` になります。`--as NAME` で移した先の名前を決めます。`--write` で書きます。 |

METHOD は RBS の書き方で `Owner#name` か `Owner.name` です。

| オプション | |
| --- | --- |
| `--checker CMD` | calls JSON を出すコマンドです。`steep` なら tydy の中で Steep を動かします。指定しなければ、PATH に `scarp` があれば scarp を、なければ Steep を使います。 |
| `--calls FILE` | calls JSON をファイルから読みます。 |
| `--members` | Data の項目も変えます。`to_h` や `inspect` に新しい名前が出るので、結果は `proven` でなく `checked` です。 |
| `--strict` | 名前と同じ文字の値(`{total: 1}` など)も止める理由にします。 |

## 止める理由

- 型のない受け手への、同じ名前の呼び出し。直し方として、型が消えた場所を示します。
- そのメソッドとほかの宣言の両方に届く呼び出し。
- インターフェース越しの呼び出し。
- `send(:name)`、`respond_to?(:name)`、`&:name`、`alias`、`method_missing`。
- テンプレートや、Steepfile が検査しない Ruby ファイルに出てくる名前。
- ライブラリが宣言している仲間のメソッドや、クラスがすでに持っている新しい名前。

`Kernel` のメソッドを隠すメソッド(private な `open` など)は、それだけで名前を変えます。
Kernel のメソッドは受け手なしで呼ばれ、クラスの中のその呼び出しは、型検査器がクラス自身のメソッドに届くと読みます。
前提として 1 つだけ出します。オブジェクトを `self` にして動くライブラリのコードが、受け手なしでその名前を呼ぶ場合です。
private なメソッドは受け手なしか `self.` で呼ばれます。
そのため、Steepfile が検査しないファイルにある、ほかの受け手への呼び出しや `send` の外の文字の値では止めません。

## ほかの手を止める理由

- 抽出: メソッドの最後まで続かない範囲の中の `return`。範囲の外へ出る `yield`、`super`、`break`、`next`。`binding` や `__method__`。何行にもわたる文字列。RBS のないメソッド。範囲の値がまわりのコードの値になり、しかも後で読む変数も変える場合。
- 削除: メソッドに届く呼び出し。private: ほかの受け手での呼び出し。引数の削除: 引数を読む本体と、変数でもリテラルでもない引数。キーワード化: 最後の位置引数でない引数と、そこに波かっこのないハッシュを渡す呼び出し。どれも、上書きされているメソッドと、名前の変更を止める理由のすべてでも止まります。
- 引数の名前の変更: 新しい名前がメソッドの中ですでにローカル変数・引数・呼び出しであるとき、本体が `binding` か `local_variables` を呼ぶとき。キーワード引数なら、引数なしの `super`、`**` で渡す呼び出し、上書きされているメソッド、名前の変更を止める理由のすべて。引数の並べ替え: 必須の位置引数を 1 回ずつ全部並べていない順番、`*` の後ろの引数、引数なしの `super`、呼び出しの `*`、コードを実行する引数が 2 つ以上あるとき、ほかの引数が読むものを変えうる引数、上書きされているメソッド、名前の変更を止める理由のすべて。引数の追加: メソッドの中ですでに使われている名前、`--type` なしでリテラルでない既定値、`**nil` のある定義、引数なしの `super`、呼び出しの `*` と `**`、キーワードを取らなかったメソッドへの波かっこのないハッシュ、上書きされているメソッド、名前の変更を止める理由のすべて。定数: クラスとモジュール、RBS が宣言していないかライブラリが宣言する定数、すでに定数である新しい名前、RBS でたどれない参照、RBS が知らないクラスの中の参照、名前を表す記号や文字列(`const_get(:RATE)`)、型検査器が読まなかったファイルの中の名前。ローカル変数の展開: 2 回以上設定する変数、ヒアドキュメントを含む値、コードを実行する値(次の文で 1 回だけ読み、その前にほかのコードが動かない場合を除く)。ローカル変数の抽出: スコープですでに使われている名前、その行の 1 つの式でないか 2 回出てくるテキスト、文全体、ほかのコードと同じ行の文、文の中で式より先に動くコードか、式を飛ばしたり繰り返したりしうるもの(`if` の条件は先に動きます)。Steep が型を絞り込む条件(`type.nil?` など)は、書いた後の検査で元に戻ります。戻り値の型: 推論した型に `untyped` が入るとき、`untyped` を返すシグネチャがないとき。
- 移動: 上書きされているメソッド。離れるクラスを読む本体(インスタンス変数、`self`、`Kernel` 以外の受け手なしの呼び出し)。シグネチャがプロジェクトの 1 つのクラスを示さない引数。クラスの本体かシグネチャファイルのない移動先。変数でもリテラルでもない受け手や、前にある引数。それと、名前の変更を止める理由のすべて。
- 展開: 上書きされているメソッド。式が 1 つでない本体。ローカル変数を変える本体。変数でもリテラルでもない引数。`self` を読む本体を、別の受け手で呼んでいる場合。それと、名前の変更を止める理由のすべて。

## proven と checked

tydy は、実行したコマンドと、読んだファイルのダイジェストを出します。
同じファイルに同じコマンドを走らせれば、同じ書き換えになります。
そのため、止める理由のない名前の変更は `proven` で、レビューする人は差分を読まなくて済みます。
リファクタと振る舞いの変更を分けて入れる進め方に合います。
名前の変更以外の手は `checked` です。
書いた後に Steep を動かし、すべての呼び出しの型と診断がそのままであることを確かめます(展開では本体の型が狭くなることがあります)。
そうでなければファイルを元に戻します。
移動では、呼び出しは移した先のクラスのメソッドに届きます。
移動はシグネチャを名前を解決した RBS(`::Cart`)で書きます。
rbs-inline でシグネチャを書くプロジェクトでは、移動の後に rbs-inline を走らせてください。

## エージェント向け

[skills/tydy/SKILL.md](skills/tydy/SKILL.md) は、コーディングエージェント向けのスキルです。
どの手を使うか、止める理由の読み方と型の直し方、振る舞いの変更と分けたコミットの仕方を書いています。
フォルダをプロジェクトの `.claude/skills/` にコピーして使います。

## 必要なもの

Ruby 3.3 以降と、プロジェクトの型検査器([scarp](https://github.com/meganemura/scarp) か Steep 2.1)です。
calls JSON の形は [docs/calls.md](docs/calls.md) にあります。
