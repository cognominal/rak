
# online help

This the stage beyond the most [direct feedback](./irak-feedback.md) in the
(TEM)[./tem.md] window.


# help sections

alt h (default) opens the [command palette](palette.md) prefilled with `Help: `
and the word under the cursor, so its fzf menu lists the help sections, most
relevant first, with a preview pane. Each section is a palette entry
`Help: <section>`.

The sections will be
- sigils
- operators
- pipes:         pipes, pipe stages.
- regexen
- shell features: aliases, jobs builtins...
- highlighting: see [highlighting](./highlight.md)
- nushell: nushell like builtin.

The help will be localized in the [irak language](../../GLOSSARY.md#irak-language),
picked with the palette entry `irak: pick language`.
For now generated the section  content in english, french, russian.

See also the [history examples](irak-history.md#history-examples), the other
beginner aid reached from the palette.
