# Pipelines

Status: WIP.

[Pipelines](../../GLOSSARY.md#pipeline) in rak and irak: Unix pipes between
[commands](commands.md), and pipes à la jq between rak stages, mixed freely. The
background is in [syntaxes](syntaxes.md#pipes-a-stage-can-still-be-a-command).

```rak
git log --format=%an | ^sort | ^uniq -c    # all commands: a plain Unix pipe
git log --format=%an | ->unique            # a command, then a rak method on its lines
<data.json | .users | map *.name;          # jq-like: no process at all
```

## When `|` is a pipe

In rak, `|` is always the pipe, never Raku's `any` junction
([ADR 0011](../../docs/adr/0011-pipe-is-always-the-pipe.md)). A statement is a
pipeline when a `|` follows its first stage, whatever that stage is: a command, a
[load](../../GLOSSARY.md#load) (`<file`), a leading dotty subscript (`.users`,
`.[]`), a variable, or any expression: `[ 'b', 'c' ] | ->elems` is 2.

- **Spaced or not**: `(1, 2, 3)|->elems` pipes, as `ls|wc` does in sh.
- **It is the loosest operator**: `say $x | ->elems` pipes the value of `say $x`.
- **Only outside brackets, quotes and regexes**: a `|` inside parentheses makes a
  pipeline of that group, `my @r = ((1, 2) | ->elems)`; in a regex it is
  alternation, `->grep(/a|b/)`.
- **Not in term position**: `f |@a` and `(|@a, 3)` keep the slip; `||`, `+|`, `~|`,
  `?|` and `(|)` keep their Raku meanings, and so does `|c` in a signature.
- **A junction is written `any(…)`**: `$x == any(1, 2)`, `when any('a', 'b')`. A
  `|` that cannot be a pipe, as in a call's arguments, `say(1 | 2)`, is an error
  that says so. `&` (all) and `^` (one) stay infixes.

A pipeline continues on the next line when the line ends with `|`, or when the next
line starts with `|`:

```rak
ls
  | sort-by size -r
  | select name size
```

A pipeline also works inside parentheses, where its value is used:
`my @u = (<data.json | .users)`.

## Stages

A [stage](../../GLOSSARY.md#pipeline-stage) receives the whole upstream value, as with
Raku's `==>`, not one value at a time as in jq. Per-value work is explicit, through
`map` or `.[]`. A bare `s///` or `tr///` stage is the one exception, a
[per-line stage](../../GLOSSARY.md#per-line-stage): it runs once per line or
value, sed-style, and outputs `$_` changed
([ADR 0010](../../docs/adr/0010-s-and-tr-stages-run-per-line.md)).

| Stage              | How the input is passed in                      |
|--------------------|-------------------------------------------------|
| external command   | on its standard input                           |
| `->meth args`      | `input.meth(args)`                              |
| `.path` (dotty)    | `input.path`                                    |
| `{ block }`        | `$_ = input`                                    |
| `name args`        | `name(args, input)`: input last, as with `==>`  |
| `from-json`        | decodes the input as one JSON document          |
| `from-jsonl`       | decodes the input as JSON Lines, a `Seq`        |
| `from-yaml`        | decodes the input as YAML                       |
| `to-yaml`          | encodes the input as YAML, a `Str`              |
| `to-json`          | idem, as one JSON document                      |
| `to-jsonl`         | idem, as JSON Lines                             |
| `to-text`          | a command's raw text; a value's `Str`           |
| `.`                | shows the input as JSON ([formatter](formatter.md)) |
| `s///` `tr///`     | per line: `$_ = line`, outputs `$_` (planned)   |

- `name` alone is a stage too: `ls | get name | say` is `say(input)`.
- `->meth` may be followed by another stage: `echo a b | ->words | ->elems`.

## Where commands meet rak stages

- **Command → rak stage:** the command's output becomes a lazy `Seq` of lines, newlines
  removed. Decode it with a `from-yaml`, `from-json` or `from-jsonl` stage.
- **Rak stage → command:** a `Str` or a number is written as one line, a flat list one
  element per line, and structured data as YAML, unless the
  [command catalog](command-catalog.md) says otherwise; see
  [below](#encoding-a-value-for-a-command).
- **Command → command:** a real OS pipe; the commands run at the same time.

`cat` with a single file argument whose extension has a format (`cat f.yaml`) is
decoded by that extension, as a load of the file would be, with a warning that the
redirection is preferred:

```rak
cat files.yaml | select name size  # cat files.yaml: the redirection <files.yaml is preferred
<files.yaml | select name size     # the same, no warning
cat a.yaml b.yaml | from-yaml      # several files, or none: decode explicitly
```

- A decode stage gets the lines: `cat f.yaml | from-yaml --ignore-tags` still works.
- Between two commands the bytes pass untouched: `cat f.yaml | ^head`.

## Encoding a value for a command

Values pass between rak stages as values, and bytes between commands as bytes; only
where the two meet is there an encoding to pick. For a rak stage feeding a command:

- An explicit `to-yaml`, `to-json`, `to-jsonl` or `to-text` stage always wins: the
  command gets that text as is.
- A `Str`, a number or a flat list stays as lines, so `ls | get name | ^grep md` works.
  A filesize in it is its number of bytes, a `Duration` its nanoseconds, a `DateTime`
  RFC 3339.
- A hash, or a list holding a hash or a list, is [YAML](yaml.md) with nushell's tags:
  one document holding a block sequence, written item by item so a lazy `Seq` stays
  lazy. For a lazy `Seq`, its first item decides between YAML and lines.
- When the [command catalog](command-catalog.md) says the command does not read YAML,
  rak picks the first format it does read among `jsonl` and `json`; `json` gets a
  whole list as one array. `ls | ^jq .name` works this way.

A table goes to a command as data, not as the grid nushell sends: `ls | table | ^less`
pipes the grid's text.

Text from a command stays lines until a `from-yaml`, `from-json` or `from-jsonl` stage
decodes it, unless the catalog says the command emits a format: then the next rak stage
gets the decoded value, and a `to-text` stage gives the raw text back. Rak
never guesses a format from the text. The full rule is in the
[catalog](command-catalog.md#choosing-a-format).

## Value and output

At statement level, a final command writes to the terminal. When the pipeline's value is
used, a final command's output is captured as a `Str`, as for a lone command; a final
rak stage's value is the pipeline's value, made whole (a lazy `Seq` is read to the end).

## Exit status

`$?` is the first command that failed, else the last (bash's `pipefail`). `@?` holds
the `Proc` of every command of the last pipeline, in order, like bash's `PIPESTATUS`; a
lone command sets it to one element. A pipeline without commands changes neither.

A command whose reader went away gets SIGPIPE, as in a shell: `yes | head -2` and
`^yes | ->head(2)` end. SIGPIPE in a command that is not the last is not a failure.

## Out of scope for now

- `Supply` stages for asynchronous streams (`tail -f`); lazy line reading covers most
  of it.
- A pipeline failure failing a `.rak` file; it follows commands'
  [ticket 02](../../.scratch/commands/issues/02-nonzero-exit-fails-file.md).

## Implementation notes

- Grammar and actions in `src/Rak/*` only: `rak-pipeline` and `rak-stage`. While a
  pipeline is parsed, `$*RAK-PIPE` is set, and `infix:<|>` fails so that `EXPR`
  stages stop at the pipe. Blocks and parentheses reset it; with it unset, rak's
  `infix:<|>` is an error.
- A pipeline whose first stage is an expression: `rak-pipe-ahead` scans the
  statement for a `|` outside brackets, quotes, regexes and comments, and not in
  term position, before the first stage is parsed, since that parse would declare
  what it declares even if the pipeline then failed. `rak-term-end` tells a term's
  end from a bare word, for `/` (divide or regex) and ` |x` (pipe or slip).
- Each stage becomes an expression around the previous one; `RAK-PIPE-END` wraps the
  whole and waits for the commands. Runtime in
  `src/core.c/Rakudo/Internals/RakFormat.rakumod`.
- A piped command is not waited for: its `Proc` is the stage's value. A command fed by
  another binds its standard input to the upstream's output pipe.
- Rakudo keeps its copy of a pipe's read end open, so a writer would never see its reader
  exit. When a command reading from a command exits, or a rak stage stops reading, the
  writer is sent SIGPIPE.
- Tests: `t/16-pipelines/rak/`.
