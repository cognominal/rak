# TEM draws inline, on the normal screen

[TEM](../../GLOSSARY.md#tem) first took the alternate screen and redrew the whole
[irak transcript](../../GLOSSARY.md#irak-transcript) there, so that any past submission
could still change. It now stays on the normal screen: irak redraws only its
[live region](../../GLOSSARY.md#live-region), and writes each submission once, when it
ends, as a [committed submission](../../GLOSSARY.md#committed-submission). The
alternate screen is left to the [transcript browser](../../GLOSSARY.md#transcript-browser),
full-screen programs, and fzf on a short screen.
See [inline TEM](../../rak-plans/features/inline-tem.md).

The alternate screen kept irak in a buffer of its own: fzf and atuin opened on the
screen the shell had left, the terminal's scrollback, search and selection did not see
the session, and an agent in tuios could read only the current frame.

## Considered Options

- **Full-screen TEM, as built.** Rejected: a second buffer, and the session out of
  reach of the terminal and of agents. What it alone allowed, changing a submission
  after it scrolled away, moves to the browser.
- **Both, a setting choosing.** Rejected: two renderers and two hand-overs to
  maintain and test, for a mode few would pick.
- **Stream output to the scrollback as a shell does.** Rejected: nothing could fold,
  and the prompt is written before the outcome is known, so it could not turn red.
- **Rewrite scrolled-off rows through a tuios escape sequence.** Not standard; kept as
  a possible later addition for tuios only.

## Consequences

- A running submission's output shows as a tail in the live region; the submission
  reaches the scrollback only when it ends, folded past `fold` rows unless
  `commit = 'full'`.
- The `leave` setting goes: there is nothing left to hand back when TEM stops.
- Mouse reporting is on only in the browser; on the normal screen the wheel and
  selection are the terminal's.
- TEM becomes the default where it can run; `IRAK_TEM=0` opts out.
- fzf and atuin run inline under the input, full screen below 15 rows.
