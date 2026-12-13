# Changelog

## [Unreleased]

- The gem needs Ruby 3.4 or later. Ruby 3.3 is no longer supported.
- A fatal error during Steep inference now names the affected file and exits 2, even when Steep returns no diagnostics.

- Typegap keeps guards on lookup results in call arguments and on the right of `||` or `&&` when earlier expressions leave the result untouched.

- Typegap keeps conditions such as `if (name, at = pair)` when the pair can be nil.

- The signature of `Project#each_typing` now allows omitting the paths to check every source file.

- Keep nil guards on parenthesized lookups and on range bounds in slices, including a minimum taken from an empty array.
- Guards on unpacked rows are also kept with trailing commas, rest parameters, numbered parameters, and repeated reads.

- Typegap keeps guards on the first block parameter when an array yields a mix of arrays and tuples that Ruby unpacks.

- Typegap keeps guards on lookup results inside parenthesized expressions, including those with type assertions.
- A conditional exit such as `return if value && conflict?(value)` no longer makes a later nil check on a lookup result look redundant.

- Typegap keeps nil guards on group keys from `Array#first` or `Array#last` when iterating the hash returned by `group_by`.

- Directory arguments now select the Ruby files Steep checks below them. Previously a directory alone silently selected no files.
- Guards remain valid when several lookups precede their checks or when a conditional fallback can return nil.

- Typegap keeps guards on missing lookup results after parallel assignment and when updating a table at a simple index.
- Typegap keeps nil checks and fallbacks after `Array#delete_at` and single-index `Array#slice!` calls that can miss the array.
- Typegap keeps assertions that preserve a literal returned by a rescue clause. It still reports them when both branches already have the asserted types.
- A nil guard on a local in an array such as `[i, owner&.name]` is kept when the last fallback for `owner` can return nil, as in `own || named || hits.first`.
- Typegap now keeps nil guards on conditional lookups and fallbacks for anonymous classes and modules.
- `OrReplacesFalse` no longer reports a local immediately after a guard that skips false with `next`.
- `FalseAssertion` shows which expression Steep gave an unrelated type. A `#:` after `if condition then []` can apply to the condition.

- A nil check after a lookup also works when its result is assigned, as in `value = table[key]` followed by `result = value ? value.next : 0`.

- A guard immediately after `item = items.first` can now check `item` for nil without a false finding. The same applies to other calls that can return nil despite their signatures and to instance variables.

## [0.2.0] - 2026-12-11

- BareId, a new default rule: an `id` or `*_id` typed `Integer` or `String` (a UUID) in a signature, reported only when the project declares the id type for it (`Order::Id` or `OrderId` for `order_id`, the class's own `Id` for `id`).
- A class alias (`class Count = ::Integer`) now stands for the class it names. CaseExhaustiveness no longer reports a member that a `when Count` handles, and UnnecessaryTypeCheck now reads `Count === value`.
- The signature of `Typegap::CLI.new` takes any `out:` and `err:` that answer `puts`, such as a StringIO. It said `IO` for `err:` and left `out:` untyped.

## [0.1.0] - 2026-11-16

First release. typegap reports where a Ruby project's RBS types and its code disagree, on the typing Steep infers.

- 25 rules that port typescript-eslint's type-aware rules, and UntypedCall, which is off by default. `typegap --rules` lists them with the rule each follows.
- `typegap [--json] [--only RULES] [--except RULES] [--root DIR] [PATH...]` prints one finding per line, or one JSON object per finding, and exits 1 when it finds one.
- The rules stay silent on a value from `Hash#[]`, `Array#first`, and other calls RBS core types as never nil, and on an instance variable, since each can be nil whatever its type says.
- Steep's unreachable-branch hint and deprecation warning are reported as UnreachableBranch and DeprecatedReference, except a branch decided by one of those values.
- Steep 2.1 on Ruby 3.3 or later.
