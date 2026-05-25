# CySwiftAst

CySwiftAst is a Swift package for Cython-focused parsing/codegen workflows, modeled after the test-first process used in PySwiftAST.

## Development workflow

- Follow `.clinerules` for grammar-first and test-gated development.
- Use the Cython grammar as the source of truth: https://github.com/cython/cython/blob/master/Cython/Parser/Grammar
- Keep round-trip tests (`parse -> generate -> parse`) for every syntax area we add.

## Current baseline behavior

- `parseCython` currently validates non-empty input and preserves source text verbatim.
- This keeps strict round-trip tests in place while grammar-backed parsing rules are added incrementally.
