# The cursor path comes from the tentative parse when the input does not parse

Supersedes [ADR 0012](0012-cursor-path-falls-back-to-token-rules.md).

When the feedback's parse of the submission fails, the
[cursor path](../../GLOSSARY.md#cursor-path) comes from the
[tentative parse](../../GLOSSARY.md#tentative-parse): the grammar rules still open at
the error, and the children each had finished. Single token rules matched at the
cursor (ADR 0012) remain only as the last resort.

## Why a failed parse does leave a tree

ADR 0012 said a failed parse leaves nothing. That is true only once the exception has
been caught:

- **At the moment of the error, the tree is on the call stack.** Every grammar error
  goes through `typed-panic` (or `typed-sorry`). When it runs, each rule that has
  started and not finished has a frame on the stack, from `comp-unit` down to the one
  that failed. A rule's finished children sit in its cursor's capture stack, and
  `EXPR` keeps its finished terms and operators in `@termstack` and `@opstack`.
- **The compiler catches the exception after the stack has unwound.** So irak, which
  only sees the exception, sees no tree.

`Rak::Grammar.keep-tentative-parse` walks the stack from inside `typed-panic` and
`typed-sorry` and keeps those frames. It does that only when the caller has bound
`$*TENTATIVE-PARSE` to an empty hash, which only the feedback does, so an ordinary
compilation pays nothing. The first error wins: a later panic, after some sorries,
doesn't overwrite it.

```
my $a; $a = (     on the second $:
  sigil → variable → EXPR → statement → statementlist → comp-unit
say '$a' ~ (      on the a:   nibble → quote → value → EXPR → …   (text, rightly)
```

## Not only at the end of the input

The stack holds the open rules wherever the parse stops, not only at the end of the
input. An error in the middle of a line ("Two terms in a row" in
`$a = 1 +* 2; say 3`) gives the same kind of tree up to the error, so the cursor path
works for any part of the text before the error. The tentative parse records the
furthest position the parse reached. Past it the text was never parsed, so no path
comes from it, and the token rules take over.

## What it relies on and cannot know

- **NQP internals.** It reads the cursor's private `$!cstack` and its `$!name`, the
  lexical `self` of each frame, and the names of `EXPR`'s lexicals in HLL::Grammar.
  A change of NQP can break it. `t/02-rakudo/rak/040-irak-help.t` pins the
  behavior.
- **Frames without a lexical `self`.** The NQP optimizer can lower `self` to a local
  in a method with no closure. Such a rule is missing from the nodes. Its children
  are then counted with the rule above it, at their right positions.
- **One alternative.** The stack shows the alternative the parser was trying when it
  gave up. After backtracking, that is the last one it tried, not necessarily the one
  the user meant.
- **Only errors raised by the grammar.** An undeclared variable is reported by the
  resolver after the parse, so the feedback still hides it behind a declaration.
- **Interpolation.** Even a complete parse gives no nodes inside an interpolated
  string, so neither does the tentative one: `"a $b` gives `nibble`, not `variable`.

## Considered options

- **Token rules only (ADR 0012).** They have no context: `say '$a' ~ (` gives
  `sigil → variable`, though the `$a` is text. They remain as the last resort.
- **Error recovery in the grammar.** Recovery points would let the parse go on past
  the error. It remains the real fix for the text after an error, and a large change
  to a grammar that must keep tracking upstream (ADR 0003).
- **Completing the input.** Appending closers until the input parses changes what
  the text means.

## Upstream

The hook is small and useful to any tool that reads code as it is typed, such as an
editor, a language server or a REPL. The same method is proposed for upstream's
`src/Raku/Grammar.nqp`, in the draft
[rakudo/pr-tentative-parse.md](https://github.com/cognominal/pr-drafts/blob/main/rakudo/pr-tentative-parse.md)
of the pr-drafts repo. Until it is merged, it lives in `src/Rak/Grammar.nqp`
only.
