# tydy

[![refactorings checked in Lean](https://img.shields.io/endpoint?url=https://meganemura.github.io/tydy/badge-commands.json)](https://meganemura.github.io/tydy/)
[![Lean theorems](https://img.shields.io/endpoint?url=https://meganemura.github.io/tydy/badge-theorems.json)](https://meganemura.github.io/tydy/)

バッジの数字は[毎日測った結果](https://meganemura.github.io/tydy/)です。
それぞれが何を数えているかは [verification/metrics](verification/metrics/README.md) にあります。

Lean 4 を使い、Ruby のモデル上でメソッド名を変えても呼び出し先が保たれる条件を証明します。
tydy は Ruby コードと RBS のシグネチャをまとめてリファクタリングします。
名前は Type + Tidy から来ています。型で安全だと示せる所だけ、Ruby のコードを整えます。

[docs/refactorings.md](docs/refactorings.md) では、他の言語で型情報を使うツールの機能と、tydy の対応範囲を比較しています。

TypeScript で名前を変更するときは、各呼び出しに対応する宣言を特定できる型チェッカーを使います。
tydy は RBS を使って Ruby でも同じことをします。
型チェッカー（scarp または Steep）が特定した宣言をもとに、対象のメソッド、それをオーバーライドするメソッド、シグネチャ、呼び出し箇所を書き換えます。
ただし Ruby には、レシーバーの型が不明な呼び出しや、`send(:name)`、`&:name`、テンプレートなど、型チェッカーが追跡できない呼び出しもあります。
tydy はこうした箇所を名前で検索し、1 つでも残っていればファイルを書き換えません。
テンプレートの呼び出しは、コンパイル済みのテンプレートを渡せば同じように追えます。
ルートがアクションを呼ぶ所も、コンパイル済みのルートを渡せば追えます([docs/templates.md](docs/templates.md))。

- [リファクタリングコマンド一覧](docs/commands/README.ja.md)
- [変更が中止される条件](docs/checks/README.ja.md)

## 必要なもの

Ruby 3.4 以降と、プロジェクトの型検査器([scarp](https://github.com/meganemura/scarp) か Steep 2.1)です。
calls JSON の形は [docs/calls.md](docs/calls.md) にあります。

## クイックスタート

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

## proven と checked

tydy は、実行したコマンドと、読んだファイルのダイジェストを出します。
同じファイルに同じコマンドを走らせれば、同じ書き換えになります。
メソッドの名前変更で `proven` と出るのは、止める理由がなく、改名を考慮すると前後の呼び出しと診断が一致した場合です。
実行時の振る舞いが名前や RBS にない宣言に依存する場合は、特に報告された前提条件を確認してください。
[Lean の検証実験](verification/README.md) では、明示した前提のもとで呼び出し先が保たれることを証明しています。
CLI は Lean を実行せず、Ruby の振る舞い全体を保証するものではありません。
型の分からない呼び出しも、その名前を持つものがプロジェクト、gem、Ruby のどこにもほかになければ、そのメソッドの呼び出しとして名前を変え、結果は `checked` になります。
そうした呼び出しは 1 つずつ前提条件として報告し、`--strict` では断ります。
クラスの名前の変更も同じく `proven` です。
書いた後のすべての呼び出しと診断が、前のものの古い名前を新しい名前と読んだものと同じであることを確かめます。
リファクタと振る舞いの変更を分けて入れる進め方に合います。
それ以外の手は `checked` です。
書いた後に Steep を動かし、すべての呼び出しの型と診断がそのままであることを確かめます(展開では本体の型が狭くなることがあります)。
そうでなければファイルを元に戻します。
移動では、呼び出しは移した先のクラスのメソッドに届きます。
移動はシグネチャを名前を解決した RBS(`::Cart`)で書きます。
rbs-inline でシグネチャを書くプロジェクトでは、移動の後に rbs-inline を走らせてください。
読み取り専用のコマンド（`refs`、`fits`、`cop`）は、ファイルを書き換えずに参照一覧、インターフェース適合、型検査済みの RuboCop 書き換え候補を報告します。
`tydy refs --each FILE` は、FILE に 1 行ずつ書いたメソッドすべてに 1 つのプロセスで答え、メソッドごとに `refs METHOD` と同じ内容を JSON の 1 行で出します。

## CI で安全なコミットを見分ける

`tydy safe BASE HEAD` は、プルリクエストのどのコミットがプログラムを変えていないかを答えます。
人は残りのコミットだけを読めば済みます。
リファクタのコマンドをメッセージの行に書いたコミットは、親コミットで同じコマンドを走らせ直し、結果を比べます。

```text
Say which total it is

Tydy: rename 'Item#total' price_total
```

```sh
tydy safe "origin/$GITHUB_BASE_REF" "$HEAD_SHA"   # github.event.pull_request.head.sha, with fetch-depth: 0
```

このジョブでは、プルリクエストの Gemfile が指す tydy ではなく、バージョンを固定した tydy を使います。
権限は `contents: read` だけにし、シークレットは渡しません。
リファクタのコミットは、シグネチャを変えるコミットより前に置きます。
同じプルリクエストが書いた型の上では、tydy はコマンドを走らせ直しません。

結果は `safe` か、読むべきメソッドを並べた `read` です。
型検査が通るだけでは safe になりません。
[何を保証するか](docs/decisions/0006-safe-commits.md)(英語)。

## エージェント向け

検証器自体を開発する場合は、[研究開発の目標](docs/goals.md)と[リポジトリ内の Lean 検証スキル](.agents/skills/tydy-lean-verification/SKILL.md)を参照してください。

[tydy のスキル](skills/tydy/SKILL.md)を使うと、コーディングエージェントが目的からコマンドを選び、変更計画を確認し、変更が拒否された理由や、書き込み後に元に戻された原因を調べられます。
[呼び出し元の調査](skills/tydy/references/methods.md)や[引数の変更](skills/tydy/references/parameters.md)など、6つのガイドに実際のコマンドと出力を載せています。
`references/` を含む `skills/tydy/` ディレクトリごと、Codex ならプロジェクトの `.agents/skills/` に、Claude Code なら `.claude/skills/` にコピーしてください。
