
# online help

This the stage beyond the most [direct feedback](./irak-feedback.md) in the
(TEM)[./tem.md] window.


# help sections

Status: WIP. Eight English sections and the mechanism below are done
(`REPL::Help` in `src/core.c/REPL-TEM.rakumod`, `irak-cursor-path` in
`src/core.c/REPL.rakumod`, tested by `t/02-rakudo/rak/040-irak-help.t`).

The sections live in `rak-docs/help`, not in the code:

- `sections.txt` lists them in palette order, each with the grammar rules
  and command names it claims (see below).
- `LANG/NAME.txt` is a section's text in a language: `en/pipes.txt`.
  A translation is a new file, such as `fr/pipes.txt`.
- The build turns them into the setting's `@REPL-HELP-SECTIONS`
  (`tools/build/gen-rak-help.pl`, writing `gen/moar/REPL-HELP.rakumod`). It
  rewrites that file only when the help changed, so the setting is recompiled
  only then. Run `make` after editing a text.

alt h (default) opens the [command palette](palette.md) with the query `Help: `,
so its fzf menu lists every [help section](../../GLOSSARY.md#help-section), with
a preview pane. Each section is a palette entry `Help: <section>`. ENTER opens
the section in the pager; Esc leaves the input as it was. Outside TEM, alt h
prints `irak: the command palette needs TEM`.

The sections, in palette order:

- pipes: pipes, pipe stages.
- sigils: sigils and twigils.
- pairs: pairs and adverbs, and where they are used.
- hotkeys: TEM's keys, made from the current bindings. A key that the
  [irak config file](../../GLOSSARY.md#irak-config-file) changed shows its
  default beside it. The fixed keys of the input follow.
- subscripts: `[]`, `{}`, `<>` and rak's dotty subscripts.
- literals: numbers, strings, word lists, collections; pairs are in their own
  section.
- shell: commands, redirections, aliases, and irak's own features.
- nushell: `ls`, the topical commands, `into` and `$*RAK-CONFIG`
  ([tables](tables.md)). It claims no rule, since a topical command parses as
  any command; it claims command names instead (below).

The code in a card is highlighted as the input field is, with the codes of the
[irak config file](../../GLOSSARY.md#irak-config-file) ([highlighting](highlight.md)),
in the preview and the pager alike. A card shows code in indented columns, two
spaces or more apart; a cell is highlighted when it parses as more than naked
strings and keywords, so prose, placeholders (`name args`) and lone sigils stay
plain. The cheat sheet and the cards share the highlighter
(`REPL.irak-doc-spans`, `.irak-doc-paint`). `NO_COLOR` leaves the cards plain.

Still to come:

- operators
- regexen
- highlighting: see [highlighting](./highlight.md)

The help will be localized in the [irak language](../../GLOSSARY.md#irak-language),
picked with the palette entry `irak: pick language`.
For now generated the section  content in english, french, russian.
A section without a translation is shown in English.

See also the [history examples](irak-history.md#history-examples), the other
beginner aid reached from the palette.

## The suggested entry

The palette opens with the [suggested entry](../../GLOSSARY.md#suggested-entry)
highlighted, not chosen: ↑/↓ move off it, ENTER opens it. It comes from the
[cursor path](../../GLOSSARY.md#cursor-path):

```
my $a; $a = 1        cursor on the second $
  sigil → variable → assignment (EXPR) → statement → …
```

- **Each section claims grammar rules.** `sigils` claims `sigil` and `twigil`;
  `pipes`, `rak-pipeline`, `rak-stage` and `rak-pipe-sep`; `pairs`, `colonpair`
  and the key of `=>`; `subscripts`, `postcircumfix` and the dotty subscript
  rules; `literals`, `number`, `quote` and `circumfix`; `shell`, the command,
  alias and redirection rules. `hotkeys` claims none. The suggested entry is the section
  claiming the innermost rule of the path, so on `$` of `@a | sort` it is
  sigils, and on `sort` it is pipes. With no claim, the first section is
  highlighted.
- **A section can also claim command names.** nushell claims `ls` and the
  topical builtins (`sort-by`, `select`, `get`, `into`, …). When the cursor is in
  such a command, nushell takes the place of shell, the section claiming the
  command rules: on `sort-by` or `size` of `ls | sort-by size` it is nushell;
  on a variable in it, still sigils; on `cd` or `git`, shell. A test keeps the
  list equal to the topical builtins of the setting.
- **The path comes from the feedback's parse**, which never runs anything, and
  hides undeclared variables behind declarations so that `$a = 1` parses.
- **An infix node spans only its operator** in the Match tree, so the path is
  found by a search of the whole tree, not by descending through the nodes
  whose span holds the cursor.
- **An operator's Match is often under two keys**, the generic `OPER` and a
  specific one (`postcircumfix`). The search visits `OPER` last, so the path
  names the specific rule, the same on every run.
- **The cursor's character** is the one under it, else the one before it, as at
  the end of the line; on a blank there is no path.
- **When the input does not parse**, the path comes from the
  [tentative parse](../../GLOSSARY.md#tentative-parse): the rules still open at
  the error, and the children they had finished. On the second `$` of
  `my $a; $a = (`, it is `sigil → variable → EXPR → statement → …`; on the `$`
  of `say '$a' ~ (`, a quote, not a variable. This works for an error in the
  middle of the line too, for the text before the error.
- **Past the error, or when the input would run code**, the grammar's token
  rules `variable` and `rak-pipe-sep` alone are matched at the cursor's token,
  with the dynamic variables a whole parse would set: `sigil → variable` on
  `$x` of `BEGIN $x`. No regex stands in for the grammar. Why and what this
  cannot know: [ADR 0013](../../docs/adr/0013-the-tentative-parse.md), which
  supersedes [ADR 0012](../../docs/adr/0012-cursor-path-falls-back-to-token-rules.md).
- The [expr line](../../GLOSSARY.md#expr-line) shows the same path, from the root,
  each rule name in the color of what it parses
  ([highlighting](highlight.md#the-expr-line)).
