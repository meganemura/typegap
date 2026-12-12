# typegap

typegap は、Ruby プロジェクトの RBS の型とコードが食い違っている場所を見つけます。

Steep は型の制約に違反するコードを報告します。
typegap は型情報をもとに、不要な処理、実行されることのない処理、誤用しやすいコードを報告します。
たとえば、型の定義上 nil にならない値への `&.`、union の一部を取りこぼした `case`、比べられない要素の `sort` です。
BareId 以外のルールは [typescript-eslint](https://typescript-eslint.io/rules/) の型を使うルールを移したものです。
どのルールも、型は自分で推論せず Steep が推論したものを読みます。

RBS で型を書いたコードでは、見つかるものの多くは死んだコードではなく、型とコードのすき間です。
`x` が nil にならない型なので `x&.name` が報告されたとき、要らないのが `&.` なのか、型が言いすぎなのかは分かりません。
どちらを直すかは読む人が決めます。

## はじめかた

Steep で型検査しているプロジェクトに typegap を足します。

```ruby
# Gemfile
gem "typegap", require: false
```

`Steepfile` のある場所で動かします。

```console
$ bundle exec typegap
lib/shop.rb:28:5: UnnecessarySafeNavigation: `name` is `::String`, never nil, so `&.` is not needed
lib/shop.rb:43:5: CaseExhaustiveness: `status` is `(:open | :closed)`, but no `when` handles `:closed` and there is no `else`
lib/shop.rb:52:5: SortWithoutComparable: `::Point` has only Object#<=>, so `sort` raises ArgumentError. Pass a block or `sort_by`
3 findings
```

すき間が見つかると終了コード 1、なければ 0、動かせないときは 2 で終わります。
Ruby ファイルの検査中に Steep が致命的なエラーを報告した場合は、対象のファイル名を標準エラー出力に書き、終了コード 2 で終わります。
CI では `steep check` のあとに動かせます。

```console
$ bundle exec typegap --json            # 1 件ずつ JSON で出す
$ bundle exec typegap lib/shop.rb       # この Ruby ファイルだけ見る(シグネチャのファイルは見ない)
$ bundle exec typegap lib/              # lib/ 配下にある検査対象の Ruby ファイルだけを見る
$ bundle exec typegap --only CaseExhaustiveness,SortWithoutComparable
$ bundle exec typegap --except UnusedResult
$ bundle exec typegap --rules           # 全ルールと、元にした typescript-eslint のルール
```

## ルール

| ルール | 検出対象 | 対応する typescript-eslint ルール |
| --- | --- | --- |
| UnnecessarySafeNavigation | 型に nil を含まない値に対する `&.` | no-unnecessary-condition |
| UnnecessaryNilCheck | 型に nil を含まない値に対する `nil?` や `== nil` | no-unnecessary-condition |
| AlwaysTruthyCondition | 型から見て nil にも false にもならない条件式 | strict-boolean-expressions |
| UnnecessaryDefault | `x` が nil にも false にもならない場合の `x \|\| default` | no-unnecessary-condition |
| OrReplacesFalse | `x` が false になり得る場合の `x \|\| default`（`\|\|` は false も既定値に置き換える）。未リリース版では、ローカル変数が false のときに `next` で処理を飛ばす条件分岐の直後に、その変数に既定値を指定しても報告しません。 | prefer-nullish-coalescing |
| UnnecessaryTypeCheck | 型だけで結果がわかる `is_a?`、`kind_of?`、`Class === x`、`respond_to?` | no-unnecessary-condition |
| UnnecessaryBooleanCompare | `bool` に対する `== true` | no-unnecessary-boolean-literal-compare |
| UnnecessaryConversion | すでに変換先のクラスに属する値への `.to_s`、`"#{x}"`、`Integer(x)` | no-unnecessary-type-conversion |
| RestrictInterpolation | nil、コレクション、独自の `to_s` がないオブジェクトの文字列展開 | restrict-template-expressions |
| CaseExhaustiveness | リテラルやクラスの共用体型に対し、一部の型を処理せず `else` もない `case` | switch-exhaustiveness-check |
| ImpossibleLiteralComparison | 型が取り得ないリテラルとの `==` 比較 | no-unsafe-enum-comparison |
| UnusedResult | `strip`、`map`、`sort` などが返すコピーを使わずに破棄する処理 | no-floating-promises |
| VoidValueUsed | 戻り値の型が `void` のメソッドの結果を使用する処理 | no-confusing-void-expression |
| UnnecessaryTypeAssertion | 推論された型をそのまま繰り返す `#:` 型アサーション | no-unnecessary-type-assertion |
| NilDroppingAssertion | 確認せずに型から nil を取り除く `#:` 型アサーション | no-unsafe-type-assertion |
| SortWithoutComparable | `<=>` で相互に比較できない要素に対する `sort`、`min`、`max` | require-array-sort-compare |
| PreferFind | `select { }.first` | prefer-find |
| MisusedSplat | Hash に対する `*` | no-misused-spread |
| PredicateReturnType | 名前が `?` で終わるのに `bool` を返さないメソッド | naming-convention |
| PreferReturnSelfType | `self` を返すのに戻り値の型がクラス名になっているメソッド | prefer-return-this-type |
| FalseAssertion | Steep が式に適用した `#:` の型と、式から推論した型に関連がない | no-unsafe-type-assertion |
| UnreachableBranch | `steep check` が既定で非表示にする、到達不能な分岐についての Steep のヒント | no-unnecessary-condition |
| DeprecatedReference | `%a{deprecated}` が付いたメソッドの呼び出し | no-deprecated |
| RedundantTypeConstituents | シグネチャ内の `String \| untyped`、`String \| String`、`bool \| true`、`String??` | no-redundant-type-constituents |
| UnnecessaryTypeParameter | 1 回しか使われないメソッドの型パラメーター | no-unnecessary-type-parameters |
| GetterSetterMismatch | 型が一致しない同名のゲッターとセッター | related-getter-setter-pairs |
| BareId | 専用の ID 型（`order_id` なら `Order::Id` または `OrderId`、`id` なら `<class>::Id`）を宣言済みなのに、シグネチャで `id` や `*_id` が `Integer` または `String`（UUID）のままの箇所 | なし（TypeScript では ID ごとの型を手動で区別するため） |
| UntypedCall （既定では無効） | `untyped` の値に対する各呼び出し | no-unsafe-call |

UntypedCall は多くのプロジェクトで報告件数が膨大になるため、既定では無効です。
型情報がどこで途切れるかを調べるときは `--only UntypedCall` で実行します。

BareId はプロジェクトで ID 型を宣言するまで何も報告しません。
たとえば `Order::Id` を宣言した後も `sig/` に `order_id: Integer` や `order_id: String` が残っていると、そこで注文 ID と他の整数や文字列を取り違える可能性があります。

## 型情報だけで判定しないケース

RBS のコアライブラリの型定義には、実際には nil を返すことがあるのに戻り値の型に nil が含まれないメソッドがあります。
たとえば、存在しないキーを指定した `Hash#[]` や、空の配列に対する `Array#first` です。
インスタンス変数も、代入前は型にかかわらず nil です。
これらの値については、安全のために必要な nil チェックを誤って報告しないよう、検出対象から除外します。
`untyped`、型変数、`self`、Steep が展開しなかった型エイリアスも対象外です。

未リリース版では、nil を返す可能性のあるこうしたメソッドの戻り値やインスタンス変数の値をローカル変数に代入した場合も、その変数の nil チェックを不要と判定しません。
複数の戻り値を別々の変数に続けて代入したり、多重代入でまとめて受け取ったりしてから、それぞれをチェックする場合も同様です。
たとえば、`decoder = table[:decoder]` の直後に `result = decoder ? decoder.succ : 0` と書いた場合の条件判定が該当します。
条件式の一方の分岐で値を取得する場合も同じです。
たとえば、`count = snapshot ? snapshot["omitted"] : 0` の直後に `count if count&.positive?` と書いても、不要な nil チェックとして報告しません。
無名のクラスやモジュールでは `Module#name` が `nil` を返すため、`error.class.name || error.class.to_s` のように代替値を指定することもできます。
プロジェクト独自の `name` メソッドが `String` を返すと宣言されている場合、この例外は適用されません。

## 必要なもの

Ruby 3.3 以降と Steep 2.1 です。
typegap は公開 API ではない Steep の型検査サービスを読むので、typegap の各バージョンは Steep のマイナーバージョンを 1 つだけ受け付けます。

## ライセンス

MIT です。[LICENSE](LICENSE) を見てください。
