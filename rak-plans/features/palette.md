# The command palette

Status: WIP. Implemented: the palette, Alt-x/F1, Alt-h, the notice outside TEM, and
two English test help sections ([help](help.md)).

The [command palette](../../GLOSSARY.md#command-palette) is TEM's searchable menu of
irak's own actions, in the style of VS Code's and tuios's palettes. It is the way in for
features a beginner cannot guess the key of: the first entries add the
[history examples](../../GLOSSARY.md#history-example) and pick the
[irak language](../../GLOSSARY.md#irak-language).

## Spec

- `Alt-x` opens the palette; `F1` is an alias. Both can be rebound in the
  [irak config file](../../GLOSSARY.md#irak-config-file).
- The palette is an fzf menu ([ADR 0008](../../docs/adr/0008-completion-menus-use-fzf.md)).
  ENTER runs the chosen entry, Esc leaves the input as it was.
- Entries are labelled `Category: action`, so typing the category filters them.
- `Alt-h` opens the palette with the query `Help: `, and the
  [suggested entry](../../GLOSSARY.md#suggested-entry) for the cursor highlighted, not
  chosen ([help](help.md#the-suggested-entry)).
- The palette never runs an entry by itself, even when it is the only match; entries
  keep their order, and each has a preview.
- Outside TEM, `Alt-x` and `Alt-h` print `irak: the command palette needs TEM` and leaves the
  buffer alone.

### Entries

| Entry | Effect |
|---|---|
| `History: add examples` | add the history examples |
| `irak: pick language` | choose the irak language |
| `Help: <section>` | show a help section |

- **History: add examples** puts the history examples, in the irak language, on the
  session's ↑/↓ history, so that the first ↑ shows the first example. Running it again
  replaces the set: no duplicates. See [irak history](irak-history.md#history-examples).
- **irak: pick language** offers English, French and Russian, and saves the choice in
  the irak config file as `language = "fr"`. Without it, the language comes from
  `$LC_ALL`, `$LC_MESSAGES` or `$LANG`, else English. History examples already in the session are
  replaced by the new language's. Help sections are shown in it from then on.
- **Help: <section>** has one entry per section listed in [help](help.md). ENTER
  opens it in the pager.

## Notes

- **Why Alt-x.** tuios binds Ctrl-P to its own palette in every mode, so Ctrl-P never
  reaches irak inside tuios. Alt-p belongs to multiplexers (see [TEM](tem.md#keys)),
  and Ctrl-Shift-P needs the kitty keyboard protocol. Alt-x is free and is emacs's
  `M-x`, the original command palette; F1 is the VS Code habit.
- **Not the command catalog.** The [command catalog](command-catalog.md) describes
  external commands for pipes. Palette entries act on the irak prompt and are never
  run by a submission.
- **The irak language covers** help sections and history-example comments only.
  irak's own messages and compiler errors stay in English for now: translating them
  needs every message site changed, a separate design.
