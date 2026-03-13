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
zigmut <source.zig> [--zig-exe <path>]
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

## Limitations

- Only runs tests declared in (or transitively imported by) the given file.
- Mutants are tested sequentially (no parallel execution yet).
- Unary `!` deletion is not yet supported.
