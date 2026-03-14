# zigmut

A mutation testing tool for Zig. It parses source files using `std.zig.Ast`,
swaps operators to create mutants, runs `zig test` on each one, and reports
which mutants survived -- exposing gaps in your test suite.

## Build

```
zig build
```

## Usage

```
zigmut <source.zig> [--zig-exe <path>] [--compile-once] [--timeout <secs>] [-j <N>]
```

The source file must contain `test` declarations (or `@import` files that do).
zigmut never modifies your original source files.

**Example:**

```
$ zigmut test/sample.zig
Parsing src/math.zig...
Found 2 mutation sites (4 mutants)

  [KILLED]        line 4: less_than -> greater_than
  [SURVIVED] <<<  line 4: less_than -> less_or_equal
  [SURVIVED] <<<  line 5: greater_than -> less_than
  [SURVIVED] <<<  line 5: greater_than -> greater_or_equal

=== Mutation Score ===
  Total mutants    : 4
  Killed           : 1
  Survived         : 3
  Compile errors   : 0
  Timeouts         : 0
  Score            : 25.0%
```

- **Killed** -- a test failed, meaning the test suite detected the mutation.
- **Survived** -- all tests passed despite the mutation, indicating a gap.
- **Compile error** -- the mutation produced invalid code (excluded from the score).
- **Timeout** -- the mutant ran longer than the allowed time and was killed.

### Options

| Flag | Description |
|---|---|
| `--zig-exe <path>` | Path to the `zig` binary (default: `zig`) |
| `--compile-once` | Embed all mutants into a single source file, compile once, and select mutants at runtime via the `ZIGMUT_ID` env var. Much faster for large files. |
| `--timeout <secs>` | Per-mutant timeout in seconds (default: 10). Prevents infinite loops from hanging the run. |
| `-j <N>` | Number of parallel workers (default: CPU count). Use `-j 1` for sequential execution. |

## Mutation operators

zigmut applies the following operator swaps:

| Category | Operators |
|---|---|
| Arithmetic | `+` `−` `*` `/` `%` and wrapping/saturating variants |
| Comparison | `==` `!=` `<` `>` `<=` `>=` |
| Logical | `and` `or` |
| Bitwise | `&` `\|` `^` `<<` `>>` |
| Compound assignment | `+=` `-=` `*=` `/=` |

## How it works

1. Parse the source file with `std.zig.Ast.parse`.
2. Walk AST nodes to find mutation-eligible operators.
3. For each candidate, render the AST to a normalized string, splice in the
   replacement operator's lexeme, write to a temp file, and run `zig test`.
4. Collect results and compute the mutation score:
   `killed / (total - compile_errors) * 100%`.

## Where it falls short

The operator-swap approach doesn't catch everything:

- **Wrong variable:** `return a + b` vs `return a + c` -- operator swaps won't find this.
- **Wrong constant:** `if x > 0` vs `if x > 1` -- you'd need constant replacement mutations for this.
- **Missing logic:** a whole `if` branch that was never written -- no mutation reveals absent code.
- **Equivalent mutants:** `x * 1` to `x + 0`, semantically identical, always survives and pollutes your score.

These are why mutation testing is a probe of test quality, not a proof of
correctness. A perfect mutation score doesn't mean your tests are perfect -- it
means they're sensitive to the specific changes you chose to make. But in
practice, operator mutations cover the overwhelming majority of boundary and
logic errors that real tests fail to catch.

The deeper point is that mutation testing and coverage measure orthogonal
things. Coverage tells you what code was reached. Mutation score tells you
whether reaching it actually meant anything. Both together give you a much more
honest picture of test quality than either alone.

## Limitations

- Only runs tests declared in (or transitively imported by) the given file.
- Output order is non-deterministic when running with multiple jobs.
- Unary `!` deletion is not yet supported.
